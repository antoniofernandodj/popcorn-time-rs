//! A libmpv, aberta em execução. Só o que a prova usa.

use std::ffi::{CStr, CString, c_char, c_int, c_void};
use std::path::Path;
use std::ptr::null_mut;
use std::sync::mpsc::{Receiver, Sender, channel};

use libloading::Library;

type Alca = *mut c_void;

/// `mpv_render_param`.
#[repr(C)]
struct Param {
    tipo: c_int,
    dado: *mut c_void,
}

const FIM: Param = Param {
    tipo: 0,
    dado: null_mut(),
};
const API: c_int = 1;
const ESPERAR_A_HORA: c_int = 12;
const TAMANHO: c_int = 17;
const FORMATO: c_int = 18;
const PASSO: c_int = 19;
const DESTINO: c_int = 20;
/// `MPV_RENDER_UPDATE_FRAME`.
const QUADRO_NOVO: u64 = 1;

pub struct Mpv {
    render: Alca,
    acordar: Receiver<()>,
    f: Funcoes,
}

/// A parte que comanda. A libmpv aceita chamadas de qualquer thread.
pub struct Controle {
    m: Alca,
    f: Funcoes,
}
unsafe impl Send for Mpv {}
unsafe impl Send for Controle {}

#[derive(Clone, Copy)]
struct Funcoes {
    comando: unsafe extern "C" fn(Alca, *const *const c_char) -> c_int,
    mudar: unsafe extern "C" fn(Alca, *const c_char, *const c_char) -> c_int,
    ler: unsafe extern "C" fn(Alca, *const c_char) -> *mut c_char,
    soltar: unsafe extern "C" fn(*mut c_void),
    erro: unsafe extern "C" fn(c_int) -> *const c_char,
    novidade: unsafe extern "C" fn(Alca) -> u64,
    desenhar: unsafe extern "C" fn(Alca, *mut Param) -> c_int,
}

fn texto(s: &str) -> CString {
    CString::new(s).expect("texto com byte nulo")
}

fn abrir_biblioteca() -> Result<Library, String> {
    let nomes: &[&str] = if cfg!(windows) {
        &["libmpv-2.dll", "mpv-2.dll"]
    } else if cfg!(target_os = "macos") {
        &["libmpv.2.dylib", "/opt/homebrew/lib/libmpv.2.dylib"]
    } else {
        &["libmpv.so.2", "libmpv.so.1"]
    };
    let dado = std::env::var("GLACIER_LIBMPV").ok();
    let mut erros = String::new();
    for nome in dado.iter().map(String::as_str).chain(nomes.iter().copied()) {
        match unsafe { Library::new(nome) } {
            Ok(l) => return Ok(l),
            Err(e) => erros += &format!("\n  {nome}: {e}"),
        }
    }
    Err(format!(
        "não achei a libmpv. Instale-a:\n  \
         Arch: sudo pacman -S mpv\n  \
         Debian e Ubuntu: sudo apt install libmpv2\n  \
         Fedora: sudo dnf install mpv-libs\n\
         ou aponte GLACIER_LIBMPV para ela. O que tentei:{erros}"
    ))
}

extern "C" fn avisar(canal: *mut c_void) {
    let canal = unsafe { &*(canal as *const Sender<()>) };
    let _ = canal.send(());
}

