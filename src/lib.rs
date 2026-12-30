//! O app inteiro. No desktop, `src/main.rs` chama [`run`]; no Android, a
//! `NativeActivity` carrega esta biblioteca e chama o `android_main`.

use std::path::{Path, PathBuf};

use glacier_ui::GlacierDaemon;
use glacier_ui::iced::window;
#[cfg(not(target_os = "android"))]
use glacier_ui::tray::{TrayConfig, TrayItem};
use serde_json::Value;

mod biblioteca;
mod downloads;
#[cfg(any(target_os = "android", test))]
mod embutidas;
#[cfg(any(target_os = "android", test))]
mod fundo;
#[cfg(target_os = "android")]
mod https;
mod imagens;
mod legendas;
mod midia;
mod pastas;
#[cfg(not(target_os = "android"))]
mod player;
#[cfg(target_os = "android")]
#[path = "player_android.rs"]
mod player;
mod remoto;
mod services;
mod stream;
#[cfg(target_os = "android")]
mod tela;
mod torrents;

// Sem `.main`, o runner abre `views/app.gv`, cuja raiz é o `app(...)`. Só passa
// por aqui o que precisa existir antes da janela: moldura, bandeja e idiomas.
pub fn run() -> glacier_ui::iced::Result {
    let dados = &pastas::pastas().dados;
    proteger(dados);
    let ajustes = ler_ajustes(dados);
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
    let app = com_views(GlacierDaemon::new())
        .compiled_views(glacier_ui::compiled_views!())
        .main_window(janela)
        .default_locale("pt-BR")
        .lua_extension(services::install);
    #[cfg(not(target_os = "android"))]
    let app = if ligado("bandeja") {
        com_bandeja(app)
    } else {
        app
    };
    let fim = app.run();

    // Relê: a opção pode ter mudado com o app aberto.
    let ajustes = ler_ajustes(dados);
    if ajustes["limpar_cache"] == true
        && let Err(e) = imagens::limpar(&pasta_do_cache(&ajustes))
    {
        eprintln!("{e}");
    }
    fim
}

/// `views/` do disco, que é o que dá o hot-reload.
#[cfg(not(target_os = "android"))]
fn com_views(app: GlacierDaemon) -> GlacierDaemon {
    app.locales_dir("views/locales")
}

#[cfg(target_os = "android")]
fn com_views(app: GlacierDaemon) -> GlacierDaemon {
    let views = embutidas::Embutidas::novas();
    views.carregar_idiomas();
    app.assets(std::sync::Arc::new(views))
}

#[cfg(not(target_os = "android"))]
fn com_bandeja(app: GlacierDaemon) -> GlacierDaemon {
    app.tray(bandeja()).on_tray(|id, acoes| match id {
        "abrir" => acoes.open_main(),
        "sair" => acoes.quit(),
        _ => {}
    })
}

#[cfg(not(target_os = "android"))]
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

fn pasta_do_cache(ajustes: &Value) -> PathBuf {
    match ajustes["cache"].as_str() {
        Some(p) if !p.is_empty() => pastas::expandir(p),
        _ => pastas::pastas().cache.clone(),
    }
}

/// As senhas das configurações ficam no `storage`: só o dono abre a pasta.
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

glacier_ui::android_main!(run);
