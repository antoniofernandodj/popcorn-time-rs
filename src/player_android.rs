//! O player no Android: o app do VLC, aberto pela `MainActivity`.
//!
//! O Android não deixa um app executar outro, então não há processo nem
//! comandos: pausar e avançar é no VLC. Ele só diz a posição ao fechar.

use std::path::{Path, PathBuf};
use std::sync::{Mutex, MutexGuard};
use std::time::{Duration, Instant};

use jni::errors::ThrowRuntimeExAndDefault;
use jni::objects::{JObject, JString};
use jni::refs::Global;
use jni::sys::{jint, jlong};
use jni::{EnvUnowned, JValue, JavaVM, jni_mangle, jni_sig, jni_str};

pub use crate::midia::Pedido;
use crate::midia::{Fim, fim, validar};

const LEGENDA_MAXIMA: usize = 5_000_000;
const ESPERA_DA_LEGENDA: Duration = Duration::from_secs(15);

static TELA: Mutex<Option<Global<JObject<'static>>>> = Mutex::new(None);

#[derive(Default)]
struct Sessao {
    /// Cresce a cada `tocar`: o fim de um vídeo antigo não mexe no novo.
    numero: i32,
    ativo: bool,
    chave: String,
    titulo: String,
    posicao: f64,
    /// Zero até o VLC fechar.
    duracao: f64,
    erro: &'static str,
    aberto: Option<Instant>,
}

static SESSAO: Mutex<Option<Sessao>> = Mutex::new(None);

fn sessao() -> MutexGuard<'static, Option<Sessao>> {
    SESSAO.lock().unwrap_or_else(|e| e.into_inner())
}

fn se_atual(numero: i32, f: impl FnOnce(&mut Sessao)) {
    if let Some(s) = sessao().as_mut().filter(|s| s.numero == numero) {
        f(s);
    }
}

pub fn tocar(pedido: Pedido) -> Result<String, String> {
    let fonte = validar(&pedido.fonte)?;
    let endereco = if fonte.starts_with("http") {
        fonte
    } else {
        crate::torrents::url_do_arquivo(fonte.into())?
    };
    let legenda = pedido.legenda.as_deref().map(validar).transpose()?;
    parar();

    let titulo = pedido.titulo.clone();
    let numero = {
        let mut s = sessao();
        // O número vai no `requestCode`, que só aceita 16 bits.
        let numero = s.as_ref().map_or(1, |a| a.numero % 0xffff + 1);
        *s = Some(Sessao {
            numero,
            ativo: true,
            chave: pedido.chave,
            titulo: pedido.titulo,
            posicao: pedido.inicio,
            ..Default::default()
        });
        numero
    };
    let inicio = (pedido.inicio * 1000.0) as i64;
    crate::torrents::runtime().spawn(async move {
        let legenda = match legenda {
            Some(l) => no_disco(l).await,
            None => None,
        };
        // Parado, ou trocado por outro, enquanto a legenda vinha.
        let mut segue = false;
        se_atual(numero, |s| segue = s.ativo);
        if !segue {
            return;
        }
        crate::stream::recomecar();
        se_atual(numero, |s| s.aberto = Some(Instant::now()));
        if let Err(e) = abrir(numero, &endereco, &titulo, legenda, inicio) {
            log::warn!("não chamei o VLC: {e}");
            se_atual(numero, |s| {
                s.ativo = false;
                s.erro = "não consegui abrir o VLC";
            });
        }
    });
    Ok("abrindo no VLC".into())
}

/// `MainActivity.abrirVideo`.
fn abrir(
    numero: i32,
    endereco: &str,
    titulo: &str,
    legenda: Option<PathBuf>,
    inicio: i64,
) -> jni::errors::Result<()> {
    let legenda = legenda.unwrap_or_default();
    na_tela(|env, tela| {
        let endereco = env.new_string(endereco)?;
        let titulo = env.new_string(titulo)?;
        let legenda: JString = env.new_string(legenda.to_string_lossy())?;
        env.call_method(
            tela,
            jni_str!("abrirVideo"),
            jni_sig!(
                "(ILjava/lang/String;Ljava/lang/String;Ljava/lang/String;J)V"
            ),
            &[
                JValue::Int(numero),
                JValue::from(&endereco),
                JValue::from(&titulo),
                JValue::from(&legenda),
                JValue::Long(inicio),
            ],
        )?;
        Ok(())
    })
}

/// Fecha o VLC. O fim chega por `ao_fechar`, sem a posição.
pub fn parar() {
    let numero = match sessao().as_ref() {
        Some(s) if s.ativo => s.numero,
        _ => return,
    };
    let fechado = na_tela(|env, tela| {
        env.call_method(
            tela,
            jni_str!("fecharVideo"),
            jni_sig!("(I)V"),
            &[JValue::Int(numero)],
        )?;
        Ok(())
    });
    if let Err(e) = fechado {
        log::warn!("não fechei o VLC: {e}");
    }
    se_atual(numero, |s| s.ativo = false);
}

