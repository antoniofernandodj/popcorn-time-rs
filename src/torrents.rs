//! O motor BitTorrent embutido (`librqbit`).
//!
//! A UI nunca espera a rede: `adicionar` põe a fonte em `pendentes` e devolve;
//! quando o motor resolve os metadados, ela passa a aparecer entre os torrents.

use std::collections::{BTreeMap, HashSet};
use std::net::Ipv6Addr;
use std::num::NonZeroU32;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, MutexGuard, OnceLock};
use std::time::Duration;

use librqbit::api::TorrentIdOrHash;
use librqbit::dht::DhtPersistenceConfig;
use librqbit::{
    AddTorrent, AddTorrentOptions, Api, ConnectionOptions, DhtSessionConfig,
    ListenerOptions, ManagedTorrent, Session, SessionOptions,
    SessionPersistenceConfig, TorrentStats, TorrentStatsState,
};
use serde_json::{Value, json};
use tokio::runtime::Runtime;
use tokio::task::AbortHandle;

use crate::biblioteca::{eh_video, tamanho_legivel};
use crate::pastas::{Pastas, pastas};

const ESPERA_DOS_METADADOS: Duration = Duration::from_secs(120);

struct Pendente {
    fonte: String,
    erro: Option<String>,
    tarefa: Option<AbortHandle>,
}

/// O que vale na abertura do motor. Zero e vazio são "o padrão".
#[derive(Default)]
pub struct Opcoes {
    pub porta: u16,
    /// `host:porta` de um proxy SOCKS5.
    pub proxy: String,
    /// Conexões por torrent.
    pub peers: usize,
}

#[derive(Default)]
struct Motor {
    iniciado: bool,
    sessao: Option<(Arc<Session>, u16)>,
    erro: Option<String>,
    pendentes: BTreeMap<u64, Pendente>,
    /// Fonte → id do torrent que ela virou, das que não dizem o hash (um
    /// `.torrent`, uma URL).
    resolvidos: BTreeMap<String, String>,
    proximo: u64,
    /// Quantos torrents baixam ao mesmo tempo; zero é sem limite.
    ativos: usize,
    /// Os que nós pausamos por falta de vaga. Um pausado pelo usuário não
    /// entra.
    fila: HashSet<String>,
}

static MOTOR: Mutex<Option<Motor>> = Mutex::new(None);

fn com_motor<R>(f: impl FnOnce(&mut Motor) -> R) -> R {
    let mut guarda: MutexGuard<Option<Motor>> =
        MOTOR.lock().unwrap_or_else(|e| e.into_inner());
    f(guarda.get_or_insert_default())
}

pub fn runtime() -> &'static Runtime {
    static RT: OnceLock<Runtime> = OnceLock::new();
    RT.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .thread_name("torrents")
            .enable_all()
            .build()
            .expect("runtime do motor torrent")
    })
}

/// Sobe o motor uma vez por execução; retoma os torrents da sessão anterior.
pub fn iniciar(downloads: PathBuf, opcoes: Opcoes) -> Result<String, String> {
    let Pastas { dados, cache, .. } = pastas();
    let _ = std::fs::create_dir_all(dados);
    crate::downloads::restaurar(dados.join("downloads.json"));
    let dht = cache.join("dht.json");
    #[cfg(target_os = "android")]
    crate::fundo::vigiar();
    iniciar_em(downloads, dados.join("sessao"), dht, opcoes)
}

fn iniciar_em(
    downloads: PathBuf,
    estado: PathBuf,
    dht: PathBuf,
    opcoes: Opcoes,
) -> Result<String, String> {
    if com_motor(|m| std::mem::replace(&mut m.iniciado, true)) {
        return Ok("motor já iniciado".into());
    }
    runtime().spawn(async move {
        let resultado = abrir_sessao(downloads, estado, dht, opcoes).await;
        com_motor(|m| match resultado {
            Ok(s) => m.sessao = Some(s),
            Err(e) => {
                // Permite tentar de novo, por exemplo com outra pasta.
                m.iniciado = false;
                m.erro = Some(format!("motor torrent: {e:#}"));
            }
        });
    });
    Ok("motor iniciando".into())
}

