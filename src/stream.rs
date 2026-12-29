//! Servidor HTTP em loopback que entrega ao player um arquivo de torrent ainda
//! baixando. Cada leitura prioriza no motor as peças daquele trecho.
//!
//! No Android ele entrega também os vídeos já baixados: outro app não lê a
//! pasta deste.

use std::io::SeekFrom;
#[cfg(any(target_os = "android", test))]
use std::path::PathBuf;
use std::pin::Pin;
#[cfg(any(target_os = "android", test))]
use std::sync::Mutex;
use std::sync::atomic::{AtomicU64, Ordering};
use std::task::{Context, Poll, ready};

use axum::Router;
use axum::body::Body;
use axum::extract::Path;
use axum::http::{HeaderMap, HeaderValue, StatusCode, header};
use axum::response::{IntoResponse, Response};
use axum::routing::get;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncSeek, AsyncSeekExt, ReadBuf};
use tokio::net::TcpListener;
use tokio_util::io::ReaderStream;

/// Até onde o player leu. O VLC do Android não diz quando o vídeo acaba.
#[derive(Default)]
struct Leitura {
    pedidos: AtomicU64,
    /// O último pedido entregue até o fim do arquivo.
    completo: AtomicU64,
}

impl Leitura {
    fn seguir<R>(&'static self, dentro: R, falta: u64) -> Seguido<R> {
        let numero = self.pedidos.fetch_add(1, Ordering::Relaxed) + 1;
        Seguido {
            dentro,
            falta,
            numero,
            leitura: self,
        }
    }

    /// Só vale o pedido mais novo: ao abrir, o player lê o índice no fim do
    /// arquivo e volta ao começo.
    #[cfg(any(target_os = "android", test))]
    fn chegou_ao_fim(&self) -> bool {
        let pedidos = self.pedidos.load(Ordering::Relaxed);
        pedidos > 0 && self.completo.load(Ordering::Relaxed) == pedidos
    }
}

static LEITURA: Leitura = Leitura {
    pedidos: AtomicU64::new(0),
    completo: AtomicU64::new(0),
};

/// O player leu o vídeo até o último byte?
#[cfg(target_os = "android")]
pub fn chegou_ao_fim() -> bool {
    LEITURA.chegou_ao_fim()
}

/// Um vídeo novo: o fim do anterior não conta para ele.
#[cfg(target_os = "android")]
pub fn recomecar() {
    LEITURA.completo.store(0, Ordering::Relaxed);
}

struct Seguido<R> {
    dentro: R,
    /// Quanto falta para o fim do arquivo, e não o do trecho pedido.
    falta: u64,
    numero: u64,
    leitura: &'static Leitura,
}

impl<R: AsyncRead + Unpin> AsyncRead for Seguido<R> {
    fn poll_read(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        destino: &mut ReadBuf<'_>,
    ) -> Poll<std::io::Result<()>> {
        let antes = destino.filled().len();
        ready!(Pin::new(&mut self.dentro).poll_read(cx, destino))?;
        let lidos = (destino.filled().len() - antes) as u64;
        self.falta = self.falta.saturating_sub(lidos);
        if self.falta == 0 {
            self.leitura.completo.store(self.numero, Ordering::Relaxed);
        }
        Poll::Ready(Ok(()))
    }
}

/// Sobe numa porta livre e devolve qual foi.
pub async fn servir() -> std::io::Result<u16> {
    let escuta = TcpListener::bind(("127.0.0.1", 0)).await?;
    let porta = escuta.local_addr()?.port();
    let rotas = Router::new().route("/stream/{id}/{arquivo}", get(entregar));
    #[cfg(any(target_os = "android", test))]
    let rotas = rotas.route("/arquivo/{numero}", get(entregar_local));
    tokio::spawn(async move { axum::serve(escuta, rotas).await });
    Ok(porta)
}

/// O vídeo do disco que o player pediu, e o número dele no endereço.
#[cfg(any(target_os = "android", test))]
static LOCAL: Mutex<(u64, PathBuf)> = Mutex::new((0, PathBuf::new()));

/// Troca o vídeo do disco que o servidor entrega e devolve a rota dele. Só um
/// por vez: outros apps também alcançam o servidor.
#[cfg(any(target_os = "android", test))]
pub fn publicar(caminho: PathBuf) -> String {
    let mut local = LOCAL.lock().unwrap_or_else(|e| e.into_inner());
    *local = (local.0 + 1, caminho);
    format!("/arquivo/{}", local.0)
}

#[cfg(any(target_os = "android", test))]
async fn entregar_local(
    Path(numero): Path<u64>,
    cabecalhos: HeaderMap,
) -> Response {
    let (atual, caminho) =
        LOCAL.lock().unwrap_or_else(|e| e.into_inner()).clone();
    if numero != atual || numero == 0 {
        return StatusCode::NOT_FOUND.into_response();
    }
    let aberto = async {
        let arquivo = tokio::fs::File::open(caminho).await?;
        let total = arquivo.metadata().await?.len();
        std::io::Result::Ok((arquivo, total))
    };
    match aberto.await {
        Ok((arquivo, total)) => responder(arquivo, total, &cabecalhos).await,
        Err(e) => (StatusCode::NOT_FOUND, e.to_string()).into_response(),
    }
}

