//! Downloads por HTTP, com pausa e retomada.
//!
//! O catálogo usa isto, e não torrents: os do Internet Archive dependem de
//! webseed, que o `librqbit` não tem, e costumam não ter nenhum peer.
//!
//! O arquivo cresce como `<nome>.part` e só ganha o nome final completo, então
//! a biblioteca nunca lista um vídeo pela metade.

use std::path::{Path, PathBuf};
use std::sync::{Mutex, MutexGuard, OnceLock};
use std::time::{Duration, Instant};

use reqwest::{StatusCode, header};
use serde_json::{Value, json};
use tokio::io::AsyncWriteExt;
use tokio::task::AbortHandle;

use crate::biblioteca::tamanho_legivel;
use crate::torrents::{porcento, runtime};

const SEM_DADOS: Duration = Duration::from_secs(60);

#[derive(Clone, Copy, PartialEq)]
enum Estado {
    Baixando,
    Pausado,
    Concluido,
    Erro,
}

struct Download {
    id: u64,
    url: String,
    destino: PathBuf,
    estado: Estado,
    erro: String,
    feito: u64,
    total: u64,
    velocidade: f64,
    tarefa: Option<AbortHandle>,
}

static LISTA: Mutex<Vec<Download>> = Mutex::new(Vec::new());

fn lista() -> MutexGuard<'static, Vec<Download>> {
    LISTA.lock().unwrap_or_else(|e| e.into_inner())
}

/// Onde a lista sobrevive ao fechar do app. Só existe depois de `restaurar`: os
/// testes não gravam nos dados do usuário.
static REGISTRO: OnceLock<PathBuf> = OnceLock::new();

/// Traz os downloads inacabados da execução anterior, pausados.
pub fn restaurar(registro: PathBuf) {
    if REGISTRO.set(registro.clone()).is_ok() {
        lista().extend(ler_registro(&registro));
    }
}

fn ler_registro(registro: &Path) -> Vec<Download> {
    let salvos: Vec<Value> = std::fs::read(registro)
        .ok()
        .and_then(|b| serde_json::from_slice(&b).ok())
        .unwrap_or_default();
    let ler = |v: &Value| {
        let destino = PathBuf::from(v["path"].as_str()?);
        let feito = std::fs::metadata(parcial(&destino)).map_or(0, |m| m.len());
        Some(Download {
            id: 0,
            url: v["url"].as_str()?.to_string(),
            destino,
            estado: Estado::Pausado,
            erro: String::new(),
            feito,
            total: v["total"].as_u64().unwrap_or(0),
            velocidade: 0.0,
            tarefa: None,
        })
    };
    let mut lidos: Vec<Download> = salvos.iter().filter_map(ler).collect();
    for (i, d) in lidos.iter_mut().enumerate() {
        d.id = i as u64 + 1;
    }
    lidos
}

/// Os concluídos ficam de fora: já estão na Biblioteca.
fn salvar() {
    if let Some(registro) = REGISTRO.get() {
        gravar_registro(registro, &lista());
    }
}

fn gravar_registro(registro: &Path, itens: &[Download]) {
    let itens: Vec<Value> = itens
        .iter()
        .filter(|d| d.estado != Estado::Concluido)
        .map(|d| {
            json!({
                "url": d.url,
                "path": d.destino.to_string_lossy(),
                "total": d.total,
            })
        })
        .collect();
    let _ = std::fs::write(registro, Value::Array(itens).to_string());
}

fn alterar(id: u64, f: impl FnOnce(&mut Download)) {
    if let Some(d) = lista().iter_mut().find(|d| d.id == id) {
        f(d);
    }
}

fn parcial(destino: &Path) -> PathBuf {
    let mut nome = destino.as_os_str().to_owned();
    nome.push(".part");
    PathBuf::from(nome)
}

/// `raiz/pasta/arquivo`. Os dois nomes vêm da rede: um separador ou `..` neles
/// escreveria fora da pasta de downloads.
fn montar_destino(
    raiz: &Path,
    pasta: &str,
    arquivo: &str,
) -> Result<PathBuf, String> {
    let simples = |n: &str| {
        !n.contains(['/', '\\', ':'])
            && Path::new(n).file_name().is_some_and(|f| f == n)
    };
    if simples(pasta) && simples(arquivo) {
        Ok(raiz.join(pasta).join(arquivo))
    } else {
        Err(format!("nome de arquivo inválido: {pasta}/{arquivo}"))
    }
}

