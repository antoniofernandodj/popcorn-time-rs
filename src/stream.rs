//! Servidor HTTP em loopback que entrega ao player um arquivo de torrent ainda
//! baixando. Cada leitura prioriza no motor as peças daquele trecho.
//!
//! Também repassa os vídeos do Jellyfin: assim o token fica no app, e não nos
//! argumentos do player, que qualquer usuário da máquina lê com `ps`.

use std::io::SeekFrom;
use std::sync::OnceLock;

use axum::Router;
use axum::body::Body;
use axum::extract::{OriginalUri, Path};
use axum::http::{HeaderMap, HeaderValue, StatusCode, header};
use axum::response::{IntoResponse, Response};
use axum::routing::get;
use tokio::io::{AsyncReadExt, AsyncSeekExt};
use tokio::net::TcpListener;
use tokio_util::io::ReaderStream;

/// Sobe numa porta livre e devolve qual foi.
pub async fn servir() -> std::io::Result<u16> {
    let escuta = TcpListener::bind(("127.0.0.1", 0)).await?;
    let porta = escuta.local_addr()?.port();
    let rotas = Router::new()
        .route("/stream/{id}/{arquivo}", get(entregar))
        .route("/jellyfin/{*caminho}", get(repassar));
    tokio::spawn(async move { axum::serve(escuta, rotas).await });
    Ok(porta)
}

async fn entregar(
    Path((id, arquivo)): Path<(String, usize)>,
    cabecalhos: HeaderMap,
) -> Response {
    let Some(torrent) = crate::torrents::achar(&id) else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let mut fluxo = match torrent.stream(arquivo).await {
        Ok(f) => f,
        Err(e) => {
            return (StatusCode::SERVICE_UNAVAILABLE, format!("{e:#}"))
                .into_response();
        }
    };
    let total = fluxo.len();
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
        fluxo.take(fim - inicio),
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

async fn repassar(
    OriginalUri(uri): OriginalUri,
    cabecalhos: HeaderMap,
) -> Response {
    static CLIENTE: OnceLock<reqwest::Client> = OnceLock::new();
    let caminho = uri.path().trim_start_matches("/jellyfin/");
    let Some(url) = crate::jellyfin::url_do_proxy(caminho, uri.query()) else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let mut pedido = CLIENTE.get_or_init(reqwest::Client::new).get(&url);
    if let Some(autorizacao) = crate::jellyfin::cabecalho_para(&url) {
        pedido = pedido.header(header::AUTHORIZATION, autorizacao);
    }
    if let Some(faixa) = cabecalhos.get(header::RANGE) {
        pedido = pedido.header(header::RANGE, faixa);
    }
    let origem = match pedido.send().await {
        Ok(r) => r,
        Err(e) => {
            return (StatusCode::BAD_GATEWAY, e.without_url().to_string())
                .into_response();
        }
    };
    let mut resposta = Response::new(Body::empty());
    *resposta.status_mut() = origem.status();
    for nome in [
        header::CONTENT_TYPE,
        header::CONTENT_LENGTH,
        header::CONTENT_RANGE,
        header::ACCEPT_RANGES,
    ] {
        if let Some(valor) = origem.headers().get(&nome) {
            resposta.headers_mut().insert(nome, valor.clone());
        }
    }
    *resposta.body_mut() = Body::from_stream(origem.bytes_stream());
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
    use super::intervalo;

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
