//! A `MainActivity`, para o Rust chamar o que só o Java faz.

use std::sync::Mutex;

use jni::errors::{Error, Result, ThrowRuntimeExAndDefault};
use jni::objects::{JObject, JString};
use jni::refs::Global;
use jni::strings::JNIStr;
use jni::{Env, EnvUnowned, JValue, JavaVM, jni_mangle, jni_sig};

static TELA: Mutex<Option<Global<JObject<'static>>>> = Mutex::new(None);

pub fn na_tela<T>(
    f: impl FnOnce(&mut Env, &JObject) -> Result<T>,
) -> Result<T> {
    let tela = TELA.lock().unwrap_or_else(|e| e.into_inner());
    let Some(tela) = tela.as_ref() else {
        return Err(Error::NullPtr("MainActivity"));
    };
    JavaVM::singleton()?.attach_current_thread(|env| f(env, tela.as_ref()))
}

/// Chama `abrirPasta` ou `abrirSite`, que devolvem o erro, ou vazio.
pub fn abrir(metodo: &JNIStr, alvo: &str) -> std::result::Result<(), String> {
    let erro = na_tela(|env, tela| {
        let alvo = env.new_string(alvo)?;
        let erro = env
            .call_method(
                tela,
                metodo,
                jni_sig!("(Ljava/lang/String;)Ljava/lang/String;"),
                &[JValue::from(&alvo)],
            )?
            .l()?;
        env.cast_local::<JString>(erro)?.try_to_string(env)
    });
    match erro {
        Ok(erro) if erro.is_empty() => Ok(()),
        Ok(erro) => Err(erro),
        Err(e) => Err(format!("não abri: {e}")),
    }
}

/// `MainActivity.registrar()`, ao criar a tela.
#[jni_mangle("io.github.antoniofernandodj.popcorntimers.MainActivity")]
pub fn registrar<'a>(mut env: EnvUnowned<'a>, tela: JObject<'a>) {
    env.with_env(|env| -> Result<()> {
        let tela = env.new_global_ref(tela)?;
        *TELA.lock().unwrap_or_else(|e| e.into_inner()) = Some(tela);
        Ok(())
    })
    .resolve::<ThrowRuntimeExAndDefault>();
}