pub fn adicionar(
    url: &str,
    raiz: &Path,
    pasta: &str,
    arquivo: &str,
) -> Result<String, String> {
    if !url.starts_with("http://") && !url.starts_with("https://") {
        return Err("o download precisa de uma URL http(s)".into());
    }
    let destino = montar_destino(raiz, pasta, arquivo)?;
    if destino.exists() {
        return Err("este vídeo já foi baixado; está na Biblioteca".into());
    }
    let id = {
        let mut l = lista();
        if l.iter()
            .any(|d| d.destino == destino && d.estado != Estado::Concluido)
        {
            return Err("este vídeo já está na lista de downloads".into());
        }
        l.retain(|d| d.destino != destino);
        let id = l.iter().map(|d| d.id).max().unwrap_or(0) + 1;
        l.push(Download {
            id,
            url: url.to_string(),
            destino,
            estado: Estado::Pausado,
            erro: String::new(),
            feito: 0,
            total: 0,
            velocidade: 0.0,
            tarefa: None,
        });
        id
    };
    salvar();
    comecar(id);
    Ok("download iniciado".into())
}

fn comecar(id: u64) {
    let mut l = lista();
    let Some(d) = l.iter_mut().find(|d| d.id == id) else {
        return;
    };
    if matches!(d.estado, Estado::Baixando | Estado::Concluido) {
        return;
    }
    d.estado = Estado::Baixando;
    d.erro.clear();
    let (url, destino) = (d.url.clone(), d.destino.clone());
    let tarefa = runtime().spawn(async move {
        let resultado = baixar(id, &url, &destino).await;
        alterar(id, |d| {
            d.velocidade = 0.0;
            match resultado {
                Ok(()) => d.estado = Estado::Concluido,
                Err(e) => {
                    d.estado = Estado::Erro;
                    d.erro = format!("{e:#}");
                }
            }
        });
        salvar();
    });
    d.tarefa = Some(tarefa.abort_handle());
}

async fn baixar(id: u64, url: &str, destino: &Path) -> anyhow::Result<()> {
    if let Some(pasta) = destino.parent() {
        tokio::fs::create_dir_all(pasta).await?;
    }
    let temporario = parcial(destino);
    let mut feito = tokio::fs::metadata(&temporario)
        .await
        .map_or(0, |m| m.len());

    let cliente = reqwest::Client::builder()
        .connect_timeout(Duration::from_secs(20))
        .read_timeout(SEM_DADOS)
        .build()?;
    let mut pedido = cliente.get(url);
    if let Some(cabecalho) = crate::jellyfin::cabecalho_para(url) {
        pedido = pedido.header(header::AUTHORIZATION, cabecalho);
    }
    if feito > 0 {
        pedido = pedido.header(header::RANGE, format!("bytes={feito}-"));
    }
    let mut resposta = pedido.send().await?;

    // O `.part` já tem tudo: faltou só renomear.
    let completo = resposta.status() == StatusCode::RANGE_NOT_SATISFIABLE
        && resposta
            .headers()
            .get(header::CONTENT_RANGE)
            .and_then(|v| v.to_str().ok())
            .is_some_and(|v| v == format!("bytes */{feito}"));
    if completo {
        tokio::fs::rename(&temporario, destino).await?;
        alterar(id, |d| (d.feito, d.total) = (feito, feito));
        return Ok(());
    }
    resposta = resposta.error_for_status()?;
    // Um servidor que ignora o `Range` manda do começo: anexar corromperia.
    if resposta.status() != StatusCode::PARTIAL_CONTENT {
        feito = 0;
    }
    let total = resposta.content_length().map_or(0, |n| n + feito);
    alterar(id, |d| (d.feito, d.total) = (feito, total));
    salvar();

    let mut arquivo = tokio::fs::OpenOptions::new()
        .create(true)
        .write(true)
        .append(feito > 0)
        .truncate(feito == 0)
        .open(&temporario)
        .await?;
    let (mut marco, mut marco_feito) = (Instant::now(), feito);
    while let Some(pedaco) = resposta.chunk().await? {
        arquivo.write_all(&pedaco).await?;
        feito += pedaco.len() as u64;
        let passou = marco.elapsed().as_secs_f64();
        if passou >= 1.0 {
            let velocidade = (feito - marco_feito) as f64 / passou;
            alterar(id, |d| (d.feito, d.velocidade) = (feito, velocidade));
            (marco, marco_feito) = (Instant::now(), feito);
        }
    }
    arquivo.flush().await?;
    arquivo.sync_all().await?;
    anyhow::ensure!(
        total == 0 || feito == total,
        "a conexão caiu antes do fim"
    );
    tokio::fs::rename(&temporario, destino).await?;
    alterar(id, |d| (d.feito, d.total) = (feito, feito));
    Ok(())
}