pub fn alternar_pausa() -> Result<String, String> {
    Err("no Android, os controles ficam no VLC".into())
}

pub fn avancar(_segundos: f64) -> Result<String, String> {
    alternar_pausa()
}

pub fn volume(_porcento: f64) -> Result<String, String> {
    alternar_pausa()
}

/// O mesmo JSON do desktop.
pub fn status() -> String {
    let s = sessao();
    let vazia = Sessao::default();
    let s = s.as_ref().unwrap_or(&vazia);
    serde_json::json!({
        "active": s.ativo,
        "paused": false,
        "controls": false,
        "session": s.numero, "key": s.chave, "title": s.titulo,
        "position": s.posicao,
        "duration": s.duracao,
        "error": s.erro,
    })
    .to_string()
}

/// O VLC só aceita legenda de um arquivo. Sem ela o vídeo abre do mesmo jeito.
async fn no_disco(legenda: String) -> Option<PathBuf> {
    if !legenda.starts_with("http") {
        return Some(legenda.into());
    }
    let baixada = tokio::time::timeout(ESPERA_DA_LEGENDA, baixar(&legenda));
    match baixada.await {
        Ok(Ok(caminho)) => Some(caminho),
        Ok(Err(e)) => {
            log::warn!("legenda: {e:#}");
            None
        }
        Err(_) => {
            log::warn!("legenda: o servidor demorou demais");
            None
        }
    }
}

async fn baixar(url: &str) -> anyhow::Result<PathBuf> {
    let mut resposta = reqwest::get(url).await?.error_for_status()?;
    let mut corpo = Vec::new();
    while let Some(parte) = resposta.chunk().await? {
        corpo.extend_from_slice(&parte);
        anyhow::ensure!(corpo.len() <= LEGENDA_MAXIMA, "arquivo grande demais");
    }
    // O VLC reconhece o formato pela extensão.
    let extensao = Path::new(resposta.url().path())
        .extension()
        .and_then(|e| e.to_str())
        .filter(|e| matches!(*e, "srt" | "vtt" | "ass" | "ssa" | "sub"))
        .unwrap_or("srt");
    let pasta = crate::pastas::pastas().cache.join("legendas");
    tokio::fs::create_dir_all(&pasta).await?;
    let caminho = pasta.join(format!("remota.{extensao}"));
    tokio::fs::write(&caminho, corpo).await?;
    Ok(caminho)
}

fn na_tela(
    f: impl FnOnce(&mut jni::Env, &JObject) -> jni::errors::Result<()>,
) -> jni::errors::Result<()> {
    let tela = TELA.lock().unwrap_or_else(|e| e.into_inner());
    let Some(tela) = tela.as_ref() else {
        return Err(jni::errors::Error::NullPtr("MainActivity"));
    };
    JavaVM::singleton()?.attach_current_thread(|env| f(env, tela.as_ref()))
}

/// `MainActivity.registrar()`, ao criar a tela.
#[jni_mangle("io.github.antoniofernandodj.popcorntimers.MainActivity")]
pub fn registrar<'a>(mut env: EnvUnowned<'a>, tela: JObject<'a>) {
    env.with_env(|env| -> jni::errors::Result<()> {
        let tela = env.new_global_ref(tela)?;
        *TELA.lock().unwrap_or_else(|e| e.into_inner()) = Some(tela);
        Ok(())
    })
    .resolve::<ThrowRuntimeExAndDefault>();
}

/// `MainActivity.aoFechar(numero, codigo, posicao, duracao)`.
#[jni_mangle("io.github.antoniofernandodj.popcorntimers.MainActivity")]
pub fn ao_fechar<'a>(
    _env: EnvUnowned<'a>,
    _tela: JObject<'a>,
    numero: jint,
    codigo: jint,
    posicao: jlong,
    duracao: jlong,
) {
    let leu_tudo = crate::stream::chegou_ao_fim();
    log::info!("VLC: {codigo}, {posicao}/{duracao} ms, leu tudo: {leu_tudo}");
    se_atual(numero, |s| {
        s.ativo = false;
        match fim(codigo, posicao, duracao, leu_tudo) {
            Fim::Parou(posicao, duracao) => {
                (s.posicao, s.duracao) = (posicao, duracao);
            }
            // Sem a duração real, vale o tempo que o VLC ficou aberto: o
            // histórico só precisa que as duas sejam iguais.
            Fim::Acabou => {
                let aberto =
                    s.aberto.map_or(0.0, |a| a.elapsed().as_secs_f64());
                s.posicao += aberto;
                s.duracao = s.posicao;
            }
            Fim::SemPosicao => {}
            Fim::Erro(motivo) => s.erro = motivo,
        }
    });
}
