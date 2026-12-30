//! Pontes Rust→Luau do app.
//!
//! Globais fechados por domínio (não há shell genérico): `player` (VLC ou mpv),
//! `torrents` (motor embutido), `downloads` (HTTP), `biblioteca` (arquivos
//! locais), `imagens` (capas), `legendas` e `remoto`. Nenhum pode se chamar `media`: esse
//! nome é do Glacier (viewport e breakpoints).
//!
//! Toda função volta na hora. O que demora roda em segundo plano, e o script
//! acompanha por `player.status()` e `torrents.list()`, que devolvem JSON.

use std::path::{Path, PathBuf};

use glacier_ui::mlua::{self, Lua, Table};

use crate::pastas::{expandir, pastas};
use crate::{
    biblioteca, downloads, imagens, legendas, player, remoto, torrents,
};

type Resultado = Result<String, String>;
/// Os argumentos de uma função que recebe quatro textos.
type Quatro = (String, String, String, String);

pub fn install(lua: &Lua) -> mlua::Result<()> {
    let t = lua.create_table()?;
    t.set(
        "play",
        lua.create_function(|lua, (fonte, opts): (String, Option<Table>)| {
            let pedido = ler_pedido(fonte, opts)?;
            resposta(lua, player::tocar(pedido))
        })?,
    )?;
    t.set(
        "stop",
        lua.create_function(|_, ()| {
            player::parar();
            Ok(())
        })?,
    )?;
    t.set("status", lua.create_function(|_, ()| Ok(player::status()))?)?;
    t.set(
        "toggle_pause",
        lua.create_function(|lua, ()| resposta(lua, player::alternar_pausa()))?,
    )?;
    t.set(
        "seek",
        lua.create_function(|lua, segundos: f64| {
            resposta(lua, player::avancar(segundos))
        })?,
    )?;
    lua.globals().set("player", t)?;

    let t = lua.create_table()?;
    t.set(
        "start",
        lua.create_function(|lua, (pasta, opts): (String, Option<Table>)| {
            let mut opcoes = torrents::Opcoes::default();
            if let Some(o) = opts {
                opcoes.porta =
                    o.get::<Option<u16>>("port")?.unwrap_or_default();
                opcoes.peers =
                    o.get::<Option<usize>>("peers")?.unwrap_or_default();
                opcoes.proxy =
                    o.get::<Option<String>>("proxy")?.unwrap_or_default();
            }
            resposta(lua, torrents::iniciar(expandir(&pasta), opcoes))
        })?,
    )?;
    t.set(
        "limits",
        lua.create_function(
            |lua, (baixar, enviar, ativos): (u32, u32, usize)| {
                resposta(lua, torrents::limitar(baixar, enviar, ativos))
            },
        )?,
    )?;
    t.set(
        "add",
        lua.create_function(|lua, fonte: String| {
            resposta(lua, torrents::adicionar(&fonte))
        })?,
    )?;
    t.set("list", lua.create_function(|_, ()| Ok(torrents::listar()))?)?;
    t.set(
        "file",
        lua.create_function(|_, (id, arquivo): (String, usize)| {
            Ok(torrents::andamento(&id, arquivo))
        })?,
    )?;
    t.set(
        "lookup",
        lua.create_function(|_, fonte: String| Ok(torrents::situacao(&fonte)))?,
    )?;
    t.set(
        "pause",
        lua.create_function(|lua, id: String| {
            resposta(lua, torrents::pausar(&id))
        })?,
    )?;
    t.set(
        "resume",
        lua.create_function(|lua, id: String| {
            resposta(lua, torrents::retomar(&id))
        })?,
    )?;
    t.set(
        "remove",
        lua.create_function(|lua, (id, apagar): (String, bool)| {
            resposta(lua, torrents::remover(&id, apagar))
        })?,
    )?;
    t.set(
        "stream_url",
        lua.create_function(|lua, (id, arquivo): (String, usize)| {
            resposta(lua, torrents::url_do_stream(&id, arquivo))
        })?,
    )?;
    lua.globals().set("torrents", t)?;

    let t = lua.create_table()?;
    t.set(
        "add",
        lua.create_function(|lua, (url, raiz, pasta, arquivo): Quatro| {
            let raiz = expandir(&raiz);
            let res = downloads::adicionar(&url, &raiz, &pasta, &arquivo);
            resposta(lua, res)
        })?,
    )?;
    t.set(
        "pause",
        lua.create_function(|lua, id: String| {
            resposta(lua, downloads::pausar(&id))
        })?,
    )?;
    t.set(
        "resume",
        lua.create_function(|lua, id: String| {
            resposta(lua, downloads::retomar(&id))
        })?,
    )?;
    t.set(
        "remove",
        lua.create_function(|lua, (id, apagar): (String, bool)| {
            resposta(lua, downloads::remover(&id, apagar))
        })?,
    )?;
    lua.globals().set("downloads", t)?;

    let t = lua.create_table()?;
    t.set(
        "scan",
        lua.create_function(|_, pastas: Vec<String>| {
            let pastas: Vec<PathBuf> =
                pastas.iter().map(|p| expandir(p)).collect();
            Ok(biblioteca::varrer(&pastas, &torrents::incompletos()))
        })?,
    )?;
    t.set(
        "folders",
        lua.create_function(|lua, ()| {
            let saida = lua.create_table()?;
            let p = pastas();
            saida.set("data", p.dados.to_string_lossy())?;
            saida.set("videos", p.videos.to_string_lossy())?;
            saida.set("cache", p.cache.to_string_lossy())?;
            saida.set("downloads", p.downloads.to_string_lossy())?;
            Ok(saida)
        })?,
    )?;
    t.set(
        "open_folder",
        lua.create_function(|lua, pasta: String| {
            resposta(lua, abrir_pasta(&expandir(&pasta)))
        })?,
    )?;
    t.set(
        "open_url",
        lua.create_function(|lua, url: String| resposta(lua, abrir_url(&url)))?,
    )?;
    lua.globals().set("biblioteca", t)?;

    let t = lua.create_table()?;
    t.set(
        "request",
        lua.create_function(|lua, (chave, url, destino, modo): Quatro| {
            let pedido = imagens::Modo::ler(&modo).and_then(|m| {
                imagens::pedir(chave, url, expandir(&destino), m)
            });
            resposta(lua, pedido)
        })?,
    )?;
    t.set(
        "ready",
        lua.create_function(|_, ()| Ok(imagens::prontas()))?,
    )?;
    t.set(
        "clear",
        lua.create_function(|lua, cache: String| {
            resposta(lua, imagens::limpar(&expandir(&cache)))
        })?,
    )?;
    lua.globals().set("imagens", t)?;

    let t = lua.create_table()?;
    t.set(
        "hash",
        lua.create_function(|_, fonte: String| Ok(legendas::hash(&fonte)))?,
    )?;
    t.set(
        "stop",
        lua.create_function(|_, ()| {
            legendas::parar();
            Ok(())
        })?,
    )?;
    t.set(
        "keep",
        lua.create_function(|lua, (caminho, chave): (String, String)| {
            resposta(lua, legendas::guardar(&caminho, &chave))
        })?,
    )?;
    t.set(
        "forget",
        lua.create_function(|_, chave: String| {
            legendas::esquecer(&chave);
            Ok(())
        })?,
    )?;
    lua.globals().set("legendas", t)?;

    let t = lua.create_table()?;
    t.set(
        "start",
        lua.create_function(
            |lua, (porta, usuario, senha): (u16, String, String)| {
                resposta(lua, remoto::iniciar(porta, &usuario, &senha))
            },
        )?,
    )?;
    t.set(
        "stop",
        lua.create_function(|_, ()| {
            remoto::parar();
            Ok(())
        })?,
    )?;
    t.set(
        "events",
        lua.create_function(|_, ()| Ok(remoto::eventos()))?,
    )?;
    lua.globals().set("remoto", t)
}

