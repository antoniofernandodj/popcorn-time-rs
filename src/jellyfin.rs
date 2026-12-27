//! A conta do Jellyfin em uso.
//!
//! O script faz o login e as consultas; aqui fica só o que não pode passar pela
//! linha de comando do player nem pela lista de downloads: o cabeçalho com o
//! token. Ele acompanha apenas pedidos ao endereço do servidor configurado.

use std::sync::{Mutex, MutexGuard};

struct Conta {
    /// Sem a barra final.
    base: String,
    cabecalho: String,
}

static CONTA: Mutex<Option<Conta>> = Mutex::new(None);

fn conta() -> MutexGuard<'static, Option<Conta>> {
    CONTA.lock().unwrap_or_else(|e| e.into_inner())
}

/// Endereço ou cabeçalho vazio desconecta.
pub fn configurar(base: &str, cabecalho: &str) -> Result<String, String> {
    let base = base.trim().trim_end_matches('/');
    if base.is_empty() || cabecalho.is_empty() {
        *conta() = None;
        return Ok("Jellyfin desconectado".into());
    }
    if !base.starts_with("http://") && !base.starts_with("https://") {
        return Err(
            "o endereço do Jellyfin precisa começar com http:// ou https://"
                .into(),
        );
    }
    if reqwest::header::HeaderValue::from_str(cabecalho).is_err() {
        return Err("credencial do Jellyfin inválida".into());
    }
    *conta() = Some(Conta {
        base: base.to_string(),
        cabecalho: cabecalho.to_string(),
    });
    Ok("Jellyfin conectado".into())
}

/// O `Authorization` para `url`, se ela for do servidor configurado.
pub fn cabecalho_para(url: &str) -> Option<String> {
    let guarda = conta();
    let c = guarda.as_ref()?;
    // A barra evita que `http://casa:80` valha para `http://casa:8096`.
    url.strip_prefix(&c.base)?
        .starts_with('/')
        .then(|| c.cabecalho.clone())
}

/// A URL real de um caminho pedido ao proxy. Só vídeo e legenda passam: a porta
/// é local, mas qualquer processo da máquina a alcança.
pub fn url_do_proxy(caminho: &str, consulta: Option<&str>) -> Option<String> {
    let decodificado = urlencoding::decode(caminho).ok()?;
    if !decodificado.starts_with("Videos/") || decodificado.contains("..") {
        return None;
    }
    let guarda = conta();
    let base = &guarda.as_ref()?.base;
    Some(match consulta {
        Some(q) => format!("{base}/{caminho}?{q}"),
        None => format!("{base}/{caminho}"),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    // Um teste só: a conta é global e os testes rodam em paralelo.
    #[test]
    fn a_credencial_so_vai_ao_servidor_dela() {
        assert!(configurar("ftp://casa", "x").is_err());
        configurar("http://casa:80/jf/", "Token").unwrap();
        assert_eq!(
            cabecalho_para("http://casa:80/jf/Items").as_deref(),
            Some("Token")
        );
        assert_eq!(cabecalho_para("http://casa:80/jfoutro/Items"), None);
        assert_eq!(cabecalho_para("http://casa:8096/jf/Items"), None);
        assert_eq!(cabecalho_para("https://archive.org/x"), None);

        let url = url_do_proxy("Videos/1/stream", Some("static=true"));
        assert_eq!(
            url.as_deref(),
            Some("http://casa:80/jf/Videos/1/stream?static=true")
        );
        assert_eq!(url_do_proxy("Users/Me", None), None);
        assert_eq!(url_do_proxy("Videos/../Users/Me", None), None);
        assert_eq!(url_do_proxy("Videos/%2e%2e/Users/Me", None), None);

        configurar("", "").unwrap();
        assert_eq!(cabecalho_para("http://casa:80/jf/Items"), None);
    }
}
