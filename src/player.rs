//! O que está tocando: um por vez, dentro do app ou num player externo.
//!
//! Quem usa isto (a tela, o histórico, o controle remoto) não sabe qual dos
//! dois é. De dentro, a tela é que abre o vídeo (`views/player.gv`), pelo nome
//! da sessão, e o estado vem do `glacier_ui::video`. De fora, a posição é lida
//! pelo stdout:
//!
//! - VLC (o padrão): a interface `oldrc` recebe `get_time` e `get_length` pelo
//!   stdin. Não abre porta, e o VLC fecha junto com o app.
//! - mpv: um script dele imprime `@pos <segundos> <duração>`.

use std::io::{BufRead, BufReader, Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::Duration;

use glacier_ui::video;

pub use crate::midia::Pedido;
use crate::midia::validar;

/// O `command` do player de dentro do app.
const DENTRO: &str = "dentro";

const SCRIPT_DO_MPV: &str = r#"
local function avisar()
    local pos = mp.get_property_number("time-pos")
    local dur = mp.get_property_number("duration")
    if pos and dur then
        io.stdout:write(string.format("@pos %.1f %.1f\n", pos, dur))
        io.stdout:flush()
    end
end
mp.add_periodic_timer(1, avisar)
mp.register_event("seek", avisar)
mp.add_hook("on_unload", 50, avisar)
"#;

#[derive(Clone, Copy, PartialEq, Debug)]
enum Tipo {
    Vlc,
    Mpv,
}

/// Pelo nome do executável: `/usr/bin/vlc`, `cvlc` e `org.videolan.VLC` são
/// VLC.
fn tipo(programa: &str) -> Tipo {
    let nome = Path::new(programa).file_name().unwrap_or_default();
    if nome.to_string_lossy().to_lowercase().contains("vlc") {
        Tipo::Vlc
    } else {
        Tipo::Mpv
    }
}

type Entrada = Arc<Mutex<ChildStdin>>;

#[derive(Default)]
struct Sessao {
    /// Cresce a cada `tocar`: a thread de um mpv antigo não mexe no estado do
    /// novo.
    numero: u64,
    processo: Option<Arc<Mutex<Child>>>,
    /// O nome do `videoplayer`, enquanto o que toca é o de dentro. É um por
    /// sessão: o estado do vídeo anterior não se confunde com o do novo.
    dentro: Option<String>,
    volume: f64,
    chave: String,
    titulo: String,
    posicao: f64,
    duracao: f64,
    pausado: bool,
    /// Só o VLC aceita comandos; no mpv é `None`.
    entrada: Option<Entrada>,
    erro: Option<String>,
}

impl Sessao {
    fn ativa(&self) -> bool {
        self.processo.is_some() || self.dentro.is_some()
    }

    /// Traz o estado do vídeo de dentro. No fim dele, a sessão acaba.
    fn atualizar(&mut self) {
        let Some(e) = self.dentro.as_deref().and_then(video::retrato) else {
            return;
        };
        let numero = |campo: &str| e.estado[campo].as_f64().unwrap_or(0.0);
        // Antes de abrir, tudo é zero, e apagaria o ponto de onde retomar.
        if numero("duration") > 0.0 {
            self.posicao = numero("position");
            self.duracao = numero("duration");
            self.volume = numero("volume");
        }
        let status = e.estado["status"].as_str().unwrap_or_default();
        self.pausado = status == "paused";
        if status == "ended" {
            self.dentro = None;
        }
    }
}

static SESSAO: Mutex<Option<Sessao>> = Mutex::new(None);

fn sessao() -> MutexGuard<'static, Option<Sessao>> {
    SESSAO.lock().unwrap_or_else(|e| e.into_inner())
}

