package io.github.antoniofernandodj.popcorntimers

import android.app.Application
import android.content.Context
import java.io.File
import java.io.IOException

/** Prepara o HTTPS antes de a tela abrir. Ver `src/https.rs`. */
class App : Application() {
    override fun onCreate() {
        super.onCreate()
        esconderDaGaleria()
        System.loadLibrary("popcorn_time_rs")
        iniciarHttps(this)
    }

    /** O cache fica na `Android/media`, que a galeria varre. */
    private fun esconderDaGaleria() {
        try {
            externalMediaDirs.firstOrNull()
                ?.let { File(it, ".nomedia").createNewFile() }
        } catch (_: IOException) {
            // Só faltaria esconder as capas.
        }
    }

    private external fun iniciarHttps(contexto: Context)
}
