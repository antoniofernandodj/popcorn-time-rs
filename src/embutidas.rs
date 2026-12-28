//! `views/` dentro da biblioteca: no Android ela não existe no disco.
//!
//! O `EmbeddedDirs` do Glacier só acha o que foi embutido. As capas são
//! gravadas no cache e a tela as pede pelo caminho absoluto, então esses
//! caminhos vão ao disco.

use std::borrow::Cow;
use std::io::Result;
use std::path::{Path, PathBuf};
use std::time::SystemTime;

use glacier_ui::{AssetSource, DiskAssets, EmbeddedDirs, i18n};

const IDIOMAS: &str = "views/locales";

#[derive(Debug)]
pub struct Embutidas(EmbeddedDirs);

impl Embutidas {
    pub fn novas() -> Self {
        Self(glacier_ui::embed_dirs! {
            "views/" => "$CARGO_MANIFEST_DIR/views",
        })
    }

    /// O `locales_dir` do Glacier só lê do disco.
    pub fn carregar_idiomas(&self) {
        for arquivo in self.list(IDIOMAS) {
            let Some(idioma) = arquivo.strip_suffix(".json") else {
                continue;
            };
            let lido = self
                .read_to_string(&format!("{IDIOMAS}/{arquivo}"))
                .map_err(|e| e.to_string())
                .and_then(|json| i18n::load_json(idioma, &json));
            if let Err(e) = lido {
                eprintln!("{e}");
            }
        }
    }

    fn fonte(&self, caminho: &str) -> &dyn AssetSource {
        if Path::new(caminho).is_absolute() {
            &DiskAssets
        } else {
            &self.0
        }
    }
}

impl AssetSource for Embutidas {
    fn read_bytes(&self, caminho: &str) -> Result<Cow<'static, [u8]>> {
        self.fonte(caminho).read_bytes(caminho)
    }

    fn read_to_string(&self, caminho: &str) -> Result<Cow<'static, str>> {
        self.fonte(caminho).read_to_string(caminho)
    }

    fn disk_path(&self, caminho: &str) -> Option<PathBuf> {
        self.fonte(caminho).disk_path(caminho)
    }

    fn exists(&self, caminho: &str) -> bool {
        self.fonte(caminho).exists(caminho)
    }

    fn list(&self, pasta: &str) -> Vec<String> {
        self.fonte(pasta).list(pasta)
    }

    fn modified(&self, caminho: &str) -> Option<SystemTime> {
        self.fonte(caminho).modified(caminho)
    }

    fn supports_reload(&self) -> bool {
        false
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn views_vem_de_dentro_e_as_capas_do_disco() {
        let e = Embutidas::novas();
        assert!(e.exists("views/app.gv"));
        assert_eq!(e.disk_path("views/app.gv"), None);
        assert!(!e.exists("Cargo.toml"));

        let capa = std::env::temp_dir()
            .join(format!("ptrs-embutidas-{}.jpg", std::process::id()));
        std::fs::write(&capa, b"capa").unwrap();
        let caminho = capa.to_str().unwrap();
        assert_eq!(&*e.read_bytes(caminho).unwrap(), b"capa");
        assert_eq!(e.disk_path(caminho).as_ref(), Some(&capa));
        std::fs::remove_file(&capa).unwrap();
    }

    #[test]
    fn os_idiomas_entram_sem_disco() {
        let e = Embutidas::novas();
        let mut arquivos = e.list(IDIOMAS);
        arquivos.sort();
        assert_eq!(arquivos, ["en.json", "pt-BR.json"]);

        e.carregar_idiomas();
        assert!(i18n::set_active("en").is_some());
        assert!(i18n::set_active("pt-BR").is_some());
    }
}