pub fn tocar(pedido: Pedido) -> Result<String, String> {
    let fonte = validar(&pedido.fonte)?;
    if pedido.programa == DENTRO {
        return tocar_dentro(pedido, fonte);
    }
    let programa = match pedido.programa.trim() {
        "" => "vlc",
        outro => outro,
    };
    let tipo = tipo(programa);
    let legenda = pedido.legenda.as_deref().map(validar).transpose()?;

    let mut comando = Command::new(programa);
    match tipo {
        Tipo::Vlc => comando.args(opcoes_do_vlc(&pedido, legenda.as_deref())),
        Tipo::Mpv => comando
            .arg(format!("--script={}", gravar_script()?.display()))
            .args(opcoes_do_mpv(&pedido, legenda.as_deref())),
    };
    // Depois do `--` nada é lido como opção, nem um arquivo chamado `--x`.
    comando.arg("--").arg(&fonte);
    comando
        .stdin(match tipo {
            Tipo::Vlc => Stdio::piped(),
            Tipo::Mpv => Stdio::null(),
        })
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());

    let mut filho = comando.spawn().map_err(|e| match e.kind() {
        std::io::ErrorKind::NotFound => {
            format!(
                "{programa} não encontrado; \
                 instale-o ou troque o player em Ajustes"
            )
        }
        _ => format!("não iniciei {programa}: {e}"),
    })?;
    let entrada = filho.stdin.take().map(|e| Arc::new(Mutex::new(e)));
    if let Some(entrada) = entrada.clone() {
        std::thread::spawn(move || perguntar_posicao(&entrada));
    }
    let saida = filho.stdout.take();
    let erros = filho.stderr.take();
    let processo = Arc::new(Mutex::new(filho));

    let numero = {
        let mut s = sessao();
        let numero = s.as_ref().map_or(1, |a| a.numero + 1);
        if let Some(anterior) = s.as_ref().and_then(|a| a.processo.clone()) {
            encerrar(&anterior);
        }
        *s = Some(Sessao {
            numero,
            processo: Some(processo.clone()),
            chave: pedido.chave,
            titulo: pedido.titulo,
            posicao: pedido.inicio,
            entrada,
            ..Default::default()
        });
        numero
    };

    std::thread::spawn(move || {
        // O stderr é drenado em paralelo: um pipe cheio pararia o mpv.
        let erros = std::thread::spawn(move || {
            let mut texto = String::new();
            if let Some(mut e) = erros {
                let _ = e.read_to_string(&mut texto);
            }
            texto
        });
        let mut leitor = Leitor::default();
        let mut ultima_do_stdout = String::new();
        let mut tocou = false;
        for linha in saida
            .into_iter()
            .flat_map(|s| BufReader::new(s).lines())
            .map_while(Result::ok)
        {
            let lida = match tipo {
                Tipo::Vlc => leitor.ler(&linha),
                Tipo::Mpv => ler_posicao(&linha),
            };
            if let Some((posicao, duracao)) = lida {
                tocou = true;
                se_atual(numero, |s| {
                    (s.posicao, s.duracao) = (posicao, duracao)
                });
            } else if let Some(pausado) = ler_pausa(&linha) {
                se_atual(numero, |s| s.pausado = pausado);
            } else if !linha.trim().is_empty() {
                ultima_do_stdout = linha;
            }
        }
        let erros = erros.join().unwrap_or_default();
        let fim = processo.lock().unwrap_or_else(|e| e.into_inner()).wait();
        se_atual(numero, |s| {
            s.processo = None;
            s.entrada = None;
            // Sinal (fechado por nós) não tem código e não é erro.
            let Some(codigo) = fim.ok().and_then(|f| f.code()) else {
                return;
            };
            let detalhe = match tipo {
                // O VLC sai com 0 mesmo quando não abriu nada.
                Tipo::Vlc if !tocou => erro_do_vlc(&erros),
                Tipo::Mpv if codigo != 0 => Some(
                    erros
                        .lines()
                        .rfind(|l| !l.trim().is_empty())
                        .unwrap_or(&ultima_do_stdout),
                ),
                _ => None,
            };
            s.erro =
                detalhe.map(|d| format!("o player não abriu a mídia. {d}"));
        });
    });
    Ok("abrindo no player".into())
}

/// Só abre a sessão: devolve o endereço, e a tela o põe no `videoplayer`.
fn tocar_dentro(pedido: Pedido, fonte: String) -> Result<String, String> {
    video::available()?;
    let mut s = sessao();
    let numero = s.as_ref().map_or(1, |a| a.numero + 1);
    if let Some(anterior) = s.as_ref().and_then(|a| a.processo.clone()) {
        encerrar(&anterior);
    }
    *s = Some(Sessao {
        numero,
        dentro: Some(format!("filme-{numero}")),
        chave: pedido.chave,
        titulo: pedido.titulo,
        posicao: pedido.inicio,
        ..Default::default()
    });
    Ok(fonte)
}