async fn abrir_sessao(
    downloads: PathBuf,
    estado: PathBuf,
    dht: PathBuf,
    pedido: Opcoes,
) -> anyhow::Result<(Arc<Session>, u16)> {
    std::fs::create_dir_all(&downloads)?;
    let opcoes = SessionOptions {
        peer_limit: (pedido.peers > 0).then_some(pedido.peers),
        listen: (pedido.porta > 0).then(|| ListenerOptions {
            listen_addr: (Ipv6Addr::UNSPECIFIED, pedido.porta).into(),
            ..Default::default()
        }),
        connect: url_do_socks(&pedido.proxy).map(|url| ConnectionOptions {
            proxy_url: Some(url),
            ..Default::default()
        }),
        // Sem o caminho, o librqbit procura o `HOME`, que falta no Android, e
        // a sessão inteira não abre.
        dht: Some(DhtSessionConfig {
            persistence: Some(DhtPersistenceConfig {
                config_filename: Some(dht),
                ..Default::default()
            }),
            ..Default::default()
        }),
        fastresume: true,
        persistence: Some(SessionPersistenceConfig::Json {
            folder: Some(estado),
        }),
        ..Default::default()
    };
    let sessao = Session::new_with_opts(downloads, opcoes).await?;
    let porta = crate::stream::servir().await?;
    Ok((sessao, porta))
}

fn url_do_socks(proxy: &str) -> Option<String> {
    let proxy = proxy.trim();
    match proxy {
        "" => None,
        p if p.contains("://") => Some(p.to_string()),
        p => Some(format!("socks5://{p}")),
    }
}

/// Bytes por segundo; zero é sem limite. Vale na hora.
pub fn limitar(
    baixar: u32,
    enviar: u32,
    ativos: usize,
) -> Result<String, String> {
    com_motor(|m| m.ativos = ativos);
    let (sessao, _) = sessao()?;
    sessao.ratelimits.set_download_bps(NonZeroU32::new(baixar));
    sessao.ratelimits.set_upload_bps(NonZeroU32::new(enviar));
    Ok("limites aplicados".into())
}

/// Pausa o que excede o limite de ativos e retoma da fila quando abre vaga.
/// `torrents` vem do mais novo para o mais antigo: quem espera é o novo.
fn administrar_fila(sessao: &Arc<Session>, torrents: &[Arc<ManagedTorrent>]) {
    let id = |t: &Arc<ManagedTorrent>| t.info_hash().as_string();
    let baixando: Vec<_> = torrents
        .iter()
        .filter(|t| !t.is_paused() && !t.stats().finished)
        .collect();
    let (pausar, retomar) = com_motor(|m| {
        let limite = if m.ativos == 0 { usize::MAX } else { m.ativos };
        m.fila
            .retain(|f| torrents.iter().any(|t| id(t) == *f && t.is_paused()));
        let excedente = baixando.len().saturating_sub(limite);
        let pausar: Vec<Arc<ManagedTorrent>> = baixando
            .iter()
            .take(excedente)
            .map(|t| Arc::clone(t))
            .collect();
        let vagas = limite.saturating_sub(baixando.len());
        let retomar: Vec<Arc<ManagedTorrent>> = torrents
            .iter()
            .rev()
            .filter(|t| m.fila.contains(&id(t)))
            .take(vagas)
            .cloned()
            .collect();
        for t in &retomar {
            m.fila.remove(&id(t));
        }
        (pausar, retomar)
    });
    if pausar.is_empty() && retomar.is_empty() {
        return;
    }
    let sessao = sessao.clone();
    runtime().spawn(async move {
        for t in pausar {
            // Só entra na fila depois de pausar: `retain` tira os não pausados.
            if sessao.pause(&t).await.is_ok() {
                com_motor(|m| m.fila.insert(t.info_hash().as_string()));
            }
        }
        for t in retomar {
            let _ = sessao.unpause(&t).await;
        }
    });
}

fn sessao() -> Result<(Arc<Session>, u16), String> {
    com_motor(|m| match (&m.sessao, &m.erro) {
        (Some(s), _) => Ok(s.clone()),
        (None, Some(e)) => Err(e.clone()),
        (None, None) => Err("o motor torrent ainda está iniciando".into()),
    })
}

