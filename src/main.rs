use std::path::{Path, PathBuf};

use glacier_ui::GlacierDaemon;
use glacier_ui::iced::window;
use glacier_ui::tray::{TrayConfig, TrayItem};
use serde_json::Value;

mod biblioteca;
mod downloads;
mod imagens;
mod jellyfin;
mod player;
mod remoto;
mod services;
mod stream;
mod torrents;

// Sem `.main`, o runner abre `views/app.gv`, cuja raiz é o `app(...)`. Só passa
// por aqui o que precisa existir antes da janela: moldura, bandeja e idiomas.
fn main() -> glacier_ui::iced::Result {
    let dados = torrents::pasta_de_dados();
    proteger(&dados);
    let ajustes = ler_ajustes(&dados);
    let ligado = |nome: &str| ajustes[nome] == true;

    let janela = window::Settings {
        decorations: ligado("moldura_nativa"),
        level: if ligado("sempre_visivel") {
            window::Level::AlwaysOnTop
        } else {
            window::Level::Normal
        },
        ..Default::default()
    };
    let mut app = GlacierDaemon::new()
        .main_window(janela)
        .locales_dir("views/locales")
        .default_locale("pt-BR")
        .lua_extension(services::install);
    if ligado("bandeja") {
        app = app.tray(bandeja()).on_tray(|id, acoes| match id {
            "abrir" => acoes.open_main(),
            "sair" => acoes.quit(),
            _ => {}
        });
    }
    let fim = app.run();

    // Relê: a opção pode ter mudado com o app aberto.
    let ajustes = ler_ajustes(&dados);
    if ajustes["limpar_cache"] == true
        && let Some(cache) = pasta_do_cache(&ajustes)
        && let Err(e) = imagens::limpar(&cache)
    {
        eprintln!("{e}");
    }
    fim
}

fn bandeja() -> TrayConfig {
    TrayConfig {
        icon: std::fs::read("views/assets/icone.png").unwrap_or_default(),
        tooltip: "Popcorn Time Rs".into(),
        items: vec![
            TrayItem::button("abrir", "Abrir"),
            TrayItem::separator(),
            TrayItem::button("sair", "Sair"),
        ],
    }
}

/// O `storage` do Luau, onde a tela de configurações grava.
fn ler_ajustes(dados: &Path) -> Value {
    std::fs::read(dados.join(".glacier-storage/app.json"))
        .ok()
        .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
        .map_or(Value::Null, |mut v| v["ajustes"].take())
}

fn pasta_do_cache(ajustes: &Value) -> Option<PathBuf> {
    match ajustes["cache"].as_str() {
        Some(p) if !p.is_empty() => Some(services::expandir(p)),
        _ => dirs::cache_dir().map(|c| c.join("popcorn-time-rs")),
    }
}

/// O token do Jellyfin fica no `storage`: só o dono pode abrir a pasta.
fn proteger(dados: &Path) {
    let _ = std::fs::create_dir_all(dados);
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(
            dados,
            std::fs::Permissions::from_mode(0o700),
        );
    }
}
