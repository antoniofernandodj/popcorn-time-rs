//! Capas e fundos: baixa, ajusta ao tamanho da tela e guarda em cache.
//!
//! O `image` do Glacier não recorta nem desfoca, então os arquivos já saem
//! daqui prontos: a capa em 2:3 e o fundo da ficha escurecido, com as bordas em
//! preto.

use std::io::Cursor;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};
use std::time::Duration;

use image::imageops::{self, FilterType};
use image::{DynamicImage, ImageFormat, ImageReader, Limits, RgbImage};
use serde_json::{Value, json};
use tokio::sync::Semaphore;

use crate::torrents::runtime;

const CAPA: (u32, u32) = (300, 441);
/// A capa grande da ficha de um filme.
const CARTAZ: (u32, u32) = (450, 662);
const FUNDO: (u32, u32) = (1280, 720);
const SIMULTANEAS: usize = 6;
const TETO_DO_ARQUIVO: usize = 12 * 1024 * 1024;

static PRONTAS: Mutex<Vec<Value>> = Mutex::new(Vec::new());

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Modo {
    Capa,
    Cartaz,
    /// Some nas quatro bordas: a ficha de um filme.
    Fundo,
    /// Só nas laterais: o topo da ficha de uma série mostra a imagem.
    FundoAberto,
}

impl Modo {
    pub fn ler(nome: &str) -> Result<Self, String> {
        match nome {
            "capa" => Ok(Self::Capa),
            "cartaz" => Ok(Self::Cartaz),
            "fundo" => Ok(Self::Fundo),
            "fundo_aberto" => Ok(Self::FundoAberto),
            outro => Err(format!("modo de imagem desconhecido: {outro}")),
        }
    }
}

/// Pede uma imagem; ela aparece em `prontas`, com o caminho vazio se falhou.
pub fn pedir(
    chave: String,
    url: String,
    destino: PathBuf,
    modo: Modo,
) -> Result<String, String> {
    if !url.starts_with("http://") && !url.starts_with("https://") {
        return Err("a imagem precisa vir de uma URL http(s)".into());
    }
    runtime().spawn(async move {
        static VEZ: OnceLock<Semaphore> = OnceLock::new();
        let vez = VEZ.get_or_init(|| Semaphore::new(SIMULTANEAS)).acquire();
        let _vez = vez.await;
        let ok =
            destino.is_file() || preparar(&url, &destino, modo).await.is_ok();
        let caminho = if ok {
            destino.to_string_lossy()
        } else {
            "".into()
        };
        let aviso = json!({ "key": chave, "path": caminho });
        PRONTAS
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .push(aviso);
    });
    Ok("imagem pedida".into())
}

/// JSON: `[{ key, path }]` do que ficou pronto desde a última chamada.
pub fn prontas() -> String {
    let itens =
        std::mem::take(&mut *PRONTAS.lock().unwrap_or_else(|e| e.into_inner()));
    Value::Array(itens).to_string()
}

async fn preparar(url: &str, destino: &Path, modo: Modo) -> anyhow::Result<()> {
    let mut pedido = cliente().get(url);
    if let Some(cabecalho) = crate::jellyfin::cabecalho_para(url) {
        pedido = pedido.header(reqwest::header::AUTHORIZATION, cabecalho);
    }
    let mut resposta = pedido.send().await?.error_for_status()?;
    let mut bytes = Vec::new();
    while let Some(pedaco) = resposta.chunk().await? {
        anyhow::ensure!(
            bytes.len() + pedaco.len() <= TETO_DO_ARQUIVO,
            "imagem grande demais"
        );
        bytes.extend_from_slice(&pedaco);
    }
    let destino = destino.to_path_buf();
    tokio::task::spawn_blocking(move || gravar(&bytes, &destino, modo)).await?
}

fn cliente() -> &'static reqwest::Client {
    static CLIENTE: OnceLock<reqwest::Client> = OnceLock::new();
    CLIENTE.get_or_init(|| {
        reqwest::Client::builder()
            .timeout(Duration::from_secs(30))
            .build()
            .unwrap_or_default()
    })
}

fn gravar(bytes: &[u8], destino: &Path, modo: Modo) -> anyhow::Result<()> {
    let mut leitor =
        ImageReader::new(Cursor::new(bytes)).with_guessed_format()?;
    // Um arquivo pequeno pode declarar dimensões enormes.
    let mut limites = Limits::default();
    limites.max_image_width = Some(10_000);
    limites.max_image_height = Some(10_000);
    limites.max_alloc = Some(256 * 1024 * 1024);
    leitor.limits(limites);
    let original = leitor.decode()?;
    let pronta = match modo {
        Modo::Capa => capa(&original, CAPA),
        Modo::Cartaz => capa(&original, CARTAZ),
        Modo::Fundo => fundo(&original, true),
        Modo::FundoAberto => fundo(&original, false),
    };
    if let Some(pasta) = destino.parent() {
        std::fs::create_dir_all(pasta)?;
    }
    // Grava ao lado e renomeia: um corte no meio não deixa uma capa quebrada.
    let temporario = destino.with_extension("tmp");
    pronta.save_with_format(&temporario, ImageFormat::Jpeg)?;
    std::fs::rename(temporario, destino)?;
    Ok(())
}