pub fn adicionar(fonte: &str) -> Result<String, String> {
    let fonte = validar(fonte)?;
    let (sessao, _) = sessao()?;
    let id = com_motor(|m| {
        if m.pendentes
            .values()
            .any(|p| p.fonte == fonte && p.erro.is_none())
        {
            return None;
        }
        // Uma tentativa nova toma o lugar da que falhou.
        m.pendentes.retain(|_, p| p.fonte != fonte);
        m.proximo += 1;
        let nova = Pendente {
            fonte: fonte.clone(),
            erro: None,
            tarefa: None,
        };
        m.pendentes.insert(m.proximo, nova);
        Some(m.proximo)
    });
    let Some(id) = id else {
        return Ok("os metadados já estão sendo buscados".into());
    };

    let tarefa = runtime().spawn(async move {
        let resultado = tokio::time::timeout(
            ESPERA_DOS_METADADOS,
            resolver(&sessao, &fonte),
        )
        .await;
        let erro = match resultado {
            Ok(Ok(torrent)) => {
                com_motor(|m| m.resolvidos.insert(fonte, torrent));
                None
            }
            Ok(Err(e)) => Some(format!("{e:#}")),
            Err(_) => {
                Some("nenhum peer respondeu com os metadados".to_string())
            }
        };
        com_motor(|m| match erro {
            None => {
                m.pendentes.remove(&id);
            }
            Some(e) => {
                if let Some(p) = m.pendentes.get_mut(&id) {
                    p.erro = Some(e);
                }
            }
        });
    });
    com_motor(|m| {
        if let Some(p) = m.pendentes.get_mut(&id) {
            p.tarefa = Some(tarefa.abort_handle());
        }
    });
    Ok("buscando os metadados do torrent".into())
}

/// Põe a fonte na sessão e devolve o id do torrent.
async fn resolver(
    sessao: &Arc<Session>,
    fonte: &str,
) -> anyhow::Result<String> {
    let entrada = if fonte.starts_with("magnet:") || fonte.starts_with("http") {
        AddTorrent::from_url(fonte)
    } else {
        AddTorrent::from_bytes(tokio::fs::read(fonte).await?)
    };
    let opcoes = AddTorrentOptions {
        // Exigido para retomar: o motor confere o hash do que já está no disco.
        overwrite: true,
        ..Default::default()
    };
    let torrent = sessao
        .add_torrent(entrada, Some(opcoes))
        .await?
        .into_handle()
        .ok_or_else(|| anyhow::anyhow!("o motor não ficou com o torrent"))?;
    Ok(torrent.info_hash().as_string())
}

/// O hash que um magnet traz em hexadecimal, que é o id do torrent.
fn hash_do_magnet(fonte: &str) -> Option<String> {
    let (_, consulta) = fonte.strip_prefix("magnet:")?.split_once('?')?;
    consulta
        .split('&')
        .filter_map(|p| p.strip_prefix("xt=urn:btih:"))
        .find(|h| h.len() == 40 && h.bytes().all(|b| b.is_ascii_hexdigit()))
        .map(str::to_ascii_lowercase)
}

/// Em que pé está uma fonte que já foi pedida, para quem espera por ela para
/// tocar. JSON: `{ state, id, error, videos }`, com `state` em `ausente`,
/// `buscando`, `verificando`, `pronto` ou `erro`.
pub fn situacao(fonte: &str) -> String {
    let fonte = fonte.trim();
    let id = hash_do_magnet(fonte)
        .or_else(|| com_motor(|m| m.resolvidos.get(fonte).cloned()));
    if let Some(t) = id.as_deref().and_then(achar) {
        let s = t.stats();
        let estado = match s.state {
            TorrentStatsState::Error => "erro",
            TorrentStatsState::Initializing { .. } => "verificando",
            _ => "pronto",
        };
        return json!({
            "state": estado,
            "id": id,
            "error": s.error.clone().unwrap_or_default(),
            "videos": videos(&t, &s),
        })
        .to_string();
    }
    let pendente = com_motor(|m| {
        let achado = m.pendentes.values().find(|p| p.fonte == fonte);
        achado.map(|p| p.erro.clone())
    });
    let (estado, erro) = match pendente {
        Some(None) => ("buscando", String::new()),
        Some(Some(e)) => ("erro", e),
        None => ("ausente", String::new()),
    };
    json!({ "state": estado, "id": "", "error": erro, "videos": [] })
        .to_string()
}

fn validar(fonte: &str) -> Result<String, String> {
    let fonte = fonte.trim();
    if fonte.is_empty() {
        return Err(
            "cole um magnet, uma URL ou o caminho de um .torrent".into()
        );
    }
    let remoto = ["magnet:?", "http://", "https://"]
        .iter()
        .any(|p| fonte.starts_with(p));
    if remoto {
        return Ok(fonte.to_string());
    }
    let caminho = crate::pastas::expandir(fonte);
    if caminho.extension().is_some_and(|e| e == "torrent") && caminho.is_file()
    {
        return Ok(caminho.to_string_lossy().into_owned());
    }
    Err("a fonte precisa ser um magnet, uma URL \
         ou um arquivo .torrent que exista"
        .into())
}