/// `{ ok, message?, error? }`: o script decide o toast, nada é lançado.
fn resposta(lua: &Lua, resultado: Resultado) -> mlua::Result<Table> {
    let saida = lua.create_table()?;
    saida.set("ok", resultado.is_ok())?;
    match resultado {
        Ok(m) => saida.set("message", m)?,
        Err(e) => saida.set("error", e)?,
    }
    Ok(saida)
}

fn ler_pedido(
    fonte: String,
    opts: Option<Table>,
) -> mlua::Result<player::Pedido> {
    let mut pedido = player::Pedido {
        fonte,
        ..Default::default()
    };
    if let Some(o) = opts {
        pedido.chave = o.get::<Option<String>>("key")?.unwrap_or_default();
        pedido.titulo = o.get::<Option<String>>("title")?.unwrap_or_default();
        pedido.legenda = o.get("subtitle")?;
        pedido.inicio = o.get::<Option<f64>>("start")?.unwrap_or(0.0);
        pedido.programa =
            o.get::<Option<String>>("command")?.unwrap_or_default();
        pedido.tela_cheia =
            o.get::<Option<bool>>("fullscreen")?.unwrap_or_default();
        pedido.passthrough =
            o.get::<Option<bool>>("passthrough")?.unwrap_or_default();
        pedido.faixa_audio = o.get("audio_track")?;
        pedido.faixa_legenda = o.get("subtitle_track")?;
    }
    Ok(pedido)
}

fn abrir_pasta(pasta: &Path) -> Resultado {
    std::fs::create_dir_all(pasta)
        .map_err(|e| format!("não abri {}: {e}", pasta.display()))?;
    #[cfg(not(target_os = "android"))]
    abrir_no_sistema(pasta.as_os_str())?;
    #[cfg(target_os = "android")]
    crate::tela::abrir(jni::jni_str!("abrirPasta"), &pasta.to_string_lossy())?;
    Ok(pasta.display().to_string())
}

/// O endereço vem de um servidor: só o que é da web chega ao sistema.
fn abrir_url(url: &str) -> Resultado {
    let valida = reqwest::Url::parse(url)
        .is_ok_and(|u| matches!(u.scheme(), "http" | "https"));
    if !valida {
        return Err("endereço inválido".into());
    }
    #[cfg(not(target_os = "android"))]
    abrir_no_sistema(url.as_ref())?;
    #[cfg(target_os = "android")]
    crate::tela::abrir(jni::jni_str!("abrirSite"), url)?;
    Ok(url.to_string())
}

#[cfg(not(target_os = "android"))]
fn abrir_no_sistema(alvo: &std::ffi::OsStr) -> Result<(), String> {
    use std::process::{Command, Stdio};

    let programa = if cfg!(windows) {
        "explorer"
    } else if cfg!(target_os = "macos") {
        "open"
    } else {
        "xdg-open"
    };
    let mut filho = Command::new(programa)
        .arg(alvo)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("não executei {programa}: {e}"))?;
    // Alguém precisa esperar o filho, ou ele vira zumbi.
    std::thread::spawn(move || filho.wait());
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn so_abre_enderecos_da_web() {
        for url in ["file:///etc/passwd", "javascript:alert(1)", "--help", ""] {
            assert!(abrir_url(url).is_err(), "{url}");
        }
    }
}