fn capa(original: &DynamicImage, (l, a): (u32, u32)) -> RgbImage {
    let proporcao = original.width() as f32 / original.height().max(1) as f32;
    if proporcao <= 0.85 {
        return original
            .resize_to_fill(l, a, FilterType::Triangle)
            .to_rgb8();
    }
    // Uma cena deitada (o Internet Archive só tem dessas) perderia as laterais:
    // ela fica inteira, sobre uma versão desfocada dela mesma.
    let mut base = desfocado(original, l, a, 0.45);
    let frente = original.resize(l, a, FilterType::Triangle).to_rgb8();
    let y = (a - frente.height()) / 2;
    imageops::overlay(&mut base, &frente, 0, y.into());
    base
}

fn fundo(original: &DynamicImage, fechado: bool) -> RgbImage {
    let (l, a) = FUNDO;
    let mut saida = desfocado(original, l, a, if fechado { 0.38 } else { 0.6 });
    // Some nas bordas: a janela raramente é 16:9, e a emenda não aparece.
    for (x, y, pixel) in saida.enumerate_pixels_mut() {
        let borda = |v: u32, total: u32| {
            let distancia = v.min(total - 1 - v) as f32 / total as f32;
            (distancia / 0.22).min(1.0)
        };
        let peso = if fechado {
            borda(x, l) * borda(y, a)
        } else {
            borda(x, l).sqrt()
        };
        for canal in &mut pixel.0 {
            *canal = (f32::from(*canal) * peso) as u8;
        }
    }
    saida
}

/// Desfoca em miniatura e amplia: o resultado é o mesmo e custa uma fração.
fn desfocado(original: &DynamicImage, l: u32, a: u32, brilho: f32) -> RgbImage {
    let mini = original
        .resize_to_fill(l / 8, a / 8, FilterType::Triangle)
        .to_rgb8();
    let mut mini = imageops::fast_blur(&mini, 3.0);
    for pixel in mini.pixels_mut() {
        for canal in &mut pixel.0 {
            *canal = (f32::from(*canal) * brilho) as u8;
        }
    }
    imageops::resize(&mini, l, a, FilterType::CatmullRom)
}

/// Apaga só as subpastas que o app cria no cache, nunca a pasta em si: ela é
/// escolhida pelo usuário e pode ter outras coisas dentro.
pub fn limpar(cache: &Path) -> Result<String, String> {
    for nome in ["capas", "fundos", "legendas"] {
        let pasta = cache.join(nome);
        if pasta.is_dir() {
            std::fs::remove_dir_all(&pasta)
                .map_err(|e| format!("não limpei {}: {e}", pasta.display()))?;
        }
    }
    Ok("cache limpo".into())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn jpeg(l: u32, a: u32) -> Vec<u8> {
        let mut saida = Cursor::new(Vec::new());
        DynamicImage::ImageRgb8(RgbImage::from_pixel(
            l,
            a,
            image::Rgb([200, 100, 50]),
        ))
        .write_to(&mut saida, ImageFormat::Jpeg)
        .unwrap();
        saida.into_inner()
    }

    #[test]
    fn grava_no_tamanho_da_tela_e_limpa_so_o_que_e_seu() {
        let raiz = std::env::temp_dir()
            .join(format!("ptrs-img-{}", std::process::id()));
        for (origem, modo, nome, tamanho) in [
            (jpeg(180, 124), Modo::Capa, "capas/a.jpg", CAPA),
            (jpeg(400, 600), Modo::Capa, "capas/b.jpg", CAPA),
            (jpeg(400, 600), Modo::Cartaz, "capas/d.jpg", CARTAZ),
            (jpeg(640, 360), Modo::Fundo, "fundos/a.jpg", FUNDO),
            (jpeg(640, 360), Modo::FundoAberto, "fundos/b.jpg", FUNDO),
        ] {
            let destino = raiz.join(nome);
            gravar(&origem, &destino, modo).unwrap();
            assert_eq!(image::image_dimensions(&destino).unwrap(), tamanho);
        }
        assert!(
            gravar(b"nada", &raiz.join("capas/c.jpg"), Modo::Capa).is_err()
        );

        std::fs::write(raiz.join("meu.txt"), "x").unwrap();
        limpar(&raiz).unwrap();
        let sobrou: Vec<_> =
            std::fs::read_dir(&raiz).unwrap().flatten().collect();
        std::fs::remove_dir_all(&raiz).unwrap();
        assert_eq!(sobrou.len(), 1);
    }

    #[test]
    fn a_cena_deitada_fica_inteira() {
        let mut cena =
            RgbImage::from_pixel(180, 124, image::Rgb([255, 255, 255]));
        cena.put_pixel(0, 62, image::Rgb([255, 255, 255]));
        let capa = capa(&DynamicImage::ImageRgb8(cena), CAPA);
        // O meio é a cena; o topo, a versão escurecida.
        assert!(capa.get_pixel(150, 220).0[0] > 240);
        assert!(capa.get_pixel(150, 5).0[0] < 140);
    }

    #[test]
    fn modos() {
        assert_eq!(Modo::ler("capa"), Ok(Modo::Capa));
        assert_eq!(Modo::ler("fundo_aberto"), Ok(Modo::FundoAberto));
        assert!(Modo::ler("outro").is_err());
        assert!(
            pedir(
                "k".into(),
                "file:///etc/passwd".into(),
                "/x".into(),
                Modo::Capa
            )
            .is_err()
        );
    }
}
