//! O quadro: da thread da mpv até a textura da janela.

use std::sync::atomic::{AtomicU32, AtomicU64, Ordering::Relaxed};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use glacier_ui::iced::widget::shader::{
    self, Action, Pipeline, Primitive, Viewport,
};
use glacier_ui::iced::{Event, Rectangle, mouse, wgpu, window};

use crate::mpv::Mpv;

/// O que a prova conta. Uma por processo.
#[derive(Default)]
pub struct Medidas {
    /// Quadros que a mpv entregou, e os que chegaram à textura.
    pub entregues: AtomicU64,
    pub mostrados: AtomicU64,
    pub redesenhos: AtomicU64,
    pub tempos: Mutex<Tempos>,
}

/// Em milissegundos, um valor por quadro.
#[derive(Default)]
pub struct Tempos {
    pub desenho: Vec<f32>,
    pub envio: Vec<f32>,
    pub intervalo: Vec<f32>,
    ultimo: Option<Instant>,
}

pub static MEDIDAS: Medidas = Medidas {
    entregues: AtomicU64::new(0),
    mostrados: AtomicU64::new(0),
    redesenhos: AtomicU64::new(0),
    tempos: Mutex::new(Tempos {
        desenho: Vec::new(),
        envio: Vec::new(),
        intervalo: Vec::new(),
        ultimo: None,
    }),
};

/// O tamanho do vídeo na janela, em pixels, e o teto de linhas do quadro.
static LARGURA: AtomicU32 = AtomicU32::new(1280);
static ALTURA: AtomicU32 = AtomicU32::new(720);
pub static TETO: AtomicU32 = AtomicU32::new(1080);

fn trancar<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

pub fn tempos() -> MutexGuard<'static, Tempos> {
    trancar(&MEDIDAS.tempos)
}

fn ms(d: Duration) -> f32 {
    d.as_secs_f32() * 1000.0
}

#[derive(Default)]
pub struct Quadro {
    pub largura: u32,
    pub altura: u32,
    numero: u64,
    chegou: Option<Instant>,
    pixels: Vec<u8>,
}

/// O quadro mais novo. Quem desenha troca o ponteiro, e quem mostra o copia.
#[derive(Clone, Default)]
pub struct Tela(Arc<Mutex<Arc<Quadro>>>);

impl Tela {
    pub fn atual(&self) -> Arc<Quadro> {
        trancar(&self.0).clone()
    }
}

fn tamanho_do_quadro() -> (u32, u32) {
    let (l, a) = (LARGURA.load(Relaxed).max(16), ALTURA.load(Relaxed).max(16));
    let teto = TETO.load(Relaxed);
    if a <= teto {
        (l, a)
    } else {
        ((l as f32 * teto as f32 / a as f32).round() as u32, teto)
    }
}

/// A thread do vídeo. Reaproveita os buffers: três bastam.
pub fn produzir(mpv: Mpv, tela: Tela) {
    let mut buffers: Vec<Arc<Quadro>> = vec![];
    let mut numero = 0;
    while mpv.esperar_quadro() {
        let livre = buffers.iter().position(|b| Arc::strong_count(b) == 1);
        let mut quadro = livre.map_or_else(Default::default, |i| {
            Arc::try_unwrap(buffers.swap_remove(i)).unwrap_or_default()
        });
        (quadro.largura, quadro.altura) = tamanho_do_quadro();
        let bytes = quadro.largura as usize * quadro.altura as usize * 4;
        quadro.pixels.resize(bytes, 0);

        let inicio = Instant::now();
        mpv.desenhar(quadro.largura, quadro.altura, &mut quadro.pixels);
        tempos().desenho.push(ms(inicio.elapsed()));

        numero += 1;
        quadro.numero = numero;
        quadro.chegou = Some(Instant::now());
        let quadro = Arc::new(quadro);
        buffers.push(quadro.clone());
        *trancar(&tela.0) = quadro;
        MEDIDAS.entregues.fetch_add(1, Relaxed);
    }
}

/// O widget. `periodo` é a duração de um quadro do vídeo.
pub struct Video {
    pub tela: Tela,
    pub periodo: Duration,
}

impl<M> shader::Program<M> for Video {
    type State = ();
    type Primitive = Imagem;

    /// Pede só o redesenho, sem mensagem: a `view` do app não roda por quadro.
    fn update(
        &self,
        _: &mut (),
        evento: &Event,
        _: Rectangle,
        _: mouse::Cursor,
    ) -> Option<Action<M>> {
        let Event::Window(window::Event::RedrawRequested(agora)) = evento
        else {
            return None;
        };
        // Cada pedido redesenha a janela inteira: mira logo depois da hora em
        // que o próximo quadro deve chegar, em vez de olhar toda hora.
        let previsto = self
            .tela
            .atual()
            .chegou
            .map(|c| c + self.periodo + Duration::from_millis(2));
        let cedo = *agora + Duration::from_millis(4);
        Some(Action::request_redraw_at(
            previsto.map_or(cedo, |p| p.max(cedo)),
        ))
    }

