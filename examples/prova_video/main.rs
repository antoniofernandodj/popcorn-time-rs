//! A F0 do `docs/PLANO_PLAYER_VIDEO.md` do glacier-ui: o vídeo da libmpv dentro
//! de uma janela do iced, medido nesta máquina.
//!
//! ```sh
//! cargo run --release --example prova_video -- filme.mkv
//! cargo run --release --example prova_video -- filme.mkv --ver
//! ```
//!
//! Mora aqui, e não no glacier-ui, por causa do `vendor/wgpu-hal`: sem ele, numa
//! Intel HD 2500 o iced desenha na CPU e ignora o shader do vídeo.

mod mpv;
mod quadro;

use std::path::PathBuf;
use std::process::exit;
use std::sync::atomic::{AtomicU64, Ordering::Relaxed};
use std::time::{Duration, Instant};

use glacier_ui::iced::widget::{
    column, container, shader, slider, stack, text,
};
use glacier_ui::iced::{
    self, Color, Element, Event, Fill, Subscription, Task, event, keyboard,
    window,
};
use quadro::{MEDIDAS, TETO, Tela, Video, tempos};

const ASSENTAR: Duration = Duration::from_millis(2500);
const MEDIR: Duration = Duration::from_secs(10);
/// O critério da F0.
const PERDA_ACEITA: f64 = 1.0;

struct Cenario {
    nome: &'static str,
    cheia: bool,
    placa: bool,
    teto: u32,
}

const fn cenario(
    nome: &'static str,
    cheia: bool,
    placa: bool,
    teto: u32,
) -> Cenario {
    Cenario {
        nome,
        cheia,
        placa,
        teto,
    }
}

const CENARIOS: [Cenario; 6] = [
    cenario("janela, CPU", false, false, 1080),
    cenario("janela, placa", false, true, 1080),
    cenario("cheia, CPU", true, false, 1080),
    cenario("cheia, placa", true, true, 1080),
    cenario("cheia, CPU, 720", true, false, 720),
    cenario("cheia, placa, 720", true, true, 720),
];

struct Pedido {
    video: PathBuf,
    legenda: Option<PathBuf>,
    inicio: Option<f64>,
    ver: bool,
}

const USO: &str = "uso: cargo run --release --example prova_video -- \
VIDEO [--legenda ARQUIVO] [--inicio SEGUNDOS] [--ver]

Mede em seis situações, em cerca de um minuto e meio. Use um filme de verdade,
em 1080p. Com --ver, só toca em tela cheia, para conferir o som. Esc sai.";

fn ler_pedido() -> Result<Pedido, String> {
    let mut p = Pedido {
        video: PathBuf::new(),
        legenda: None,
        inicio: None,
        ver: false,
    };
    let mut args = std::env::args_os().skip(1);
    while let Some(a) = args.next() {
        match a.to_str() {
            Some("--ver") => p.ver = true,
            Some("--legenda") => p.legenda = args.next().map(PathBuf::from),
            Some("--inicio") => {
                let n = args.next().and_then(|n| n.to_str()?.parse().ok());
                p.inicio = Some(n.ok_or("--inicio pede segundos")?);
            }
            _ => p.video = a.into(),
        }
    }
    if p.video.as_os_str().is_empty() {
        return Err(USO.into());
    }
    for arquivo in std::iter::once(&p.video).chain(&p.legenda) {
        if !arquivo.is_file() {
            return Err(format!("não achei: {}", arquivo.display()));
        }
    }
    Ok(p)
}

/// Os contadores no começo da medição.
struct Marca {
    quando: Instant,
    entregues: u64,
    mostrados: u64,
    redesenhos: u64,
    views: u64,
    cpu: Option<f64>,
}

impl Marca {
    fn agora() -> Self {
        Self {
            quando: Instant::now(),
            entregues: MEDIDAS.entregues.load(Relaxed),
            mostrados: MEDIDAS.mostrados.load(Relaxed),
            redesenhos: MEDIDAS.redesenhos.load(Relaxed),
            views: VIEWS.load(Relaxed),
            cpu: segundos_de_cpu(),
        }
    }
}

