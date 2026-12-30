//! As legendas do player de dentro: o hash que o OpenSubtitles usa para achar a
//! de uma versão exata do vídeo, e a pasta em que cada vídeo guarda as suas.

use std::fs::{self, File};
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::sync::{Mutex, MutexGuard};

use tokio::task::JoinHandle;

use crate::midia::validar;
use crate::pastas::pastas;
use crate::torrents::runtime;

/// O hash lê isto do começo e isto do fim.
const PONTA: u64 = 64 * 1024;
/// Uma legenda em imagem (PGS) passa de 20 MB.
const MAIOR: u64 = 64 * 1024 * 1024;

type Hash = Result<String, String>;

#[derive(Default)]
struct Pedido {
    fonte: String,
    hash: Option<Hash>,
    tarefa: Option<JoinHandle<()>>,
}

static PEDIDO: Mutex<Option<Pedido>> = Mutex::new(None);

fn pedido() -> MutexGuard<'static, Option<Pedido>> {
    PEDIDO.lock().unwrap_or_else(|e| e.into_inner())
}

/// JSON: `{ state, hash }`, com `state` em `lendo`, `pronto` ou `erro`. A
/// primeira chamada começa a ler: num torrent, as duas pontas podem demorar.
pub fn hash(fonte: &str) -> String {
    let mut p = pedido();
    if p.as_ref().is_none_or(|p| p.fonte != fonte) {
        largar(&mut p);
        *p = Some(comecar(fonte));
    }
    let (estado, hash) = match p.as_ref().and_then(|p| p.hash.as_ref()) {
        None => ("lendo", ""),
        Some(Ok(h)) => ("pronto", h.as_str()),
        Some(Err(_)) => ("erro", ""),
    };
    serde_json::json!({ "state": estado, "hash": hash }).to_string()
}

/// O vídeo fechou: a leitura à espera de peças não segue pedindo-as.
pub fn parar() {
    largar(&mut pedido());
}

fn largar(p: &mut Option<Pedido>) {
    if let Some(t) = p.take().and_then(|p| p.tarefa) {
        t.abort();
    }
}

fn comecar(fonte: &str) -> Pedido {
    let novo = |hash, tarefa| Pedido {
        fonte: fonte.into(),
        hash,
        tarefa,
    };
    let endereco = match validar(fonte) {
        Ok(e) => e,
        Err(e) => return novo(Some(Err(e)), None),
    };
    if !endereco.starts_with("http") {
        let hash = do_arquivo(Path::new(&endereco)).map_err(|e| e.to_string());
        return novo(Some(hash), None);
    }
    let dono = fonte.to_string();
    let tarefa = runtime().spawn(async move {
        let hash = da_rede(&endereco).await.map_err(|e| e.to_string());
        if let Some(p) = pedido().as_mut().filter(|p| p.fonte == dono) {
            p.hash = Some(hash);
        }
    });
    novo(None, Some(tarefa))
}

fn do_arquivo(caminho: &Path) -> anyhow::Result<String> {
    let mut arquivo = File::open(caminho)?;
    let total = arquivo.metadata()?.len();
    anyhow::ensure!(total >= PONTA, "o vídeo é pequeno demais");
    let mut comeco = vec![0; PONTA as usize];
    let mut fim = comeco.clone();
    arquivo.read_exact(&mut comeco)?;
    arquivo.seek(SeekFrom::Start(total - PONTA))?;
    arquivo.read_exact(&mut fim)?;
    Ok(calcular(total, &comeco, &fim))
}

async fn da_rede(url: &str) -> anyhow::Result<String> {
    let cliente = reqwest::Client::new();
    let ler = async |de: u64, total: Option<u64>| {
        let faixa = format!("bytes={de}-{}", de + PONTA - 1);
        let r = cliente.get(url).header("range", faixa).send().await?;
        // Sem `Range`, viria o filme inteiro.
        anyhow::ensure!(r.status().as_u16() == 206, "sem leitura por trecho");
        let total = total.or_else(|| {
            let faixa = r.headers().get("content-range")?.to_str().ok()?;
            faixa.rsplit_once('/')?.1.parse().ok()
        });
        let dados = r.bytes().await?;
        anyhow::ensure!(dados.len() as u64 == PONTA, "veio um pedaço");
        Ok((dados, total.unwrap_or_default()))
    };
    let (comeco, total) = ler(0, None).await?;
    anyhow::ensure!(total >= PONTA, "o servidor não disse o tamanho");
    let (fim, _) = ler(total - PONTA, Some(total)).await?;
    Ok(calcular(total, &comeco, &fim))
}

/// O tamanho mais a soma das duas pontas, lidas como inteiros de 64 bits.
fn calcular(total: u64, comeco: &[u8], fim: &[u8]) -> String {
    let soma = |dados: &[u8]| {
        dados
            .as_chunks::<8>()
            .0
            .iter()
            .fold(0u64, |s, oito| s.wrapping_add(u64::from_le_bytes(*oito)))
    };
    let hash = total.wrapping_add(soma(comeco)).wrapping_add(soma(fim));
    format!("{hash:016x}")
}