    fn draw(&self, _: &(), _: mouse::Cursor, _: Rectangle) -> Imagem {
        MEDIDAS.redesenhos.fetch_add(1, Relaxed);
        Imagem(self.tela.atual())
    }
}

pub struct Imagem(Arc<Quadro>);

impl std::fmt::Debug for Imagem {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "Imagem({})", self.0.numero)
    }
}

pub struct Placa {
    pipeline: wgpu::RenderPipeline,
    filtro: wgpu::Sampler,
    formato: wgpu::TextureFormat,
    textura: Option<(wgpu::Texture, wgpu::BindGroup, u64)>,
}

impl Pipeline for Placa {
    fn new(
        placa: &wgpu::Device,
        _: &wgpu::Queue,
        alvo: wgpu::TextureFormat,
    ) -> Self {
        let modulo = placa.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("video"),
            source: wgpu::ShaderSource::Wgsl(include_str!("video.wgsl").into()),
        });
        let pipeline =
            placa.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
                label: Some("video"),
                layout: None,
                vertex: wgpu::VertexState {
                    module: &modulo,
                    entry_point: Some("vertice"),
                    compilation_options: Default::default(),
                    buffers: &[],
                },
                primitive: Default::default(),
                depth_stencil: None,
                multisample: Default::default(),
                fragment: Some(wgpu::FragmentState {
                    module: &modulo,
                    entry_point: Some("cor"),
                    compilation_options: Default::default(),
                    targets: &[Some(alvo.into())],
                }),
                multiview: None,
                cache: None,
            });
        let filtro = placa.create_sampler(&wgpu::SamplerDescriptor {
            mag_filter: wgpu::FilterMode::Linear,
            min_filter: wgpu::FilterMode::Linear,
            ..Default::default()
        });
        // A textura acompanha o alvo: misturar os dois lava as cores.
        let formato = if alvo.is_srgb() {
            wgpu::TextureFormat::Rgba8UnormSrgb
        } else {
            wgpu::TextureFormat::Rgba8Unorm
        };
        Self {
            pipeline,
            filtro,
            formato,
            textura: None,
        }
    }
}

impl Placa {
    fn textura(
        &self,
        placa: &wgpu::Device,
        tamanho: wgpu::Extent3d,
    ) -> Textura {
        let textura = placa.create_texture(&wgpu::TextureDescriptor {
            label: Some("video"),
            size: tamanho,
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: self.formato,
            usage: wgpu::TextureUsages::TEXTURE_BINDING
                | wgpu::TextureUsages::COPY_DST,
            view_formats: &[],
        });
        let vista = textura.create_view(&Default::default());
        let grupo = placa.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("video"),
            layout: &self.pipeline.get_bind_group_layout(0),
            entries: &[
                wgpu::BindGroupEntry {
                    binding: 0,
                    resource: wgpu::BindingResource::TextureView(&vista),
                },
                wgpu::BindGroupEntry {
                    binding: 1,
                    resource: wgpu::BindingResource::Sampler(&self.filtro),
                },
            ],
        });
        (textura, grupo, 0)
    }
}

type Textura = (wgpu::Texture, wgpu::BindGroup, u64);

impl Primitive for Imagem {
    type Pipeline = Placa;

    fn prepare(
        &self,
        p: &mut Placa,
        placa: &wgpu::Device,
        fila: &wgpu::Queue,
        area: &Rectangle,
        janela: &Viewport,
    ) {
        let escala = janela.scale_factor();
        LARGURA.store((area.width * escala).round() as u32, Relaxed);
        ALTURA.store((area.height * escala).round() as u32, Relaxed);

        let q = &self.0;
        if q.numero == 0 {
            return;
        }
        let tamanho = wgpu::Extent3d {
            width: q.largura,
            height: q.altura,
            depth_or_array_layers: 1,
        };
        if p.textura.as_ref().is_none_or(|t| t.0.size() != tamanho) {
            p.textura = Some(p.textura(placa, tamanho));
        }
        let Some((textura, _, enviado)) = &mut p.textura else {
            return;
        };
        if *enviado == q.numero {
            return;
        }
        *enviado = q.numero;

        let inicio = Instant::now();
        fila.write_texture(
            textura.as_image_copy(),
            &q.pixels,
            wgpu::TexelCopyBufferLayout {
                offset: 0,
                bytes_per_row: Some(q.largura * 4),
                rows_per_image: None,
            },
            tamanho,
        );
        let mut t = tempos();
        t.envio.push(ms(inicio.elapsed()));
        if let Some(antes) = t.ultimo.replace(inicio) {
            t.intervalo.push(ms(inicio - antes));
        }
        MEDIDAS.mostrados.fetch_add(1, Relaxed);
    }

    fn draw(&self, p: &Placa, passe: &mut wgpu::RenderPass<'_>) -> bool {
        if let Some((_, grupo, _)) = &p.textura {
            passe.set_pipeline(&p.pipeline);
            passe.set_bind_group(0, grupo, &[]);
            passe.draw(0..3, 0..1);
        }
        true
    }
}