fn numero(id: &str) -> Option<u64> {
    id.strip_prefix("http-")?.parse().ok()
}

pub fn pausar(id: &str) -> Result<String, String> {
    let id = numero(id).ok_or("download não encontrado")?;
    alterar(id, |d| {
        if d.estado == Estado::Baixando {
            if let Some(t) = d.tarefa.take() {
                t.abort();
            }
            d.estado = Estado::Pausado;
            d.velocidade = 0.0;
        }
    });
    Ok("download pausado".into())
}

pub fn retomar(id: &str) -> Result<String, String> {
    comecar(numero(id).ok_or("download não encontrado")?);
    Ok("download retomado".into())
}

/// Tira da lista. Sem `apagar`, o que já baixou fica: pedir o mesmo vídeo de
/// novo continua de onde parou.
pub fn remover(id: &str, apagar: bool) -> Result<String, String> {
    let id = numero(id).ok_or("download não encontrado")?;
    let mut l = lista();
    let posicao = l
        .iter()
        .position(|d| d.id == id)
        .ok_or("download não encontrado")?;
    let d = l.remove(posicao);
    drop(l);
    salvar();
    if let Some(t) = d.tarefa {
        t.abort();
    }
    if apagar {
        for caminho in [&d.destino, &parcial(&d.destino)] {
            match std::fs::remove_file(caminho) {
                Err(e) if e.kind() != std::io::ErrorKind::NotFound => {
                    return Err(format!(
                        "não apaguei {}: {e}",
                        caminho.display()
                    ));
                }
                _ => {}
            }
        }
        // Só sai se ficou vazia.
        if let Some(pasta) = d.destino.parent() {
            let _ = std::fs::remove_dir(pasta);
        }
    }
    Ok("download removido".into())
}

/// Os itens no mesmo formato dos torrents; `path` só existe quando terminou.
pub fn listar() -> Vec<Value> {
    lista().iter().rev().map(descrever).collect()
}

