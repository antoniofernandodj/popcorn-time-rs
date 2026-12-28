package io.github.antoniofernandodj.popcorntimers

import android.app.Application
import android.content.Context

/** Prepara o HTTPS antes de a tela abrir. Ver `src/https.rs`. */
class App : Application() {
    override fun onCreate() {
        super.onCreate()
        System.loadLibrary("popcorn_time_rs")
        iniciarHttps(this)
    }

    private external fun iniciarHttps(contexto: Context)
}