async fn entregar(
    Path((id, arquivo)): Path<(String, usize)>,
    cabecalhos: HeaderMap,
) -> Response {
    let Some(torrent) = crate::torrents::achar(&id) else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let fluxo = match torrent.stream(arquivo).await {
        Ok(f) => f,
        Err(e) => {
            return (StatusCode::SERVICE_UNAVAILABLE, format!("{e:#}"))
                .into_response();
        }
    };
    let total = fluxo.len();
    responder(fluxo, total, &cabecalhos).await
}

async fn responder(
    mut fluxo: impl AsyncRead + AsyncSeek + Send + Unpin + 'static,
    total: u64,
    cabecalhos: &HeaderMap,
) -> Response {
    let pedido = cabecalhos
        .get(header::RANGE)
        .and_then(|v| v.to_str().ok())
        .map(|v| intervalo(v, total));

    let (status, inicio, fim) = match pedido {
        None => (StatusCode::OK, 0, total),
        Some(Some((inicio, fim))) => (StatusCode::PARTIAL_CONTENT, inicio, fim),
        Some(None) => {
            let faixa = [(header::CONTENT_RANGE, format!("bytes */{total}"))];
            return (StatusCode::RANGE_NOT_SATISFIABLE, faixa).into_response();
        }
    };
    if let Err(e) = fluxo.seek(SeekFrom::Start(inicio)).await {
        return (StatusCode::INTERNAL_SERVER_ERROR, e.to_string())
            .into_response();
    }

    let corpo = Body::from_stream(ReaderStream::with_capacity(
        LEITURA.seguir(fluxo.take(fim - inicio), total - inicio),
        64 * 1024,
    ));
    let mut resposta = (status, corpo).into_response();
    let h = resposta.headers_mut();
    h.insert(header::ACCEPT_RANGES, HeaderValue::from_static("bytes"));
    h.insert(header::CONTENT_LENGTH, HeaderValue::from(fim - inicio));
    if status == StatusCode::PARTIAL_CONTENT
        && let Ok(v) = HeaderValue::from_str(&format!(
            "bytes {inicio}-{}/{total}",
            fim - 1
        ))
    {
        h.insert(header::CONTENT_RANGE, v);
    }
    resposta
}

/// `Range` → `[início, fim)`. `None` = insatisfazível (416).
fn intervalo(cabecalho: &str, total: u64) -> Option<(u64, u64)> {
    let (de, ate) = cabecalho.strip_prefix("bytes=")?.split_once('-')?;
    let (inicio, fim) = match (de.trim(), ate.trim()) {
        ("", n) => (total.saturating_sub(n.parse().ok()?), total),
        (n, "") => (n.parse().ok()?, total),
        (a, b) => (
            a.parse().ok()?,
            b.parse::<u64>().ok()?.saturating_add(1).min(total),
        ),
    };
    (inicio < fim).then_some((inicio, fim))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sabe_se_o_player_leu_ate_o_fim() {
        static L: Leitura = Leitura {
            pedidos: AtomicU64::new(0),
            completo: AtomicU64::new(0),
        };
        let ler = |trecho: &'static [u8], falta| {
            crate::torrents::runtime().block_on(async move {
                let mut saida = Vec::new();
                let mut fluxo = L.seguir(trecho, falta);
                fluxo.read_to_end(&mut saida).await.unwrap();
            });
        };
        assert!(!L.chegou_ao_fim());
        // O índice, no fim do arquivo; depois o começo, que parou no meio.
        ler(b"789", 3);
        assert!(L.chegou_ao_fim());
        ler(b"012", 10);
        assert!(!L.chegou_ao_fim());
        ler(b"3456789", 7);
        assert!(L.chegou_ao_fim());
    }

    #[test]
    fn entrega_so_o_ultimo_video_do_disco() {
        let caminho = std::env::temp_dir()
            .join(format!("ptrs-local-{}", std::process::id()));
        std::fs::write(&caminho, b"0123456789").unwrap();
        let velha = publicar("/nao/existe.mp4".into());
        let rota = publicar(caminho.clone());
        let (faixa, antiga) = crate::torrents::runtime().block_on(async {
            let porta = servir().await.unwrap();
            let url = |rota: &str| format!("http://127.0.0.1:{porta}{rota}");
            let cliente = reqwest::Client::new();
            let faixa = cliente
                .get(url(&rota))
                .header("range", "bytes=2-4")
                .send()
                .await
                .unwrap();
            let status = faixa.status().as_u16();
            let antiga = cliente.get(url(&velha)).send().await.unwrap();
            (
                (status, faixa.text().await.unwrap()),
                antiga.status().as_u16(),
            )
        });
        std::fs::remove_file(caminho).unwrap();
        assert_eq!(faixa, (206, "234".to_string()));
        assert_eq!(antiga, 404);
    }

    #[test]
    fn intervalos() {
        assert_eq!(intervalo("bytes=0-", 100), Some((0, 100)));
        assert_eq!(intervalo("bytes=10-19", 100), Some((10, 20)));
        assert_eq!(intervalo("bytes=90-500", 100), Some((90, 100)));
        assert_eq!(intervalo("bytes=-5", 100), Some((95, 100)));
        assert_eq!(intervalo("bytes=100-", 100), None);
        assert_eq!(intervalo("bytes=9-3", 100), None);
        assert_eq!(intervalo("itens=0-1", 100), None);
    }
}
