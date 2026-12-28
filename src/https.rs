//! O HTTPS do `reqwest` no Android.
//!
//! Quem valida os certificados é o próprio Android, e o verificador entra em
//! pânico na primeira conexão se não receber o `Context` antes. A classe `App`,
//! em Kotlin, chama esta função ao abrir, antes de qualquer rede.

use jni::errors::ThrowRuntimeExAndDefault;
use jni::objects::JObject;
use jni::{EnvUnowned, jni_mangle};

/// `App.iniciarHttps(Context)`. Um erro vira exceção e fecha o app com o motivo
/// no `logcat`: sem isto nada baixaria.
#[jni_mangle("io.github.antoniofernandodj.popcorntimers.App")]
pub fn iniciar_https<'a>(
    mut env: EnvUnowned<'a>,
    _app: JObject<'a>,
    contexto: JObject<'a>,
) {
    env.with_env(|env| {
        rustls_platform_verifier::android::init_with_env(env, contexto)
    })
    .resolve::<ThrowRuntimeExAndDefault>();
}
