package io.github.antoniofernandodj.popcorntimers

import android.app.NativeActivity
import android.os.Process

/** Carrega a biblioteca do `lib_name` do manifesto; o resto é Rust. */
class MainActivity : NativeActivity() {
    /**
     * O `NativeActivity` espera aqui o fim do `android_main`, que o winit nunca
     * encerra: o app travaria. Sem o processo, ele reabre do zero.
     */
    override fun onDestroy() {
        Process.killProcess(Process.myPid())
        super.onDestroy()
    }
}