/// O tempo de CPU do processo, em todas as threads. Só no Linux.
fn segundos_de_cpu() -> Option<f64> {
    let stat = std::fs::read_to_string("/proc/self/stat").ok()?;
    // O nome, entre parênteses, pode ter espaços.
    let campos: Vec<_> = stat.rsplit_once(')')?.1.split(' ').collect();
    let ticks: f64 =
        campos[12].parse::<f64>().ok()? + campos[13].parse::<f64>().ok()?;
    // `CLK_TCK` é 100 em todo Linux de desktop.
    Some(ticks / 100.0)
}

enum Fase {
    Abrindo(Instant),
    Assentando(Instant),
    Medindo(Marca),
    Vendo,
    Fim,
}

struct App {
    mpv: mpv::Controle,
    tela: Tela,
    pedido: Pedido,
    /// Os quadros por segundo do vídeo.
    fps: f64,
    inicio: f64,
    janela: Option<window::Id>,
    atual: usize,
    fase: Fase,
    /// `None` quando a placa não decodificou, e a medida é da CPU.
    perdas: Vec<Option<f64>>,
}

#[derive(Debug, Clone)]
enum Mensagem {
    Tique,
    Janela(Option<window::Id>),
    Controle,
    Sair,
}

static VIEWS: AtomicU64 = AtomicU64::new(0);

impl App {
    fn atualizar(&mut self, m: Mensagem) -> Task<Mensagem> {
        match m {
            Mensagem::Tique => return self.andar(),
            Mensagem::Janela(id) => self.janela = id,
            // Os controles só existem para pesar no desenho.
            Mensagem::Controle => {}
            Mensagem::Sair => {
                let _ = self.mpv.comando(&["stop"]);
                return iced::exit();
            }
        }
        Task::none()
    }

    fn andar(&mut self) -> Task<Mensagem> {
        match &self.fase {
            Fase::Abrindo(desde) => {
                if self.mpv.ler("idle-active") == "yes" {
                    falhar("a libmpv não abriu este arquivo");
                }
                let entregues = MEDIDAS.entregues.load(Relaxed);
                let mostrados = MEDIDAS.mostrados.load(Relaxed);
                if self.janela.is_some() && mostrados > 0 {
                    return self.comecar();
                }
                if desde.elapsed() > Duration::from_secs(20) {
                    falhar(if entregues == 0 {
                        "a libmpv não entregou nenhum quadro em 20 s"
                    } else {
                        "os quadros chegam, mas a janela não os desenha. O \
                         iced deve estar desenhando na CPU, sem a placa: ver \
                         docs/ROLAGEM.md"
                    });
                }
            }
            Fase::Assentando(desde) if desde.elapsed() >= ASSENTAR => {
                let mut t = tempos();
                t.desenho.clear();
                t.envio.clear();
                t.intervalo.clear();
                drop(t);
                self.fase = Fase::Medindo(Marca::agora());
            }
            Fase::Medindo(marca) if marca.quando.elapsed() >= MEDIR => {
                let perda = relatar(
                    &CENARIOS[self.atual],
                    marca,
                    self.fps,
                    &self.tela,
                    &self.mpv,
                );
                // A mpv cai na CPU, sem erro, quando a placa não serve.
                let sem_placa = CENARIOS[self.atual].placa
                    && matches!(
                        self.mpv.ler("hwdec-current").as_str(),
                        "" | "no"
                    );
                if sem_placa {
                    println!("{:<18} a placa não decodificou: foi a CPU", "");
                }
                self.perdas.push((!sem_placa).then_some(perda));
                self.atual += 1;
                if self.atual == CENARIOS.len() {
                    concluir(&self.perdas);
                    self.fase = Fase::Fim;
                    return self.atualizar(Mensagem::Sair);
                }
                return self.preparar();
            }
            _ => {}
        }
        Task::none()
    }

    fn comecar(&mut self) -> Task<Mensagem> {
        let fps = self.mpv.numero("container-fps");
        self.fps = if fps > 0.0 { fps } else { 24.0 };
        let duracao = self.mpv.numero("duration");
        // Os créditos de abertura são quadros pretos, leves demais.
        self.inicio = self.pedido.inicio.unwrap_or(duracao * 0.3);
        cabecalho(&self.mpv, self.fps, duracao, self.inicio);
        if self.pedido.ver {
            self.fase = Fase::Vendo;
            let _ = self.mpv.mudar("hwdec", "auto-copy-safe");
            return self.modo(true);
        }
        self.preparar()
    }

