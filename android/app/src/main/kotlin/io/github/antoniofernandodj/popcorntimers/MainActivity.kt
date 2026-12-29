package io.github.antoniofernandodj.popcorntimers

import android.Manifest
import android.app.NativeActivity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.net.Uri
import android.os.Build
import android.os.Build.VERSION_CODES.TIRAMISU
import android.os.Bundle
import android.os.Process
import java.io.File
import java.io.IOException

private const val VLC = "org.videolan.vlc"

// O mesmo valor de `src/midia.rs`. O VLC não usa negativos além do -1.
private const val SEM_VLC = -100

/**
 * Carrega a biblioteca do `lib_name` do manifesto; o resto é Rust. Por aqui
 * só passa o que precisa do Java: o VLC, a pedido de `src/player_android.rs`, o
 * serviço de fundo, de `src/fundo.rs`, e outros apps, de `src/services.rs`.
 */
class MainActivity : NativeActivity() {
    /** O vídeo aberto: o fim atrasado de um anterior não para o serviço. */
    private var atual = 0
    private var perguntou = false

    override fun onCreate(estado: Bundle?) {
        registrar()
        super.onCreate(estado)
    }

    /** O serviço que não pôde começar com o app fora da tela começa aqui. */
    override fun onResume() {
        super.onResume()
        ServicoDeFundo.atualizar(this)
    }

    /**
     * O `NativeActivity` espera aqui o fim do `android_main`, que o winit nunca
     * encerra: o app travaria. Sem o processo, ele reabre do zero.
     */
    override fun onDestroy() {
        Process.killProcess(Process.myPid())
        super.onDestroy()
    }

    /** O Rust chama, de outra thread, quando os downloads mudam. */
    fun baixando(quantos: Int, porcento: Int, nome: String) = runOnUiThread {
        ServicoDeFundo.baixando(this, quantos, porcento, nome)
        if (quantos > 0) pedirNotificacao()
    }

    /** Sem ela o download continua, só que sem mostrar o progresso. */
    private fun pedirNotificacao() {
        if (perguntou || Build.VERSION.SDK_INT < TIRAMISU) return
        perguntou = true
        val permissao = Manifest.permission.POST_NOTIFICATIONS
        val falta = checkSelfPermission(permissao) != PERMISSION_GRANTED
        // Verdadeiro depois de uma recusa: não insiste.
        if (falta && !shouldShowRequestPermissionRationale(permissao)) {
            requestPermissions(arrayOf(permissao), 0)
        }
    }

    /** O Rust chama, de outra thread. Devolve o erro, ou vazio. */
    fun abrirPasta(caminho: String): String = mostrarPasta(caminho)

    /** O Rust chama, de outra thread. Devolve o erro, ou vazio. */
    fun abrirSite(endereco: String): String = mostrarSite(endereco)

    /** O Rust chama, de outra thread. `inicio` vem em milissegundos. */
    fun abrirVideo(
        numero: Int,
        endereco: String,
        titulo: String,
        legenda: String,
        inicio: Long,
    ) {
        val copia = if (legenda.isEmpty()) null else compartilhar(legenda)
        val pedido = Intent(Intent.ACTION_VIEW)
            .setDataAndType(Uri.parse(endereco), "video/*")
            .putExtra("title", titulo)
            // Sem isto o VLC retomaria de onde ele mesmo parou.
            .putExtra("from_start", inicio <= 0)
            .putExtra("position", inicio)
        if (copia != null) pedido.putExtra("subtitles_location", copia)
        runOnUiThread {
            atual = numero
            // Antes do VLC: depois, com o app atrás, o Android recusa.
            ServicoDeFundo.tocando(this, true)
            if (!abrirNoVlc(pedido, numero)) {
                ServicoDeFundo.tocando(this, false)
                aoFechar(numero, SEM_VLC, 0, 0)
            }
        }
    }

    /** O Rust chama, de outra thread. */
    fun fecharVideo(numero: Int) = runOnUiThread { finishActivity(numero) }

    /** Direto na tela do vídeo; se um dia ela mudar de nome, pela entrada. */
    private fun abrirNoVlc(pedido: Intent, numero: Int): Boolean {
        val direto = Intent(pedido)
            .setClassName(VLC, "$VLC.gui.video.VideoPlayerActivity")
        for (tentativa in listOf(direto, pedido.setPackage(VLC))) {
            try {
                startActivityForResult(tentativa, numero)
                return true
            } catch (_: ActivityNotFoundException) {
            } catch (_: SecurityException) {
            }
        }
        return false
    }

    /**
     * O VLC não lê a pasta do app, só a `Android/media`. Sem a cópia, o vídeo
     * abre sem a legenda.
     */
    private fun compartilhar(legenda: String): String? = try {
        val origem = File(legenda)
        val pasta = File(externalMediaDirs.first(), "legendas")
        pasta.deleteRecursively()
        origem.copyTo(File(pasta, origem.name), overwrite = true).path
    } catch (_: IOException) {
        null
    } catch (_: NoSuchElementException) {
        null
    }

    @Deprecated("O NativeActivity não tem a alternativa do AndroidX.")
    override fun onActivityResult(numero: Int, codigo: Int, dados: Intent?) {
        super.onActivityResult(numero, codigo, dados)
        if (numero == atual) ServicoDeFundo.tocando(this, false)
        aoFechar(
            numero,
            codigo,
            dados?.getLongExtra("extra_position", 0) ?: 0,
            dados?.getLongExtra("extra_duration", 0) ?: 0,
        )
    }

    private external fun registrar()

    private external fun aoFechar(
        numero: Int,
        codigo: Int,
        posicao: Long,
        duracao: Long,
    )
}
