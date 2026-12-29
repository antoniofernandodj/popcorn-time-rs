//! Onde o app grava. Só este módulo decide caminho: os outros perguntam.
//!
//! No Android não há `HOME`, e o `dirs` devolve caminhos relativos a `/`, que é
//! somente leitura. Lá tudo parte do `filesDir`, que o Glacier conhece.

#[cfg(any(target_os = "android", test))]
use std::path::Path;
use std::path::PathBuf;
use std::sync::OnceLock;

const APP: &str = "popcorn-time-rs";

#[derive(Debug, PartialEq)]
pub struct Pastas {
    /// A sessão dos torrents e os registros do app. É a mesma pasta em que o
    /// Glacier guarda o `storage`: o `main` lê os ajustes dela.
    pub dados: PathBuf,
    /// O que dá para refazer: capas, legendas e a tabela DHT.
    pub cache: PathBuf,
    /// Os vídeos do usuário, que a biblioteca lista.
    pub videos: PathBuf,
    pub downloads: PathBuf,
}

/// Os padrões. A tela de configurações pode trocar todas, menos `dados`.
pub fn pastas() -> &'static Pastas {
    static PASTAS: OnceLock<Pastas> = OnceLock::new();
    PASTAS.get_or_init(do_sistema)
}

#[cfg(not(target_os = "android"))]
fn do_sistema() -> Pastas {
    let casa = casa().unwrap_or_default();
    let ou_temp = |p: Option<PathBuf>| p.unwrap_or_else(std::env::temp_dir);
    Pastas {
        dados: ou_temp(dirs::data_dir()).join(APP),
        cache: ou_temp(dirs::cache_dir()).join(APP),
        videos: dirs::video_dir().unwrap_or_else(|| casa.join("Videos")),
        downloads: dirs::download_dir()
            .unwrap_or_else(|| casa.join("Downloads"))
            .join(APP),
    }
}

#[cfg(target_os = "android")]
fn do_sistema() -> Pastas {
    use glacier_ui::android::{diretorio_de_dados, diretorio_externo};

    let dados = diretorio_de_dados().unwrap_or_else(std::env::temp_dir);
    do_android(dados, diretorio_externo())
}

/// `dados` é o `filesDir`; `externa`, o `getExternalFilesDir`, que não pede
/// permissão e aceita os caminhos comuns de que o motor de torrents precisa.
/// Sem ela (armazenamento não montado), os vídeos vão para a memória interna.
#[cfg(any(target_os = "android", test))]
fn do_android(dados: PathBuf, externa: Option<PathBuf>) -> Pastas {
    // O `cacheDir`, irmão do `filesDir`, só serve sem armazenamento externo:
    // nenhum gerenciador de arquivos o abre.
    let cache = externa
        .as_deref()
        .and_then(publica)
        .map(|p| p.join("cache"))
        .unwrap_or_else(|| dados.with_file_name("cache").join(APP));
    let grandes = externa.unwrap_or_else(|| dados.clone());
    Pastas {
        cache,
        videos: grandes.join("videos"),
        downloads: grandes.join("downloads"),
        dados,
    }
}

/// `…/Android/data/<app>/files` → `…/Android/media/<app>`, que também é do app
/// e não pede permissão, mas que os outros apps podem ler.
#[cfg(any(target_os = "android", test))]
fn publica(externa: &Path) -> Option<PathBuf> {
    let app = externa.parent()?;
    let data = app.parent()?;
    if !data.ends_with("Android/data") {
        return None;
    }
    Some(data.with_file_name("media").join(app.file_name()?))
}

fn casa() -> Option<PathBuf> {
    #[cfg(target_os = "android")]
    return None;
    #[cfg(not(target_os = "android"))]
    dirs::home_dir()
}

/// `~` e `~/x` viram a pasta do usuário; o resto passa intacto.
pub fn expandir(caminho: &str) -> PathBuf {
    let caminho = caminho.trim();
    match (caminho.strip_prefix('~'), casa()) {
        (Some(""), Some(casa)) => casa,
        (Some(resto), Some(casa)) if resto.starts_with('/') => {
            casa.join(&resto[1..])
        }
        _ => PathBuf::from(caminho),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn til_so_expande_no_comeco() {
        let casa = dirs::home_dir().unwrap();
        assert_eq!(expandir("~"), casa);
        assert_eq!(expandir(" ~/Videos "), casa.join("Videos"));
        assert_eq!(expandir("/a/~b"), PathBuf::from("/a/~b"));
        assert_eq!(expandir("~outro/x"), PathBuf::from("~outro/x"));
    }

    /// Mudar um destes perde os dados de quem já usa o app.
    #[test]
    fn no_desktop_ficam_onde_sempre_estiveram() {
        let p = pastas();
        assert_eq!(p.dados, dirs::data_dir().unwrap().join(APP));
        assert_eq!(p.cache, dirs::cache_dir().unwrap().join(APP));
        assert!(p.downloads.ends_with(APP));
        assert!(p.videos.is_absolute() && p.downloads.is_absolute());
    }

    #[test]
    fn no_android_partem_da_pasta_do_app() {
        let raiz = Path::new("/data/user/0/com.x");
        let fora = Path::new("/storage/emulated/0/Android/data/com.x/files");

        let p = do_android(raiz.join("files"), Some(fora.into()));
        assert_eq!(p.dados, raiz.join("files"));
        let media = Path::new("/storage/emulated/0/Android/media/com.x");
        assert_eq!(p.cache, media.join("cache"));
        assert_eq!(p.videos, fora.join("videos"));
        assert_eq!(p.downloads, fora.join("downloads"));

        let p = do_android(raiz.join("files"), None);
        assert_eq!(p.downloads, raiz.join("files/downloads"));
        assert_eq!(p.cache, raiz.join("cache").join(APP));
        assert_eq!(publica(Path::new("/mnt/x/files")), None);
    }
}
