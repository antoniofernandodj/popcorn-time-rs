//! O controle remoto: JSON-RPC sobre HTTP com senha, para um celular na mesma
//! rede. Desligado por padrão.
//!
//! O que é do player roda aqui; o que muda a tela vira um evento que o script
//! recolhe em `eventos`.

use std::net::Ipv4Addr;
use std::sync::{Mutex, MutexGuard};

use axum::Router;
use axum::extract::Json;
use axum::http::{HeaderMap, HeaderValue, StatusCode, header};
use axum::response::{IntoResponse, Response};
use axum::routing::post;
use serde_json::{Value, json};
use tokio::net::TcpListener;
use tokio::task::AbortHandle;

use crate::{player, torrents::runtime};

const EVENTOS: &[&str] = &[
    "movieslist",
    "showslist",
    "animelist",
    "showfavourites",
    "showwatched",
    "showsettings",
    "togglefavourite",
    "togglewatched",
    "back",
];

#[derive(Default)]
struct Estado {
    tarefa: Option<AbortHandle>,
    usuario: String,
    senha: String,
    eventos: Vec<String>,
}

static ESTADO: Mutex<Option<Estado>> = Mutex::new(None);

fn com_estado<R>(f: impl FnOnce(&mut Estado) -> R) -> R {
    let mut g: MutexGuard<Option<Estado>> =
        ESTADO.lock().unwrap_or_else(|e| e.into_inner());
    f(g.get_or_insert_default())
}

pub fn parar() {
    if let Some(t) = com_estado(|e| e.tarefa.take()) {
        t.abort();
    }
}

/// Sobe (ou reinicia, com os dados novos) e devolve o endereço na rede local.
pub fn iniciar(
    porta: u16,
    usuario: &str,
    senha: &str,
) -> Result<String, String> {
    parar();
    if usuario.trim().is_empty() || senha.trim().is_empty() {
        return Err("o controle remoto precisa de usuário e senha".into());
    }
    let escuta = runtime()
        .block_on(async {
            // A porta da instância que acabou de parar pode levar um instante.
            for _ in 0..20 {
                match TcpListener::bind((Ipv4Addr::UNSPECIFIED, porta)).await {
                    Err(e) if e.kind() == std::io::ErrorKind::AddrInUse => {
                        tokio::time::sleep(std::time::Duration::from_millis(
                            25,
                        ))
                        .await;
                    }
                    outro => return outro,
                }
            }
            TcpListener::bind((Ipv4Addr::UNSPECIFIED, porta)).await
        })
        .map_err(|e| format!("não abri a porta {porta}: {e}"))?;
    let porta = escuta.local_addr().map_err(|e| e.to_string())?.port();
    let tarefa = runtime().spawn(async move {
        let _ =
            axum::serve(escuta, Router::new().route("/", post(atender))).await;
    });
    com_estado(|e| {
        e.tarefa = Some(tarefa.abort_handle());
        e.usuario = usuario.to_string();
        e.senha = senha.to_string();
        e.eventos.clear();
    });
    Ok(format!("{}:{porta}", ip_local()))
}

/// JSON: os comandos de tela recebidos desde a última chamada.
pub fn eventos() -> String {
    json!(com_estado(|e| std::mem::take(&mut e.eventos))).to_string()
}

/// O IP que a máquina usa para sair. O `connect` de UDP não envia nada.
fn ip_local() -> String {
    std::net::UdpSocket::bind("0.0.0.0:0")
        .and_then(|s| {
            s.connect("192.0.2.1:9")?;
            s.local_addr()
        })
        .map_or_else(|_| "127.0.0.1".into(), |a| a.ip().to_string())
}

fn autorizado(cabecalhos: &HeaderMap) -> bool {
    let Some(recebido) = cabecalhos
        .get(header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.strip_prefix("Basic "))
    else {
        return false;
    };
    let esperado =
        com_estado(|e| base64(format!("{}:{}", e.usuario, e.senha).as_bytes()));
    // Sem parar no primeiro byte diferente: o tempo não revela a senha.
    recebido.len() == esperado.len()
        && recebido
            .bytes()
            .zip(esperado.bytes())
            .fold(0, |dif, (a, b)| dif | (a ^ b))
            == 0
}