fn pasta(raiz: &Path, chave: &str) -> PathBuf {
    // FNV-1a: o `Hasher` da biblioteca padrão pode mudar entre versões.
    let nome = chave.bytes().fold(0xcbf2_9ce4_8422_2325u64, |h, b| {
        (h ^ u64::from(b)).wrapping_mul(0x0100_0000_01b3)
    });
    raiz.join("legendas").join(format!("{nome:016x}"))
}

/// Copia a legenda para a pasta do vídeo e devolve onde ela ficou: o arquivo
/// que a pessoa soltou na janela pode sair de onde estava.
pub fn guardar(caminho: &str, chave: &str) -> Result<String, String> {
    guardar_em(&pastas().dados, Path::new(caminho), chave)
        .map(|p| p.to_string_lossy().into_owned())
        .map_err(|e| e.to_string())
}

fn guardar_em(
    raiz: &Path,
    origem: &Path,
    chave: &str,
) -> anyhow::Result<PathBuf> {
    let pasta = pasta(raiz, chave);
    if origem.parent() == Some(&pasta) {
        return Ok(origem.into());
    }
    let tamanho = fs::metadata(origem)?.len();
    anyhow::ensure!(tamanho <= MAIOR, "a legenda é grande demais");
    let nome = origem
        .file_name()
        .ok_or_else(|| anyhow::anyhow!("sem nome"))?;
    fs::create_dir_all(&pasta)?;
    let destino = pasta.join(nome);
    fs::copy(origem, &destino)?;
    // O VobSub são dois arquivos: um tem as imagens, e o outro, os tempos.
    let par = match origem.extension().and_then(|e| e.to_str()) {
        Some("idx") => "sub",
        Some("sub") => "idx",
        _ => return Ok(destino),
    };
    let irmao = origem.with_extension(par);
    if fs::metadata(&irmao).is_ok_and(|m| m.len() <= MAIOR) {
        fs::copy(&irmao, destino.with_extension(par))?;
    }
    Ok(destino)
}

/// Apaga as legendas guardadas de um vídeo.
pub fn esquecer(chave: &str) {
    let _ = fs::remove_dir_all(pasta(&pastas().dados, chave));
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temporaria(nome: &str) -> PathBuf {
        let p = std::env::temp_dir()
            .join(format!("ptrs-legendas-{nome}-{}", std::process::id()));
        fs::create_dir_all(&p).unwrap();
        p
    }

    fn video() -> Vec<u8> {
        let mut v = vec![0u8; 200_000];
        v[0] = 1;
        v[7] = 0x80;
        v[199_999] = 0x80;
        v[100_000] = 9; // no meio: não conta
        v
    }

    #[test]
    fn hash_do_opensubtitles() {
        // 200000 + 0x8000000000000001 + 0x8000000000000000, em 64 bits.
        let v = video();
        let p = PONTA as usize;
        let hash = calcular(200_000, &v[..p], &v[v.len() - p..]);
        assert_eq!(hash, format!("{:016x}", 200_001));
        let pasta = temporaria("hash");
        fs::write(pasta.join("v.mkv"), &v).unwrap();
        fs::write(pasta.join("curto.mkv"), b"x").unwrap();
        assert_eq!(do_arquivo(&pasta.join("v.mkv")).unwrap(), hash);
        assert!(do_arquivo(&pasta.join("curto.mkv")).is_err());
        // O mesmo, pelo servidor que o player lê.
        let rota = crate::stream::publicar(pasta.join("v.mkv"));
        let pela_rede = runtime().block_on(async {
            let porta = crate::stream::servir().await.unwrap();
            da_rede(&format!("http://127.0.0.1:{porta}{rota}")).await
        });
        assert_eq!(pela_rede.unwrap(), hash);
        fs::remove_dir_all(pasta).unwrap();
    }

    #[test]
    fn guarda_uma_copia_por_video() {
        let raiz = temporaria("guarda");
        let origem = raiz.join("a.srt");
        fs::write(&origem, "olá").unwrap();
        let uma = guardar_em(&raiz, &origem, "filme:1").unwrap();
        let outra = guardar_em(&raiz, &origem, "filme:2").unwrap();
        assert_ne!(uma, outra);
        fs::remove_file(&origem).unwrap();
        assert_eq!(fs::read_to_string(&uma).unwrap(), "olá");
        // A que já está guardada fica onde está.
        assert_eq!(guardar_em(&raiz, &uma, "filme:1").unwrap(), uma);
        fs::write(raiz.join("b.idx"), "i").unwrap();
        fs::write(raiz.join("b.sub"), "s").unwrap();
        let idx = guardar_em(&raiz, &raiz.join("b.idx"), "filme:1").unwrap();
        assert!(idx.with_extension("sub").is_file());
        assert!(guardar_em(&raiz, &raiz.join("nao.srt"), "x").is_err());
        fs::remove_dir_all(raiz).unwrap();
    }
}