pub fn achar(id: &str) -> Option<Arc<ManagedTorrent>> {
    let (sessao, _) = sessao().ok()?;
    sessao.with_torrents(|todos| {
        todos
            .map(|(_, t)| t)
            .find(|t| t.info_hash().as_string() == id)
            .cloned()
    })
}

/// Os arquivos que um torrent ainda está baixando. O motor já os cria com o
/// nome final, e sem isto a biblioteca os listaria como prontos.
pub fn incompletos() -> Vec<PathBuf> {
    let Ok((sessao, _)) = sessao() else {
        return Vec::new();
    };
    let todos: Vec<_> =
        sessao.with_torrents(|t| t.map(|(_, t)| t.clone()).collect());
    let mut saida = Vec::new();
    for t in todos {
        let feito = t.stats().file_progress;
        let _ = t.with_metadata(|m| {
            for (i, f) in m.file_infos.iter().enumerate() {
                if feito.get(i).copied().unwrap_or(0) < f.len {
                    saida.push(t.output_folder().join(&f.relative_filename));
                }
            }
        });
    }
    saida
}

/// JSON: `{ ready, error, down, up, items }`; `down` e `up` são os bytes desta
/// execução.
pub fn listar() -> String {
    let (sessao, erro, pendentes) = com_motor(|m| {
        let pendentes: Vec<Value> =
            m.pendentes.iter().rev().map(descrever_pendente).collect();
        (m.sessao.clone(), m.erro.clone(), pendentes)
    });
    let mut itens = crate::downloads::listar();
    itens.extend(pendentes);
    let (mut baixado, mut enviado) = (0, 0);
    if let Some((s, _)) = &sessao {
        let total = s.stats_snapshot().counters;
        (baixado, enviado) = (total.fetched_bytes, total.uploaded_bytes);
        let todos: Vec<_> =
            s.with_torrents(|t| t.map(|(id, t)| (id, t.clone())).collect());
        let mut todos: Vec<_> = todos;
        todos.sort_by_key(|(id, _)| std::cmp::Reverse(*id));
        let todos: Vec<_> = todos.into_iter().map(|(_, t)| t).collect();
        administrar_fila(s, &todos);
        let fila = com_motor(|m| m.fila.clone());
        itens.extend(todos.iter().map(|t| descrever(t, &fila)));
    }
    json!({
        "ready": sessao.is_some(), "error": erro.unwrap_or_default(),
        "down": baixado, "up": enviado, "items": itens,
    })
    .to_string()
}

fn descrever_pendente((id, p): (&u64, &Pendente)) -> Value {
    json!({
        "id": format!("pendente-{id}"),
        "name": nome_da_fonte(&p.fonte),
        "pending": true,
        "state": if p.erro.is_some() { "erro" } else { "buscando metadados" },
        "error": p.erro.as_deref().unwrap_or(""),
        "progress": 0,
        "paused": false,
        "finished": false, "path": "", "detail": "", "videos": [],
    })
}

/// O `dn` do magnet ou o fim do caminho: o que dá para mostrar antes dos
/// metadados.
fn nome_da_fonte(fonte: &str) -> String {
    let dn = fonte
        .split_once('?')
        .filter(|_| fonte.starts_with("magnet:"))
        .and_then(|(_, q)| q.split('&').find_map(|p| p.strip_prefix("dn=")));
    let bruto = dn.unwrap_or_else(|| {
        if fonte.starts_with("magnet:") {
            "magnet"
        } else {
            fonte.rsplit(['/', '\\']).next().unwrap_or(fonte)
        }
    });
    urlencoding::decode(&bruto.replace('+', " "))
        .map(|s| s.into_owned())
        .unwrap_or_else(|_| bruto.to_string())
}

pub fn porcento(feito: u64, total: u64) -> f64 {
    if total == 0 {
        return 0.0;
    }
    // Para baixo: 100 só quando acabou mesmo.
    (feito as f64 / total as f64 * 1000.0).floor() / 10.0
}

