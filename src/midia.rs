//! O que tocar, e o que o player do Android conta ao fechar.

use std::path::Path;

#[derive(Default)]
pub struct Pedido {
    pub fonte: String,
    /// Identifica a mídia no histórico; volta em `status()`.
    pub chave: String,
    pub titulo: String,
    pub legenda: Option<String>,
    pub inicio: f64,
    pub programa: String,
    pub tela_cheia: bool,
    /// O áudio sai codificado, para o receiver decodificar.
    pub passthrough: bool,
    /// Posições (a partir de 0) entre as faixas embutidas de cada tipo.
    pub faixa_audio: Option<u32>,
    pub faixa_legenda: Option<u32>,
}

/// Só `http(s)` e arquivos que existem: os players aceitam outros protocolos, e
/// alguns abrem dispositivos ou montam grafos de filtros.
pub fn validar(fonte: &str) -> Result<String, String> {
    let fonte = fonte.trim();
    if fonte.is_empty() {
        return Err("nenhuma fonte selecionada".into());
    }
    if fonte.starts_with("http://") || fonte.starts_with("https://") {
        return Ok(fonte.to_string());
    }
    if Path::new(fonte).is_file() {
        return std::path::absolute(fonte)
            .map(|p| p.to_string_lossy().into_owned())
            .map_err(|e| e.to_string());
    }
    Err(format!("arquivo não encontrado: {fonte}"))
}

/// O que a `MainActivity` manda quando não há VLC no aparelho.
#[cfg(any(target_os = "android", test))]
const SEM_VLC: i32 = -100;

/// O fim de uma sessão no VLC do Android.
#[cfg(any(target_os = "android", test))]
#[derive(Debug, PartialEq)]
pub enum Fim {
    /// Posição e duração, em segundos.
    Parou(f64, f64),
    Acabou,
    /// Fechado sem contar onde estava.
    SemPosicao,
    Erro(&'static str),
}

/// `codigo` é o `resultCode` do VLC; os tempos vêm em milissegundos. Quando o
/// vídeo acaba, o VLC manda zeros, e só o servidor sabe que ele leu tudo.
#[cfg(any(target_os = "android", test))]
pub fn fim(codigo: i32, posicao: i64, duracao: i64, leu_tudo: bool) -> Fim {
    match codigo {
        SEM_VLC => Fim::Erro("VLC não encontrado; instale-o pela loja de apps"),
        // `RESULT_CONNECTION_FAILED` e `RESULT_PLAYBACK_ERROR`.
        2 | 3 => Fim::Erro("o VLC não abriu o vídeo"),
        _ if posicao > 0 && duracao > 0 => {
            Fim::Parou(posicao as f64 / 1000.0, duracao as f64 / 1000.0)
        }
        // `RESULT_OK`. Fechado pelo sistema, seria 0.
        -1 if leu_tudo => Fim::Acabou,
        // Zeros apagariam a retomada.
        _ => Fim::SemPosicao,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recusa_o_que_nao_e_midia() {
        assert!(validar("").is_err());
        assert!(validar("magnet:?xt=urn:btih:x").is_err());
        assert!(validar("av://lavfi:testsrc").is_err());
        assert!(validar("/nao/existe.mp4").is_err());
        assert!(validar("https://exemplo.org/a.mp4").is_ok());
    }

    #[test]
    fn fim_do_vlc_do_android() {
        let parou = Fim::Parou(90.5, 888.0);
        assert_eq!(fim(-1, 90_500, 888_000, false), parou);
        // Perto do fim o VLC já leu tudo, mas a posição que ele diz vale mais.
        assert_eq!(fim(-1, 90_500, 888_000, true), parou);
        assert_eq!(fim(-1, 0, 0, true), Fim::Acabou);
        assert_eq!(fim(-1, 0, 0, false), Fim::SemPosicao);
        assert_eq!(fim(0, 0, 0, true), Fim::SemPosicao);
        assert!(matches!(fim(3, 0, 0, false), Fim::Erro(_)));
        assert!(matches!(fim(SEM_VLC, 0, 0, false), Fim::Erro(_)));
    }
}
