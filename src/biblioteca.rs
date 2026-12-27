//! Varredura dos vídeos locais.

use std::path::{Path, PathBuf};

const EXTENSOES: &[&str] = &[
    "mp4", "mkv", "avi", "mov", "webm", "m4v", "ogv", "mpg", "mpeg", "ts",
    "wmv", "flv",
];
// A varredura roda na thread da UI: os tetos impedem que apontar para `/` trave
// a janela.
const PROFUNDIDADE: usize = 6;
const MAX_VIDEOS: usize = 1000;
const MAX_ENTRADAS: usize = 20_000;

pub fn eh_video(caminho: &Path) -> bool {
    caminho
        .extension()
        .and_then(|e| e.to_str())
        .is_some_and(|e| EXTENSOES.contains(&e.to_ascii_lowercase().as_str()))
}

/// JSON: `[{ id, title, path, size }]`, em ordem de título, sem repetir arquivo
/// e sem os de `ignorar`.
pub fn varrer(pastas: &[PathBuf], ignorar: &[PathBuf]) -> String {
    let mut achados = Vec::new();
    let mut vistas = 0;
    for pasta in pastas {
        visitar(pasta, 0, &mut vistas, &mut achados);
    }
    achados.retain(|(p, _)| !ignorar.contains(p));
    achados.sort_by_key(|(p, _)| (titulo(p).to_lowercase(), p.clone()));
    achados.dedup_by(|a, b| a.0 == b.0);
    let itens: Vec<_> = achados
        .iter()
        .map(|(p, tamanho)| {
            let caminho = p.to_string_lossy();
            serde_json::json!({
                "id": caminho,
                "title": titulo(p),
                "path": caminho,
                "size": tamanho_legivel(*tamanho),
            })
        })
        .collect();
    serde_json::Value::Array(itens).to_string()
}

fn visitar(
    pasta: &Path,
    nivel: usize,
    vistas: &mut usize,
    achados: &mut Vec<(PathBuf, u64)>,
) {
    let Ok(entradas) = std::fs::read_dir(pasta) else {
        return;
    };
    for entrada in entradas.flatten() {
        *vistas += 1;
        if *vistas > MAX_ENTRADAS || achados.len() >= MAX_VIDEOS {
            return;
        }
        if entrada.file_name().to_string_lossy().starts_with('.') {
            continue;
        }
        // `file_type` não segue symlink: um laço de links não prende a
        // varredura.
        let Ok(tipo) = entrada.file_type() else {
            continue;
        };
        let caminho = entrada.path();
        if tipo.is_dir() && nivel < PROFUNDIDADE {
            visitar(&caminho, nivel + 1, vistas, achados);
        } else if !tipo.is_dir() && eh_video(&caminho) {
            // `metadata` segue: um link para um vídeo conta, um quebrado não.
            if let Ok(meta) = std::fs::metadata(&caminho)
                && meta.is_file()
            {
                achados.push((caminho, meta.len()));
            }
        }
    }
}

fn titulo(caminho: &Path) -> String {
    let nome = caminho.file_stem().unwrap_or_default().to_string_lossy();
    nome.replace(['_', '.'], " ").trim().to_string()
}

pub fn tamanho_legivel(bytes: u64) -> String {
    let mut valor = bytes as f64;
    for unidade in ["B", "KB", "MB", "GB"] {
        if valor < 1024.0 {
            let casas = usize::from(unidade != "B" && valor < 100.0);
            return format!("{valor:.casas$} {unidade}");
        }
        valor /= 1024.0;
    }
    format!("{valor:.1} TB")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn acha_videos_em_subpastas_sem_repetir() {
        let raiz = std::env::temp_dir()
            .join(format!("ptrs-bib-{}", std::process::id()));
        let sub = raiz.join("serie");
        std::fs::create_dir_all(&sub).unwrap();
        std::fs::create_dir_all(raiz.join(".oculta")).unwrap();
        std::fs::write(raiz.join("B_filme.MKV"), "x").unwrap();
        std::fs::write(raiz.join("nota.txt"), "x").unwrap();
        std::fs::write(raiz.join(".oculta/c.mp4"), "x").unwrap();
        std::fs::write(sub.join("a.mp4"), "xy").unwrap();
        std::fs::write(sub.join("baixando.mkv"), "x").unwrap();

        let json = varrer(
            &[raiz.clone(), sub.clone(), raiz.join("nao-existe")],
            &[sub.join("baixando.mkv")],
        );
        std::fs::remove_dir_all(&raiz).unwrap();

        let itens: Vec<serde_json::Value> =
            serde_json::from_str(&json).unwrap();
        let titulos: Vec<_> =
            itens.iter().map(|i| i["title"].as_str().unwrap()).collect();
        assert_eq!(titulos, ["a", "B filme"]);
        assert_eq!(itens[0]["size"], "2 B");
    }

    #[test]
    fn tamanhos() {
        assert_eq!(tamanho_legivel(2048), "2.0 KB");
        assert_eq!(tamanho_legivel(575_274_912), "549 MB");
    }
}