/// O de dentro para quando a tela dele sai, e ela sai quando vê a sessão
/// inativa.
pub fn parar() {
    let processo = sessao().as_mut().and_then(|s| {
        s.atualizar();
        s.dentro = None;
        s.processo.clone()
    });
    if let Some(p) = processo {
        encerrar(&p);
    }
}

fn de_dentro() -> Option<String> {
    sessao().as_ref().and_then(|s| s.dentro.clone())
}

fn comandar(comando: &str) -> Result<String, String> {
    let (ativo, entrada) = sessao()
        .as_ref()
        .map_or((false, None), |s| (s.processo.is_some(), s.entrada.clone()));
    if !ativo {
        return Err("nada está tocando".into());
    }
    let entrada = entrada.ok_or("só o VLC aceita comandos do app")?;
    let mut vlc = entrada.lock().unwrap_or_else(|e| e.into_inner());
    writeln!(vlc, "{comando}")
        .and_then(|_| vlc.flush())
        .map_err(|e| format!("o player não respondeu: {e}"))?;
    Ok(String::new())
}

pub fn alternar_pausa() -> Result<String, String> {
    if let Some(nome) = de_dentro() {
        video::toggle(&nome);
        return Ok(String::new());
    }
    comandar("pause")
}

/// Avança `segundos`; negativo volta.
pub fn avancar(segundos: f64) -> Result<String, String> {
    if let Some(nome) = de_dentro() {
        video::skip(&nome, segundos);
        return Ok(String::new());
    }
    let (posicao, duracao) = sessao()
        .as_ref()
        .map_or((0.0, 0.0), |s| (s.posicao, s.duracao));
    let alvo = (posicao + segundos).clamp(0.0, duracao.max(0.0));
    comandar(&format!("seek {}", alvo as u64))
}

/// `0` a `100`; no VLC, 256 é 100%.
pub fn volume(porcento: f64) -> Result<String, String> {
    if let Some(nome) = de_dentro() {
        video::set_volume(&nome, porcento.clamp(0.0, 100.0) / 100.0);
        return Ok(String::new());
    }
    comandar(&format!(
        "volume {}",
        (porcento.clamp(0.0, 100.0) * 2.56) as u32
    ))
}

/// JSON: `{ active, paused, key, title, position, duration, error }`, e o nome
/// do vídeo (`video`) e o `volume` quando é o de dentro.
pub fn status() -> String {
    let mut s = sessao();
    if let Some(s) = s.as_mut() {
        s.atualizar();
    }
    let vazia = Sessao::default();
    let s = s.as_ref().unwrap_or(&vazia);
    serde_json::json!({
        "active": s.ativa(),
        "paused": s.pausado,
        "controls": s.entrada.is_some() || s.dentro.is_some(),
        "video": s.dentro.as_deref().unwrap_or(""),
        "volume": s.volume,
        "session": s.numero, "key": s.chave, "title": s.titulo,
        "position": s.posicao,
        "duration": s.duracao,
        "error": s.erro.as_deref().unwrap_or(""),
    })
    .to_string()
}

fn se_atual(numero: u64, f: impl FnOnce(&mut Sessao)) {
    if let Some(s) = sessao().as_mut().filter(|s| s.numero == numero) {
        f(s);
    }
}

fn encerrar(processo: &Mutex<Child>) {
    // A thread só trava o `Child` depois do EOF, quando ele já está saindo.
    if let Ok(mut filho) = processo.try_lock() {
        let _ = filho.kill();
    }
}

