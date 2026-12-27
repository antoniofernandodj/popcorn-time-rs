//! Pontes Rust→Luau do app.
//!
//! O Glacier cobre rede, arquivos e storage. O que falta para um cliente de
//! mídia é execução específica do ambiente: abrir o player externo e falar com
//! o motor de torrent. Mantemos as funções fechadas por domínio em vez de
//! expor um `shell.run()` genérico ao script.

use std::path::PathBuf;
use std::process::Command;

use glacier_ui::mlua::{self, Lua};

/// Registra o global `media` nas VMs Luau.
///
/// ```lua
/// local res = media.play("/home/.../filme.mkv")
/// if not res.ok then toast({ message = res.error, kind = "error" }) end
/// ```
pub fn install(lua: &Lua) -> mlua::Result<()> {
    let media = lua.create_table()?;

    let play =
        lua.create_function(|lua, source: String| command_result(lua, play_source(&source)))?;
    media.set("play", play)?;

    let torrent_add =
        lua.create_function(|lua, uri: String| command_result(lua, add_torrent(&uri)))?;
    media.set("torrent_add", torrent_add)?;

    let torrent_stop = lua.create_function(|lua, ()| command_result(lua, stop_torrents()))?;
    media.set("torrent_stop", torrent_stop)?;

    lua.globals().set("media", media)?;
    Ok(())
}

fn command_result(lua: &Lua, result: Result<String, String>) -> mlua::Result<mlua::Table> {
    match result {
        Ok(message) => lua_ok(lua, message),
        Err(message) => lua_error(lua, message),
    }
}

fn lua_ok(lua: &Lua, message: String) -> mlua::Result<mlua::Table> {
    let saida = lua.create_table()?;
    saida.set("ok", true)?;
    saida.set("message", message)?;
    Ok(saida)
}

fn lua_error(lua: &Lua, message: String) -> mlua::Result<mlua::Table> {
    let saida = lua.create_table()?;
    saida.set("ok", false)?;
    saida.set("error", message)?;
    Ok(saida)
}

fn play_source(source: &str) -> Result<String, String> {
    let source = source.trim();
    if source.is_empty() {
        return Err("nenhuma fonte selecionada".into());
    }
    if source.starts_with("magnet:?") {
        return Err("use Adicionar torrent antes de reproduzir um magnet".into());
    }

    let mut command = Command::new("mpv");
    command
        .arg("--force-window=yes")
        .arg("--keep-open=no")
        .arg(source);
    spawn(command, "mpv")
}

fn add_torrent(uri: &str) -> Result<String, String> {
    let uri = uri.trim();
    if uri.is_empty() {
        return Err("magnet ou .torrent vazio".into());
    }
    if !uri.starts_with("magnet:?xt=urn:btih:")
        && !uri.starts_with("http://")
        && !uri.starts_with("https://")
        && !uri.ends_with(".torrent")
    {
        return Err("fonte precisa ser magnet, URL .torrent ou arquivo .torrent".into());
    }

    let download_dir = downloads_dir()?;
    std::fs::create_dir_all(&download_dir)
        .map_err(|e| format!("não criei {}: {e}", download_dir.display()))?;

    let mut command = Command::new("rqbit");
    command
        .arg("download")
        .arg("-o")
        .arg(&download_dir)
        .arg(uri);
    spawn(command, "rqbit")
}

fn stop_torrents() -> Result<String, String> {
    let output = Command::new("pkill")
        .args(["-TERM", "rqbit"])
        .output()
        .map_err(|e| format!("pkill indisponível: {e}"))?;
    if output.status.success() {
        Ok("torrents interrompidos".into())
    } else {
        Err("nenhum processo rqbit em execução".into())
    }
}

fn spawn(mut command: Command, name: &str) -> Result<String, String> {
    match command.spawn() {
        Ok(child) => Ok(format!("{name} iniciado (pid {})", child.id())),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
            Err(format!("{name} não encontrado no PATH"))
        }
        Err(e) => Err(format!("não iniciei {name}: {e}")),
    }
}

fn downloads_dir() -> Result<PathBuf, String> {
    let home = std::env::var("HOME").map_err(|_| "HOME não definido".to_string())?;
    Ok(PathBuf::from(home)
        .join("Downloads")
        .join("popcorn-time-rs"))
}
