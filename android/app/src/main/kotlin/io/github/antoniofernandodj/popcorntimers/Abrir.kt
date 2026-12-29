package io.github.antoniofernandodj.popcorntimers

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.StrictMode
import android.provider.DocumentsContract
import android.util.Log
import java.io.File

private const val TAG = "popcorn_time_rs"
private const val MEUS_ARQUIVOS = "com.sec.android.app.myfiles"
private const val CX = "com.cxinventor.file.explorer"
private const val SOLID = "pl.solidexplorer2"

/**
 * Mostra uma pasta no gerenciador de arquivos: o da Samsung, onde houver;
 * depois o CX, o Solid e o do sistema. Devolve o erro, ou vazio.
 */
fun Activity.mostrarPasta(caminho: String): String {
    val memoria = Environment.getExternalStorageDirectory().path
    if (!outrosLeem(caminho, memoria)) return getString(R.string.pasta_oculta)
    val pasta = File(caminho)
    val pedidos = listOf(
        Intent("samsung.myfiles.intent.action.LAUNCH_MY_FILES")
            .setPackage(MEUS_ARQUIVOS)
            .putExtra("samsung.myfiles.intent.extra.START_PATH", caminho),
        porCaminho(pasta, CX),
        porCaminho(pasta, SOLID),
        Intent(Intent.ACTION_VIEW).setDataAndType(
            DocumentsContract.buildDocumentUri(
                "com.android.externalstorage.documents",
                "primary:" + caminho.removePrefix("$memoria/"),
            ),
            DocumentsContract.Document.MIME_TYPE_DIR,
        ),
    )
    // O CX e o Solid só aceitam o caminho, e o Android derruba o app que manda
    // um `file://` a outro.
    val regras = StrictMode.getVmPolicy()
    StrictMode.setVmPolicy(StrictMode.VmPolicy.LAX)
    try {
        if (pedidos.any(::abriu)) return ""
    } finally {
        StrictMode.setVmPolicy(regras)
    }
    return getString(R.string.sem_gerenciador)
}

fun Activity.mostrarSite(endereco: String): String {
    val site = Intent(Intent.ACTION_VIEW, Uri.parse(endereco))
    return if (abriu(site)) "" else getString(R.string.sem_navegador)
}

private fun porCaminho(pasta: File, app: String) = Intent(Intent.ACTION_VIEW)
    .setDataAndType(Uri.fromFile(pasta), "resource/folder")
    .setPackage(app)

private fun Activity.abriu(pedido: Intent): Boolean = try {
    // Em outra tarefa: voltar ao app pelo ícone não o fecha.
    startActivity(pedido.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    Log.i(TAG, "aberto em ${pedido.`package` ?: "outro app"}")
    true
} catch (_: ActivityNotFoundException) {
    false
} catch (e: SecurityException) {
    Log.w(TAG, "não abriu", e)
    false
}

/** Do 11 em diante, nenhum app lê a `Android/data` de outro. */
private fun outrosLeem(caminho: String, memoria: String): Boolean {
    if (!caminho.startsWith("$memoria/")) return false
    return Build.VERSION.SDK_INT < Build.VERSION_CODES.R ||
        !"$caminho/".startsWith("$memoria/Android/data/")
}