    /// Todos os cenários tocam o mesmo trecho.
    fn preparar(&mut self) -> Task<Mensagem> {
        let c = &CENARIOS[self.atual];
        TETO.store(c.teto, Relaxed);
        let hwdec = if c.placa { "auto-copy-safe" } else { "no" };
        let inicio = self.inicio.to_string();
        let mudou = self
            .mpv
            .mudar("hwdec", hwdec)
            .and(self.mpv.comando(&["seek", &inicio, "absolute"]));
        if let Err(e) = mudou {
            eprintln!("aviso: {e}");
        }
        self.fase = Fase::Assentando(Instant::now());
        self.modo(c.cheia)
    }

    fn modo(&self, cheia: bool) -> Task<Mensagem> {
        let modo = if cheia {
            window::Mode::Fullscreen
        } else {
            window::Mode::Windowed
        };
        self.janela
            .map_or_else(Task::none, |id| window::set_mode(id, modo))
    }

    fn view(&self) -> Element<'_, Mensagem> {
        VIEWS.fetch_add(1, Relaxed);
        let video = shader(Video {
            tela: self.tela.clone(),
            periodo: Duration::from_secs_f64(1.0 / self.fps),
        })
        .width(Fill)
        .height(Fill);
        let aviso = match self.fase {
            Fase::Abrindo(_) => "abrindo…".into(),
            Fase::Fim => String::new(),
            Fase::Vendo => "Confira o som e a imagem. Esc sai.".into(),
            _ => format!(
                "{}/{}  {}",
                self.atual + 1,
                CENARIOS.len(),
                CENARIOS[self.atual].nome
            ),
        };
        let controles = column![
            text(aviso).size(20).color(Color::WHITE),
            slider(0.0..=100.0, 35.0, |_| Mensagem::Controle),
        ]
        .spacing(8);
        stack![video, container(controles).padding(24).align_top(Fill)].into()
    }

    fn ouvir(&self) -> Subscription<Mensagem> {
        Subscription::batch([
            iced::time::every(Duration::from_millis(250))
                .map(|_| Mensagem::Tique),
            event::listen_with(|evento, _, id| match evento {
                Event::Window(window::Event::Opened { .. }) => {
                    Some(Mensagem::Janela(Some(id)))
                }
                Event::Keyboard(keyboard::Event::KeyPressed {
                    key: keyboard::Key::Named(keyboard::key::Named::Escape),
                    ..
                }) => Some(Mensagem::Sair),
                _ => None,
            }),
        ])
    }
}

fn falhar(motivo: &str) -> ! {
    eprintln!("\nerro: {motivo}");
    exit(1);
}

/// Os `/dev/dri` abertos: sem nenhum, quem desenha é a CPU.
fn placas_abertas() -> String {
    let mut nomes: Vec<_> = std::fs::read_dir("/proc/self/fd")
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|e| std::fs::read_link(e.path()).ok())
        .filter(|p| p.starts_with("/dev/dri"))
        .map(|p| p.display().to_string())
        .collect();
    nomes.sort();
    nomes.dedup();
    if nomes.is_empty() {
        return "nenhuma".into();
    }
    nomes.join(", ")
}

fn cabecalho(mpv: &mpv::Controle, fps: f64, duracao: f64, inicio: f64) {
    println!("\n== prova de vídeo ==");
    println!("mpv:    {}", mpv.ler("mpv-version"));
    println!("ffmpeg: {}", mpv.ler("ffmpeg-version"));
    println!(
        "vídeo:  {}x{} a {fps:.3} quadros/s, {} ({}), {duracao:.0} s",
        mpv.ler("width"),
        mpv.ler("height"),
        mpv.ler("video-codec"),
        mpv.ler("video-params/pixelformat"),
    );
    println!("som:    {}", mpv.ler("audio-codec-name"));
    println!("placa:  {}", placas_abertas());
    println!("trecho: a partir de {inicio:.0} s");
    let precisa = (ASSENTAR + MEDIR).as_secs_f64() + 2.0;
    if duracao > 0.0 && duracao - inicio < precisa {
        println!("AVISO: o trecho é curto e vai recomeçar no meio da medida");
    }
    println!(
        "\n{:<18} {:>10} {:>8} {:>7} {:>11} {:>11} {:>7} {:>8} {:>5}  hwdec",
        "cenário",
        "quadro",
        "mostrou",
        "perdeu",
        "desenho ms",
        "envio ms",
        "pior ms",
        "redes./s",
        "CPU"
    );
}