fn base64(dados: &[u8]) -> String {
    const LETRAS: &[u8; 64] =
        b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut saida = String::new();
    for bloco in dados.chunks(3) {
        let n = bloco
            .iter()
            .chain([&0, &0])
            .take(3)
            .fold(0u32, |n, b| n << 8 | u32::from(*b));
        for i in 0..4 {
            if i <= bloco.len() {
                saida.push(LETRAS[(n >> (18 - 6 * i) & 63) as usize] as char);
            } else {
                saida.push('=');
            }
        }
    }
    saida
}

async fn atender(cabecalhos: HeaderMap, Json(pedido): Json<Value>) -> Response {
    if !autorizado(&cabecalhos) {
        let mut r = StatusCode::UNAUTHORIZED.into_response();
        r.headers_mut().insert(
            header::WWW_AUTHENTICATE,
            HeaderValue::from_static("Basic realm=\"popcorn-time-rs\""),
        );
        return r;
    }
    let metodo = pedido["method"].as_str().unwrap_or_default();
    let resultado = executar(metodo, &pedido["params"]);
    let mut corpo = json!({ "jsonrpc": "2.0", "id": pedido["id"] });
    match resultado {
        Ok(v) => corpo["result"] = v,
        Err(e) => corpo["error"] = json!({ "code": -32000, "message": e }),
    }
    Json(corpo).into_response()
}

fn executar(metodo: &str, parametros: &Value) -> Result<Value, String> {
    let numero = || {
        parametros[0]
            .as_f64()
            .ok_or_else(|| format!("{metodo} pede um número"))
    };
    match metodo {
        "ping" => Ok(json!({})),
        "getversion" => Ok(json!({ "version": env!("CARGO_PKG_VERSION") })),
        "getplaying" => {
            serde_json::from_str(&player::status()).map_err(|e| e.to_string())
        }
        "toggleplaying" => player::alternar_pausa().map(Value::from),
        "stop" => {
            player::parar();
            Ok(json!({}))
        }
        "seek" => player::avancar(numero()?).map(Value::from),
        "setvolume" => player::volume(numero()?).map(Value::from),
        evento if EVENTOS.contains(&evento) => {
            com_estado(|e| e.eventos.push(evento.to_string()));
            Ok(json!({}))
        }
        outro => Err(format!("método desconhecido: {outro}")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn codifica_base64() {
        assert_eq!(base64(b"a:b"), "YTpi");
        assert_eq!(base64(b"ab:c"), "YWI6Yw==");
        assert_eq!(base64(b"ab:cd"), "YWI6Y2Q=");
    }

    #[test]
    fn exige_senha_e_repassa_eventos() {
        assert!(iniciar(0, "pop", " ").is_err());
        let endereco = iniciar(0, "pop", "corn").unwrap();
        let porta = endereco.rsplit(':').next().unwrap().to_string();
        let pedir = |senha: &str, metodo: &str| {
            runtime().block_on(async {
                let r = reqwest::Client::new()
                    .post(format!("http://127.0.0.1:{porta}/"))
                    .basic_auth("pop", Some(senha))
                    .header(header::CONTENT_TYPE, "application/json")
                    .body(
                        json!({ "id": 7, "method": metodo, "params": [] })
                            .to_string(),
                    )
                    .send()
                    .await
                    .unwrap();
                (r.status().as_u16(), r.text().await.unwrap())
            })
        };
        assert_eq!(pedir("errada", "ping").0, 401);
        assert_eq!(eventos(), "[]");
        let (status, corpo) = pedir("corn", "movieslist");
        assert_eq!(status, 200);
        assert!(corpo.contains("\"id\":7"), "{corpo}");
        assert_eq!(eventos(), r#"["movieslist"]"#);
        assert!(pedir("corn", "nada").1.contains("desconhecido"));
        parar();
    }
}