/// Os vídeos escolhidos de um torrent; vazio enquanto não há metadados.
fn videos(t: &Arc<ManagedTorrent>, s: &TorrentStats) -> Vec<Value> {
    let escolhidos = t.only_files();
    t.with_metadata(|m| {
        m.file_infos
            .iter()
            .enumerate()
            .filter(|(i, f)| {
                eh_video(&f.relative_filename)
                    && escolhidos.as_ref().is_none_or(|e| e.contains(i))
            })
            .map(|(i, f)| {
                let feito = s.file_progress.get(i).copied().unwrap_or(0);
                let nome = f.relative_filename.to_string_lossy();
                json!({
                    "index": i,
                    "name": nome,
                    "size": tamanho_legivel(f.len),
                    "bytes": f.len,
                    "progress": porcento(feito, f.len),
                })
            })
            .collect()
    })
    .unwrap_or_default()
}

fn descrever(t: &Arc<ManagedTorrent>, fila: &HashSet<String>) -> Value {
    let s = t.stats();
    let pausado = t.is_paused();
    let estado = match s.state {
        TorrentStatsState::Error => "erro",
        TorrentStatsState::Initializing { .. } => "verificando arquivos",
        _ if s.finished && pausado => "concluído",
        _ if s.finished => "compartilhando",
        _ if pausado && fila.contains(&t.info_hash().as_string()) => "na fila",
        _ if pausado => "pausado",
        _ => "baixando",
    };
    let mut detalhe = format!(
        "{} de {}",
        tamanho_legivel(s.progress_bytes),
        tamanho_legivel(s.total_bytes)
    );
    if let Some(vivo) = &s.live {
        detalhe += &format!(
            "  •  ↓ {:.1} MB/s  •  ↑ {:.1} MB/s  •  {} peers",
            vivo.download_speed.mbps,
            vivo.upload_speed.mbps,
            vivo.snapshot.peer_stats.live
        );
        if let (false, Some(resta)) = (s.finished, &vivo.time_remaining) {
            detalhe += &format!("  •  faltam {resta}");
        }
    }

    let videos = videos(t, &s);
    json!({
        "id": t.info_hash().as_string(),
        "name": t.name().unwrap_or_else(|| "torrent".into()),
        "pending": false, "state": estado, "error": s.error.unwrap_or_default(),
        "progress": porcento(s.progress_bytes, s.total_bytes),
        "paused": pausado,
        "finished": s.finished, "path": "", "detail": detalhe, "videos": videos,
    })
}

pub fn pausar(id: &str) -> Result<String, String> {
    let (sessao, _) = sessao()?;
    let t = achar(id).ok_or("torrent não encontrado")?;
    com_motor(|m| m.fila.remove(id));
    runtime()
        .block_on(sessao.pause(&t))
        .map_err(|e| format!("não pausei: {e:#}"))?;
    Ok("torrent pausado".into())
}

pub fn retomar(id: &str) -> Result<String, String> {
    let (sessao, _) = sessao()?;
    let t = achar(id).ok_or("torrent não encontrado")?;
    runtime()
        .block_on(sessao.unpause(&t))
        .map_err(|e| format!("não retomei: {e:#}"))?;
    Ok("torrent retomado".into())
}

/// Para o torrent e o tira da sessão. `apagar` leva também os arquivos.
pub fn remover(id: &str, apagar: bool) -> Result<String, String> {
    if let Some(n) = id.strip_prefix("pendente-").and_then(|n| n.parse().ok()) {
        if let Some(tarefa) = com_motor(|m| m.pendentes.remove(&n))
            .and_then(|p: Pendente| p.tarefa)
        {
            tarefa.abort();
        }
        return Ok("entrada removida".into());
    }
    let (sessao, _) = sessao()?;
    let t = achar(id).ok_or("torrent não encontrado")?;
    runtime()
        .block_on(sessao.delete(TorrentIdOrHash::Id(t.id()), apagar))
        .map_err(|e| format!("não removi: {e:#}"))?;
    Ok("torrent removido".into())
}

/// A URL que o player abre. Retoma o torrent pausado: sem isso, o trecho que
/// falta nunca chegaria e o player ficaria esperando.
pub fn url_do_stream(id: &str, arquivo: usize) -> Result<String, String> {
    let (_, porta) = sessao()?;
    let t = achar(id).ok_or("torrent não encontrado")?;
    if t.is_paused() && !t.stats().finished {
        retomar(id)?;
    }
    Ok(format!("http://127.0.0.1:{porta}/stream/{id}/{arquivo}"))
}