fn opcoes_do_vlc(pedido: &Pedido, legenda: Option<&str>) -> Vec<String> {
    let mut opcoes: Vec<String> = [
        "--extraintf=oldrc",
        "--rc-fake-tty",
        // Sem isto a mídia iria para um VLC já aberto, fora do nosso alcance.
        "--no-one-instance",
        "--play-and-exit",
        // A retomada é nossa; a do VLC perguntaria de novo.
        "--qt-continue=0",
    ]
    .map(String::from)
    .to_vec();
    if !pedido.titulo.is_empty() {
        opcoes.push(format!("--meta-title={}", pedido.titulo));
    }
    if pedido.inicio > 0.0 {
        opcoes.push(format!("--start-time={:.1}", pedido.inicio));
    }
    if let Some(legenda) = legenda {
        // O `--sub-file` do VLC não aceita URL.
        let opcao = if legenda.starts_with("http") {
            "input-slave"
        } else {
            "sub-file"
        };
        opcoes.push(format!("--{opcao}={legenda}"));
    }
    if let Some(n) = pedido.faixa_audio {
        opcoes.push(format!("--audio-track={n}"));
    }
    if let Some(n) = pedido.faixa_legenda {
        opcoes.push(format!("--sub-track={n}"));
    }
    if pedido.tela_cheia {
        opcoes.push("--fullscreen".into());
    }
    if pedido.passthrough {
        opcoes.push("--spdif".into());
    }
    opcoes
}

fn opcoes_do_mpv(pedido: &Pedido, legenda: Option<&str>) -> Vec<String> {
    let mut opcoes: Vec<String> = [
        "--force-window=yes",
        "--keep-open=no",
        // As fontes já são arquivos diretos; sem o yt-dlp no caminho.
        "--ytdl=no",
        "--input-terminal=no",
        "--msg-level=all=error",
    ]
    .map(String::from)
    .to_vec();
    if !pedido.titulo.is_empty() {
        opcoes.push(format!("--force-media-title={}", pedido.titulo));
    }
    if pedido.inicio > 0.0 {
        opcoes.push(format!("--start={:.1}", pedido.inicio));
    }
    if let Some(legenda) = legenda {
        opcoes.push(format!("--sub-file={legenda}"));
    }
    // O mpv conta as faixas a partir de 1.
    if let Some(n) = pedido.faixa_audio {
        opcoes.push(format!("--aid={}", n + 1));
    }
    if let Some(n) = pedido.faixa_legenda {
        opcoes.push(format!("--sid={}", n + 1));
    }
    if pedido.tela_cheia {
        opcoes.push("--fullscreen=yes".into());
    }
    if pedido.passthrough {
        opcoes.push("--audio-spdif=ac3,dts,eac3,truehd,dts-hd".into());
    }
    opcoes
}

/// Termina quando o VLC fecha e a escrita falha.
fn perguntar_posicao(entrada: &Entrada) {
    loop {
        {
            let mut vlc = entrada.lock().unwrap_or_else(|e| e.into_inner());
            let pedido = vlc.write_all(b"get_time\nget_length\n");
            if pedido.and_then(|_| vlc.flush()).is_err() {
                return;
            }
        }
        std::thread::sleep(Duration::from_secs(1));
    }
}

/// `status change: ( pause state: 3 )` ao pausar, `play state` ao voltar.
fn ler_pausa(linha: &str) -> Option<bool> {
    let mudanca = linha
        .trim_start_matches("> ")
        .strip_prefix("status change: ( ")?;
    if mudanca.starts_with("pause state") {
        Some(true)
    } else {
        mudanca.starts_with("play state: 3").then_some(false)
    }
}

/// O VLC responde um número por linha: a posição e, em seguida, a duração.
#[derive(Default)]
struct Leitor {
    posicao: Option<f64>,
}

impl Leitor {
    fn ler(&mut self, linha: &str) -> Option<(f64, f64)> {
        let numero: f64 = linha.trim_start_matches("> ").trim().parse().ok()?;
        let Some(posicao) = self.posicao.take() else {
            self.posicao = Some(numero);
            return None;
        };
        // Zeros: a mídia ainda está abrindo. Gravá-los apagaria a retomada.
        (posicao > 0.0 && numero > 0.0).then_some((posicao, numero))
    }
}

/// O primeiro erro é a causa; os seguintes são consequência. `None`: o usuário
/// fechou antes de começar. A linha é `[endereço] módulo tipo error: mensagem`.
fn erro_do_vlc(erros: &str) -> Option<&str> {
    erros
        .lines()
        .find_map(|l| l.split_once(" error: ").map(|(_, mensagem)| mensagem))
}

fn ler_posicao(linha: &str) -> Option<(f64, f64)> {
    let (posicao, duracao) = linha.strip_prefix("@pos ")?.split_once(' ')?;
    Some((posicao.parse().ok()?, duracao.trim().parse().ok()?))
}