/// A média e o percentil 95.
fn resumo(valores: &mut [f32]) -> String {
    if valores.is_empty() {
        return "-".into();
    }
    valores.sort_by(f32::total_cmp);
    let media = valores.iter().sum::<f32>() / valores.len() as f32;
    let p95 = valores[(valores.len() - 1) * 95 / 100];
    format!("{media:.1}/{p95:.1}")
}

/// Escreve a linha do cenário e devolve a perda, em porcento.
fn relatar(
    c: &Cenario,
    antes: &Marca,
    fps: f64,
    tela: &Tela,
    mpv: &mpv::Controle,
) -> f64 {
    let agora = Marca::agora();
    let passou = (agora.quando - antes.quando).as_secs_f64();
    let esperados = passou * fps;
    let mostrados = (agora.mostrados - antes.mostrados) as f64;
    let perda = (100.0 * (1.0 - mostrados / esperados)).max(0.0);
    let cpu = antes.cpu.zip(agora.cpu).map_or("-".into(), |(a, b)| {
        format!("{:.0}%", 100.0 * (b - a) / passou)
    });
    let q = tela.atual();
    let mut t = tempos();
    let pior = t.intervalo.iter().copied().fold(0.0, f32::max);
    println!(
        "{:<18} {:>10} {:>8} {:>6.1}% {:>11} {:>11} {:>7.0} {:>8.0} {:>5}  {}",
        c.nome,
        format!("{}x{}", q.largura, q.altura),
        format!("{mostrados:.0}/{esperados:.0}"),
        perda,
        resumo(&mut t.desenho),
        resumo(&mut t.envio),
        pior,
        (agora.redesenhos - antes.redesenhos) as f64 / passou,
        cpu,
        mpv.ler("hwdec-current"),
    );
    // Onde a perda acontece: antes da entrega, é decodificar ou desenhar.
    let entregues = (agora.entregues - antes.entregues) as f64;
    if perda > PERDA_ACEITA {
        println!(
            "{:<18} a mpv entregou {entregues:.0}; o resto se perdeu {}",
            "",
            if entregues < esperados * 0.99 {
                "antes, ao decodificar ou desenhar"
            } else {
                "depois, ao mostrar"
            }
        );
    }
    // Os tiques desta prova são 4 por segundo; mais que isso seria por quadro.
    let views = (agora.views - antes.views) as f64 / passou;
    if views > 8.0 {
        println!(
            "{:<18} AVISO: a view rodou {views:.0} vezes por segundo",
            ""
        );
    }
    perda
}

fn concluir(perdas: &[Option<f64>]) {
    let passou: Vec<_> = CENARIOS
        .iter()
        .zip(perdas)
        .filter(|(c, _)| c.cheia && c.teto == 1080)
        .filter(|(_, p)| p.is_some_and(|p| p <= PERDA_ACEITA))
        .map(|(c, _)| c.nome)
        .collect();
    if passou.is_empty() {
        println!("\nNÃO PASSOU: perdeu mais de 1% em tela cheia, a 1080.");
    } else {
        println!("\nPASSOU em: {}.", passou.join(" e em "));
    }
    println!("Falta conferir o som, de ouvido: rode de novo com --ver.\n");
}

fn main() -> iced::Result {
    let pedido = ler_pedido().unwrap_or_else(|e| {
        eprintln!("{e}");
        exit(2);
    });
    let inicio = pedido.inicio.unwrap_or(0.0);
    let (motor, controle) =
        mpv::abrir(&pedido.video, pedido.legenda.as_deref(), inicio)
            .unwrap_or_else(|e| falhar(&e));
    let tela = Tela::default();
    let copia = tela.clone();
    std::thread::spawn(move || quadro::produzir(motor, copia));

    let app = std::cell::RefCell::new(Some(App {
        mpv: controle,
        tela,
        pedido,
        fps: 24.0,
        inicio,
        janela: None,
        atual: 0,
        fase: Fase::Abrindo(Instant::now()),
        perdas: vec![],
    }));
    iced::application(
        move || app.take().expect("o iced abre o app uma vez"),
        App::atualizar,
        App::view,
    )
    .subscription(App::ouvir)
    .title("Prova de vídeo")
    .window_size((1280.0, 720.0))
    .run()
}