/// Abre o vídeo, já tocando. As opções são as do plano do player: sem scripts,
/// sem a configuração do usuário e sem `yt-dlp`.
pub fn abrir(
    video: &Path,
    legenda: Option<&Path>,
    inicio: f64,
) -> Result<(Mpv, Controle), String> {
    // Vive até o fim do processo: as funções abaixo apontam para ela.
    let lib: &'static Library = Box::leak(Box::new(abrir_biblioteca()?));
    macro_rules! funcao {
        ($nome:literal) => {
            *unsafe { lib.get($nome) }.map_err(|e| e.to_string())?
        };
    }
    let f = Funcoes {
        comando: funcao!(b"mpv_command"),
        mudar: funcao!(b"mpv_set_property_string"),
        ler: funcao!(b"mpv_get_property_string"),
        soltar: funcao!(b"mpv_free"),
        erro: funcao!(b"mpv_error_string"),
        novidade: funcao!(b"mpv_render_context_update"),
        desenhar: funcao!(b"mpv_render_context_render"),
    };
    let criar: unsafe extern "C" fn() -> Alca = funcao!(b"mpv_create");
    let opcao: unsafe extern "C" fn(
        Alca,
        *const c_char,
        *const c_char,
    ) -> c_int = funcao!(b"mpv_set_option_string");
    let iniciar: unsafe extern "C" fn(Alca) -> c_int =
        funcao!(b"mpv_initialize");
    let criar_render: unsafe extern "C" fn(
        *mut Alca,
        Alca,
        *mut Param,
    ) -> c_int = funcao!(b"mpv_render_context_create");
    let ao_mudar: unsafe extern "C" fn(
        Alca,
        extern "C" fn(*mut c_void),
        *mut c_void,
    ) = funcao!(b"mpv_render_context_set_update_callback");

    let m = unsafe { criar() };
    if m.is_null() {
        return Err("a libmpv não iniciou (LC_NUMERIC não é C?)".into());
    }
    let conferir = |o_que: &str, codigo: c_int| {
        if codigo >= 0 {
            return Ok(());
        }
        let motivo = unsafe { CStr::from_ptr((f.erro)(codigo)) };
        Err(format!("{o_que}: {}", motivo.to_string_lossy()))
    };
    for (nome, valor) in [
        ("vo", "libmpv"),
        ("config", "no"),
        ("load-scripts", "no"),
        ("ytdl", "no"),
        ("osc", "no"),
        ("input-default-bindings", "no"),
        ("loop-file", "inf"),
        ("start", &inicio.to_string()),
        // Quem espera a hora do quadro é a própria mpv, antes de avisar.
        ("video-timing-offset", "0"),
        // Só para a prova rodar numa máquina sem som.
        ("ao", &std::env::var("PROVA_AO").unwrap_or_default()),
    ] {
        let (n, v) = (texto(nome), texto(valor));
        // Uma opção que a versão instalada não tem não impede a prova.
        let codigo = unsafe { opcao(m, n.as_ptr(), v.as_ptr()) };
        if let Err(e) = conferir(nome, codigo) {
            eprintln!("aviso: {e}");
        }
    }
    conferir("mpv_initialize", unsafe { iniciar(m) })?;

    let mut render = null_mut();
    let mut params = [
        Param {
            tipo: API,
            dado: c"sw".as_ptr() as _,
        },
        FIM,
    ];
    conferir("render", unsafe {
        criar_render(&mut render, m, params.as_mut_ptr())
    })?;
    let (envia, acordar) = channel();
    unsafe {
        ao_mudar(render, avisar, Box::into_raw(Box::new(envia)) as _);
    }

    let controle = Controle { m, f };
    if let Some(l) = legenda {
        controle.mudar("sub-files", &l.to_string_lossy())?;
    }
    controle.comando(&["loadfile", &video.to_string_lossy()])?;
    let mpv = Mpv { render, acordar, f };
    Ok((mpv, controle))
}

impl Mpv {
    /// Espera o próximo quadro. `false` quando não há mais nada a esperar.
    pub fn esperar_quadro(&self) -> bool {
        while self.acordar.recv().is_ok() {
            // Os avisos se acumulam; um `update` responde por todos.
            while self.acordar.try_recv().is_ok() {}
            if unsafe { (self.f.novidade)(self.render) } & QUADRO_NOVO != 0 {
                return true;
            }
        }
        false
    }

    /// Escreve o quadro em `destino`, com a legenda já desenhada.
    pub fn desenhar(&self, largura: u32, altura: u32, destino: &mut [u8]) {
        let mut tamanho = [largura as c_int, altura as c_int];
        let mut passo = largura as usize * 4;
        assert_eq!(destino.len(), passo * altura as usize);
        let mut esperar: c_int = 0;
        let param = |tipo, dado| Param { tipo, dado };
        let mut params = [
            param(TAMANHO, tamanho.as_mut_ptr() as _),
            param(FORMATO, c"rgb0".as_ptr() as _),
            param(PASSO, &raw mut passo as _),
            param(DESTINO, destino.as_mut_ptr() as _),
            param(ESPERAR_A_HORA, &raw mut esperar as _),
            FIM,
        ];
        unsafe { (self.f.desenhar)(self.render, params.as_mut_ptr()) };
    }
}

impl Controle {
    pub fn comando(&self, partes: &[&str]) -> Result<(), String> {
        let partes: Vec<_> = partes.iter().map(|p| texto(p)).collect();
        let mut ponteiros: Vec<_> = partes.iter().map(|p| p.as_ptr()).collect();
        ponteiros.push(std::ptr::null());
        self.conferir(&partes[0], unsafe {
            (self.f.comando)(self.m, ponteiros.as_ptr())
        })
    }

    pub fn mudar(&self, nome: &str, valor: &str) -> Result<(), String> {
        let (n, v) = (texto(nome), texto(valor));
        self.conferir(&n, unsafe {
            (self.f.mudar)(self.m, n.as_ptr(), v.as_ptr())
        })
    }

    /// Vazio quando a propriedade não tem valor agora.
    pub fn ler(&self, nome: &str) -> String {
        let nome = texto(nome);
        unsafe {
            let valor = (self.f.ler)(self.m, nome.as_ptr());
            if valor.is_null() {
                return String::new();
            }
            let copia = CStr::from_ptr(valor).to_string_lossy().into_owned();
            (self.f.soltar)(valor as _);
            copia
        }
    }

    pub fn numero(&self, nome: &str) -> f64 {
        self.ler(nome).parse().unwrap_or_default()
    }

    fn conferir(&self, o_que: &CStr, codigo: c_int) -> Result<(), String> {
        if codigo >= 0 {
            return Ok(());
        }
        let motivo = unsafe { CStr::from_ptr((self.f.erro)(codigo)) };
        Err(format!(
            "{}: {}",
            o_que.to_string_lossy(),
            motivo.to_string_lossy()
        ))
    }
}