fn gravar_script() -> Result<PathBuf, String> {
    let pasta = &crate::pastas::pastas().dados;
    let caminho = pasta.join("posicao.lua");
    std::fs::create_dir_all(pasta)
        .and_then(|_| std::fs::write(&caminho, SCRIPT_DO_MPV))
        .map_err(|e| format!("não gravei {}: {e}", caminho.display()))?;
    Ok(caminho)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// O endereço que não passa pelo `validar` não chega ao vídeo de dentro, e
    /// o que toca segue como estava.
    #[test]
    fn o_de_dentro_so_recebe_endereco_validado() {
        for fonte in ["file:///etc/passwd", "--input-ipc-server=/tmp/x", ""] {
            let pedido = Pedido {
                fonte: fonte.into(),
                programa: DENTRO.into(),
                ..Default::default()
            };
            assert!(tocar(pedido).is_err(), "{fonte}");
        }
        assert_eq!(de_dentro(), None);
    }

    #[test]
    fn le_a_posicao() {
        assert_eq!(ler_posicao("@pos 12.5 300.0"), Some((12.5, 300.0)));
        assert_eq!(ler_posicao("@pos nil 1"), None);
        assert_eq!(ler_posicao("AV: 00:01"), None);
    }

    #[test]
    fn reconhece_o_player() {
        assert_eq!(tipo("vlc"), Tipo::Vlc);
        assert_eq!(tipo("/snap/bin/org.videolan.VLC"), Tipo::Vlc);
        assert_eq!(tipo("/usr/bin/mpv"), Tipo::Mpv);
        assert_eq!(tipo("/opt/vlc/mpv"), Tipo::Mpv);
    }

    #[test]
    fn le_a_posicao_do_vlc() {
        let mut l = Leitor::default();
        let mut ler =
            |linhas: &[&str]| linhas.iter().filter_map(|x| l.ler(x)).last();
        assert_eq!(
            ler(&["Remote control interface initialized.", "0", "0"]),
            None
        );
        // Uma mudança de estado pode cair entre as duas respostas.
        let entre = ["20\r", "status change: ( play state: 3 )", "60\r"];
        assert_eq!(ler(&entre), Some((20.0, 60.0)));
        assert_eq!(ler(&["> 21", "60"]), Some((21.0, 60.0)));
    }

    #[test]
    fn le_a_pausa_do_vlc() {
        assert_eq!(
            ler_pausa("status change: ( pause state: 3 )\r"),
            Some(true)
        );
        assert_eq!(
            ler_pausa("status change: ( play state: 3 )\r"),
            Some(false)
        );
        assert_eq!(ler_pausa("status change: ( audio volume: 256 )"), None);
        assert!(comandar("pause").is_err());
    }

    #[test]
    fn faixas_e_tela_cheia() {
        let pedido = Pedido {
            tela_cheia: true,
            faixa_audio: Some(1),
            faixa_legenda: Some(0),
            ..Default::default()
        };
        let vlc = opcoes_do_vlc(&pedido, None);
        for opcao in ["--fullscreen", "--audio-track=1", "--sub-track=0"] {
            assert!(vlc.contains(&opcao.to_string()), "{opcao}");
        }
        let mpv = opcoes_do_mpv(&pedido, None);
        assert!(
            mpv.contains(&"--aid=2".into()) && mpv.contains(&"--sid=1".into())
        );
    }

    #[test]
    fn opcoes_do_vlc_por_tipo_de_legenda() {
        let pedido = Pedido {
            inicio: 17.94,
            ..Default::default()
        };
        let remota = opcoes_do_vlc(&pedido, Some("https://x.org/a.srt"));
        assert!(remota.contains(&"--input-slave=https://x.org/a.srt".into()));
        assert!(remota.contains(&"--start-time=17.9".into()));
        let local = opcoes_do_vlc(&pedido, Some("/a.srt"));
        assert!(local.contains(&"--sub-file=/a.srt".into()));
    }

    #[test]
    fn erro_do_vlc_e_o_primeiro() {
        let log = "[0a] main libvlc: Running vlc\n\
                   [0b] access stream error: HTTP 404 error\n\
                   [0c] http stream error: outro";
        assert_eq!(erro_do_vlc(log), Some("HTTP 404 error"));
        assert_eq!(erro_do_vlc("[0a] main playlist: end of playlist"), None);
    }
}