/// Como vai um arquivo que está tocando. JSON: `{ state, down, up, peers, done,
/// size, progress, parts }`: `down` e `up` em MB/s, e `parts` são os trechos
/// que já estão no disco, `[[de, até], …]`, de 0 a 1.
pub fn andamento(id: &str, arquivo: usize) -> String {
    let Some(t) = achar(id) else {
        return json!({ "state": "ausente" }).to_string();
    };
    let s = t.stats();
    let feito = s.file_progress.get(arquivo).copied().unwrap_or(0);
    let total = t
        .with_metadata(|m| m.file_infos.get(arquivo).map(|f| f.len))
        .ok()
        .flatten()
        .unwrap_or(0);
    let (baixa, envia, peers) = s.live.as_ref().map_or((0.0, 0.0, 0), |v| {
        let peers = v.snapshot.peer_stats.live;
        (v.download_speed.mbps, v.upload_speed.mbps, peers)
    });
    let pronto = total > 0 && feito >= total;
    json!({
        "state": match s.state {
            TorrentStatsState::Error => "erro",
            _ if pronto => "pronto",
            _ if t.is_paused() => "pausado",
            _ => "baixando",
        },
        "down": baixa, "up": envia, "peers": peers,
        "done": tamanho_legivel(feito),
        "size": tamanho_legivel(total),
        "progress": porcento(feito, total),
        "parts": if pronto {
            vec![(0.0, 1.0)]
        } else {
            trechos(&t, arquivo).unwrap_or_default()
        },
    })
    .to_string()
}

fn trechos(t: &Arc<ManagedTorrent>, arquivo: usize) -> Option<Vec<(f64, f64)>> {
    let (sessao, _) = sessao().ok()?;
    let id = TorrentIdOrHash::Id(t.id());
    let (tem, _) = Api::new(sessao, None).api_dump_haves(id).ok()?;
    t.with_metadata(|m| {
        let f = m.file_infos.get(arquivo)?;
        let peca = u64::from(m.lengths().default_piece_length());
        let pecas = f
            .piece_range
            .clone()
            .map(|i| (u64::from(i) * peca, tem[i as usize]));
        Some(juntar(pecas, peca, f.offset_in_torrent, f.len))
    })
    .ok()
    .flatten()
}

/// As peças seguidas viram um trecho só, em frações do arquivo. `pecas` é onde
/// cada uma começa no torrent e se já veio; a primeira e a última podem ser
/// também de outro arquivo.
fn juntar(
    pecas: impl Iterator<Item = (u64, bool)>,
    peca: u64,
    inicio: u64,
    tamanho: u64,
) -> Vec<(f64, f64)> {
    /// Menos que isto não se vê na barra.
    const VAO: f64 = 0.002;
    let fracao = |byte: u64| {
        let dentro = byte.saturating_sub(inicio).min(tamanho);
        dentro as f64 / tamanho.max(1) as f64
    };
    let mut saida: Vec<(f64, f64)> = Vec::new();
    for (de, _) in pecas.filter(|(_, tem)| *tem) {
        let (de, ate) = (fracao(de), fracao(de + peca));
        match saida.last_mut().filter(|u| de - u.1 < VAO) {
            Some(ultimo) => ultimo.1 = ate,
            None => saida.push((de, ate)),
        }
    }
    saida
}