fn descrever(d: &Download) -> Value {
    let estado = match d.estado {
        Estado::Baixando => "baixando",
        Estado::Pausado => "pausado",
        Estado::Concluido => "concluído",
        Estado::Erro => "erro",
    };
    let mut detalhe = tamanho_legivel(d.feito);
    if d.total > 0 {
        detalhe += &format!(" de {}", tamanho_legivel(d.total));
    }
    if d.velocidade > 0.0 {
        detalhe +=
            &format!("  •  ↓ {:.1} MB/s", d.velocidade / 1024.0 / 1024.0);
    }
    let concluido = d.estado == Estado::Concluido;
    let caminho = if concluido {
        d.destino.to_string_lossy()
    } else {
        "".into()
    };
    json!({
        "id": format!("http-{}", d.id),
        "name": d.destino.file_name().unwrap_or_default().to_string_lossy(),
        "pending": false, "state": estado, "error": d.erro, "detail": detalhe,
        "progress": porcento(d.feito, d.total),
        "paused": matches!(d.estado, Estado::Pausado | Estado::Erro),
        "finished": concluido, "path": caminho, "videos": [],
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::Router;
    use axum::http::HeaderMap;
    use axum::response::IntoResponse;
    use axum::routing::get;

    #[test]
    fn destino_nao_sai_da_pasta() {
        let raiz = Path::new("/d");
        assert_eq!(
            montar_destino(raiz, "filme", "a b.mp4").unwrap(),
            Path::new("/d/filme/a b.mp4")
        );
        for (pasta, arquivo) in [
            ("..", "a"),
            ("p", ".."),
            ("p", "../a"),
            ("/etc", "a"),
            ("", "a"),
        ] {
            assert!(
                montar_destino(raiz, pasta, arquivo).is_err(),
                "{pasta}/{arquivo}"
            );
        }
    }

    #[test]
    fn registro_guarda_so_os_inacabados() {
        let raiz = std::env::temp_dir()
            .join(format!("ptrs-reg-{}", std::process::id()));
        std::fs::create_dir_all(&raiz).unwrap();
        let novo = |nome: &str, estado| Download {
            id: 9,
            url: format!("https://x.org/{nome}"),
            destino: raiz.join(nome),
            estado,
            erro: String::new(),
            feito: 0,
            total: 10,
            velocidade: 0.0,
            tarefa: None,
        };
        std::fs::write(raiz.join("a.mp4.part"), "abcd").unwrap();
        let registro = raiz.join("downloads.json");
        let itens = [
            novo("a.mp4", Estado::Baixando),
            novo("b.mp4", Estado::Concluido),
        ];
        gravar_registro(&registro, &itens);
        let lidos = ler_registro(&registro);
        std::fs::write(&registro, "lixo").unwrap();
        assert!(ler_registro(&registro).is_empty());
        std::fs::remove_dir_all(&raiz).unwrap();

        assert_eq!(lidos.len(), 1);
        let d = &lidos[0];
        assert_eq!((d.id, d.feito, d.total), (1, 4, 10));
        assert_eq!(d.url, "https://x.org/a.mp4");
        assert!(d.estado == Estado::Pausado);
    }

    fn corpo() -> Vec<u8> {
        (0..300_000u32).map(|i| (i % 251) as u8).collect()
    }

    /// `/com` honra o `Range`; `/sem` o ignora e manda tudo.
    async fn servidor() -> u16 {
        let com = get(|h: HeaderMap| async move {
            let inicio = h
                .get(header::RANGE)
                .and_then(|v| {
                    v.to_str()
                        .ok()?
                        .strip_prefix("bytes=")?
                        .strip_suffix('-')?
                        .parse()
                        .ok()
                })
                .unwrap_or(0usize);
            let total = corpo().len();
            if inicio >= total {
                let faixa =
                    [(header::CONTENT_RANGE, format!("bytes */{total}"))];
                return (StatusCode::RANGE_NOT_SATISFIABLE, faixa)
                    .into_response();
            }
            (StatusCode::PARTIAL_CONTENT, corpo()[inicio..].to_vec())
                .into_response()
        });
        let rotas = Router::new()
            .route("/com", com)
            .route("/sem", get(|| async { corpo() }));
        let escuta = tokio::net::TcpListener::bind(("127.0.0.1", 0))
            .await
            .unwrap();
        let porta = escuta.local_addr().unwrap().port();
        tokio::spawn(async move { axum::serve(escuta, rotas).await });
        porta
    }

    fn esperar(nome: &str) -> Value {
        for _ in 0..100 {
            let item =
                listar().into_iter().find(|i| i["name"] == nome).unwrap();
            if item["state"] != "baixando" {
                return item;
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        panic!("{nome} não terminou");
    }

    #[test]
    fn baixa_retoma_e_apaga() {
        let porta = runtime().block_on(servidor());
        let raiz = std::env::temp_dir()
            .join(format!("ptrs-http-{}", std::process::id()));
        std::fs::create_dir_all(raiz.join("f")).unwrap();
        // Três retomadas: com `Range`, com `Range` ignorado e com o `.part`
        // completo.
        let casos = [
            ("a.mp4", "com", 1000),
            ("b.mp4", "sem", 1000),
            ("c.mp4", "com", 300_000),
        ];
        for (nome, rota, ja) in casos {
            std::fs::write(
                raiz.join("f").join(format!("{nome}.part")),
                &corpo()[..ja],
            )
            .unwrap();
            let url = format!("http://127.0.0.1:{porta}/{rota}");
            adicionar(&url, &raiz, "f", nome).unwrap();
            let item = esperar(nome);
            assert_eq!(item["state"], "concluído", "{item}");
            assert_eq!(item["progress"], 100.0);
            assert!(
                std::fs::read(raiz.join("f").join(nome)).unwrap() == corpo(),
                "{nome}"
            );
            assert!(!raiz.join("f").join(format!("{nome}.part")).exists());
            assert!(adicionar(&url, &raiz, "f", nome).is_err(), "já baixado");
        }

        adicionar(
            &format!("http://127.0.0.1:{porta}/nada"),
            &raiz,
            "f",
            "d.mp4",
        )
        .unwrap();
        let item = esperar("d.mp4");
        assert_eq!(item["state"], "erro");
        assert!(item["error"].as_str().unwrap().contains("404"), "{item}");

        for item in listar() {
            remover(item["id"].as_str().unwrap(), true).unwrap();
        }
        assert!(!raiz.join("f").exists(), "a pasta vazia sai junto");
        std::fs::remove_dir_all(&raiz).unwrap();
    }
}