/// A URL de um vídeo que já está no disco. Ver `stream::publicar`.
#[cfg(target_os = "android")]
pub fn url_do_arquivo(caminho: PathBuf) -> Result<String, String> {
    let (_, porta) = sessao()?;
    let rota = crate::stream::publicar(caminho);
    Ok(format!("http://127.0.0.1:{porta}{rota}"))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{Read, Write};
    use std::time::Instant;

    fn esperar(limite: u64, mut pronto: impl FnMut(&Value) -> bool) -> Value {
        let inicio = Instant::now();
        loop {
            let mut v: Value = serde_json::from_str(&listar()).unwrap();
            // Os testes de `downloads` rodam em paralelo e usam a mesma lista.
            let itens = v["items"].as_array_mut().unwrap();
            itens.retain(|i| !i["id"].as_str().unwrap().starts_with("http-"));
            if pronto(&v) {
                return v;
            }
            assert!(
                inicio.elapsed().as_secs() < limite,
                "não ficou pronto: {v}"
            );
            std::thread::sleep(Duration::from_millis(100));
        }
    }

    fn da_fonte(fonte: &std::path::Path) -> Value {
        serde_json::from_str(&situacao(fonte.to_str().unwrap())).unwrap()
    }

    fn baixar(url: &str, faixa: &str) -> (String, Vec<u8>) {
        let resto = url.strip_prefix("http://").unwrap();
        let (host, caminho) = resto.split_once('/').unwrap();
        let mut c = std::net::TcpStream::connect(host).unwrap();
        c.set_read_timeout(Some(Duration::from_secs(60))).unwrap();
        write!(
            c,
            "GET /{caminho} HTTP/1.1\r\nHost: {host}\r\n\
             Range: {faixa}\r\nConnection: close\r\n\r\n"
        )
        .unwrap();
        let mut tudo = Vec::new();
        c.read_to_end(&mut tudo).unwrap();
        let corte = tudo.windows(4).position(|j| j == b"\r\n\r\n").unwrap();
        let cabeca = String::from_utf8_lossy(&tudo[..corte]).to_lowercase();
        (cabeca, tudo[corte + 4..].to_vec())
    }

    #[test]
    fn valida_e_nomeia_fontes() {
        assert!(validar(" ").is_err());
        assert!(validar("/etc/passwd").is_err());
        assert!(validar("/nao/existe.torrent").is_err());
        assert!(validar("magnet:?xt=urn:btih:abc").is_ok());
        assert_eq!(
            nome_da_fonte("magnet:?xt=urn:btih:a&dn=Meu+Filme%21"),
            "Meu Filme!"
        );
        assert_eq!(nome_da_fonte("magnet:?xt=urn:btih:a"), "magnet");
        assert_eq!(
            nome_da_fonte("https://x.org/a/b%20c.torrent"),
            "b c.torrent"
        );
    }

    #[test]
    fn proxy_vira_url_socks() {
        assert_eq!(url_do_socks(" "), None);
        assert_eq!(
            url_do_socks("127.0.0.1:9050").unwrap(),
            "socks5://127.0.0.1:9050"
        );
        assert_eq!(
            url_do_socks("socks5://a:b@h:1").unwrap(),
            "socks5://a:b@h:1"
        );
    }

    #[test]
    fn porcentagem_so_chega_a_100_no_fim() {
        assert_eq!(porcento(0, 0), 0.0);
        assert_eq!(porcento(9999, 10000), 99.9);
        assert_eq!(porcento(5, 5), 100.0);
    }

    #[test]
    fn pecas_viram_trechos() {
        // Peças de 100 bytes; o arquivo vai do byte 150 ao 1150.
        let pecas = |tem: &'static [u64]| {
            (1..12u64).map(move |i| (i * 100, tem.contains(&i)))
        };
        let juntos = |tem| juntar(pecas(tem), 100, 150, 1000);
        assert_eq!(juntos(&[]), []);
        assert_eq!(
            juntos(&[1, 2, 5, 11]),
            [(0.0, 0.15), (0.35, 0.45), (0.95, 1.0)]
        );
        assert_eq!(juntos(&[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]), [(0.0, 1.0)]);
    }

    /// Sem rede: os arquivos já estão no disco, o motor confere os hashes e o
    /// stream tem de devolver exatamente os bytes pedidos. O motor é um por
    /// processo, por isso o ciclo de vida inteiro está num teste só.
    #[test]
    fn ciclo_de_vida_e_stream() {
        let raiz = std::env::temp_dir()
            .join(format!("ptrs-tor-{}", std::process::id()));
        let filmes = raiz.join("downloads/colecao");
        std::fs::create_dir_all(&filmes).unwrap();
        let bytes: Vec<u8> =
            (0..700_000u32).map(|i| (i * 7 % 251) as u8).collect();
        std::fs::write(filmes.join("filme (1).mp4"), &bytes).unwrap();
        std::fs::write(filmes.join("extra.mkv"), &bytes[..1000]).unwrap();

        let criado = runtime()
            .block_on(async {
                let spawner = librqbit::spawn_utils::BlockingSpawner::new(1);
                librqbit::create_torrent(&filmes, Default::default(), &spawner)
                    .await
            })
            .unwrap();
        let arquivo = raiz.join("colecao.torrent");
        std::fs::write(&arquivo, criado.as_bytes().unwrap()).unwrap();

        iniciar_em(
            raiz.join("downloads"),
            raiz.join("sessao"),
            raiz.join("dht.json"),
            Opcoes::default(),
        )
        .unwrap();
        esperar(30, |v| v["ready"] == true);

        // Um .torrent corrompido vira uma entrada com erro, removível.
        let ruim = raiz.join("ruim.torrent");
        std::fs::write(&ruim, "lixo").unwrap();
        adicionar(ruim.to_str().unwrap()).unwrap();
        let v = esperar(10, |v| v["items"][0]["state"] == "erro");
        assert_eq!(da_fonte(&ruim)["state"], "erro");
        // Pedir de novo não deixa duas entradas da mesma fonte.
        adicionar(ruim.to_str().unwrap()).unwrap();
        let v2 = esperar(10, |v| v["items"][0]["state"] == "erro");
        assert_eq!(v2["items"].as_array().unwrap().len(), 1);
        assert_ne!(v2["items"][0]["id"], v["items"][0]["id"]);
        let v = v2;
        remover(v["items"][0]["id"].as_str().unwrap(), false).unwrap();
        assert_eq!(esperar(1, |_| true)["items"], json!([]));

        assert_eq!(da_fonte(&arquivo)["state"], "ausente");
        adicionar(arquivo.to_str().unwrap()).unwrap();
        let v = esperar(30, |v| v["items"][0]["finished"] == true);
        let item = &v["items"][0];
        assert_eq!(item["progress"], 100.0);
        let videos = item["videos"].as_array().unwrap();
        assert_eq!(videos.len(), 2, "{item}");
        let filme = videos
            .iter()
            .find(|v| v["name"] == "filme (1).mp4")
            .unwrap();

        let id = item["id"].as_str().unwrap();
        // Pelo arquivo e pelo magnet dele, em maiúsculas: é o mesmo torrent.
        let magnet = format!("magnet:?dn=x&xt=urn:btih:{}", id.to_uppercase());
        for s in [da_fonte(&arquivo), da_fonte(magnet.as_ref())] {
            assert_eq!(
                (&s["state"], &s["id"]),
                (&json!("pronto"), &item["id"])
            );
            assert_eq!(s["videos"].as_array().unwrap().len(), 2);
        }
        assert_eq!(filme["bytes"], 700_000);
        let indice = filme["index"].as_u64().unwrap() as usize;
        let url = url_do_stream(id, indice).unwrap();
        let (cabeca, corpo) = baixar(&url, "bytes=300000-399999");
        assert!(cabeca.starts_with("http/1.1 206"), "{cabeca}");
        assert!(cabeca.contains("content-range: bytes 300000-399999/700000"));
        assert!(corpo == bytes[300_000..400_000]);
        assert!(baixar(&url, "bytes=700000-").0.starts_with("http/1.1 416"));

        pausar(id).unwrap();
        esperar(5, |v| v["items"][0]["paused"] == true);
        retomar(id).unwrap();
        esperar(10, |v| v["items"][0]["paused"] == false);

        remover(id, false).unwrap();
        assert_eq!(esperar(1, |_| true)["items"], json!([]));
        assert!(
            filmes.join("filme (1).mp4").exists(),
            "remover preserva os arquivos"
        );
        assert!(url_do_stream(id, indice).is_err());
        std::fs::remove_dir_all(&raiz).unwrap();
    }

    /// Com rede: `PTRS_FONTE=… cargo test -- --ignored pela_rede --nocapture`.
    #[test]
    #[ignore = "usa a rede"]
    fn stream_pela_rede() {
        let fonte = std::env::var("PTRS_FONTE").expect("PTRS_FONTE");
        let raiz = std::env::temp_dir()
            .join(format!("ptrs-rede-{}", std::process::id()));
        iniciar_em(
            raiz.join("downloads"),
            raiz.join("sessao"),
            raiz.join("dht.json"),
            Opcoes::default(),
        )
        .unwrap();
        esperar(30, |v| v["ready"] == true);
        adicionar(&fonte).unwrap();
        let v = esperar(45, |v| {
            !v["items"][0]["videos"].as_array().unwrap().is_empty()
        });
        println!("{v}");
        let item = &v["items"][0];
        let indice = item["videos"][0]["index"].as_u64().unwrap() as usize;
        let id = item["id"].as_str().unwrap();
        esperar(20, |v| v["items"][0]["state"] == "baixando");
        let inicio = Instant::now();
        let url = url_do_stream(id, indice).unwrap();
        let (cabeca, corpo) = baixar(&url, "bytes=0-1048575");
        println!(
            "{cabeca}\n{} bytes em {:?}\n{}",
            corpo.len(),
            inicio.elapsed(),
            listar()
        );
        remover(id, true).unwrap();
        std::fs::remove_dir_all(&raiz).unwrap();
        assert_eq!(corpo.len(), 1_048_576);
    }
}
