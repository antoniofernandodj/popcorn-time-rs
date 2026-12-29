package io.github.antoniofernandodj.popcorntimers

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.IBinder
import android.os.PowerManager
import android.util.Log

private const val CANAL = "fundo"
private const val AVISO = 1
private const val TAG = "popcorn_time_rs"

/**
 * Mantém o app vivo fora da tela enquanto algo baixa ou o VLC toca o que ele
 * serve. Sem isto o Android o congela em segundos. Tudo aqui roda na thread
 * principal.
 */
class ServicoDeFundo : Service() {
    private lateinit var acordado: PowerManager.WakeLock

    override fun onBind(pedido: Intent?): IBinder? = null

    override fun onCreate() {
        acordado = getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "popcorn:download")
        acordado.setReferenceCounted(false)
        getSystemService(NotificationManager::class.java)
            .createNotificationChannel(
                NotificationChannel(
                    CANAL,
                    getString(R.string.canal_de_fundo),
                    NotificationManager.IMPORTANCE_LOW,
                ),
            )
    }

    override fun onStartCommand(pedido: Intent?, sinais: Int, id: Int): Int {
        try {
            startForeground(AVISO, aviso())
            vivo = this
            mostrar()
        } catch (e: IllegalStateException) {
            // O app já saiu da tela. A próxima mudança tenta de novo.
            Log.w(TAG, "sem serviço de fundo", e)
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        if (vivo === this) vivo = null
        acordado.release()
    }

    private fun mostrar() {
        // Tocando, quem segura a tela acesa é o VLC.
        if (downloads > 0) acordado.acquire() else acordado.release()
        getSystemService(NotificationManager::class.java)
            .notify(AVISO, aviso())
    }

    private fun aviso(): Notification {
        val aviso = Notification.Builder(this, CANAL)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
        if (downloads == 0) {
            return aviso
                .setSmallIcon(android.R.drawable.ic_media_play)
                .setContentTitle(getString(R.string.enviando_ao_vlc))
                .build()
        }
        aviso.setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(
                if (downloads == 1) {
                    getString(R.string.baixando_um, nome)
                } else {
                    getString(R.string.baixando_varios, downloads)
                },
            )
            .setContentText("$porcento%")
            .setProgress(100, porcento, false)
        // Abrir o app fecha o VLC, e a posição do vídeo se perde.
        if (!tocando) aviso.setContentIntent(abrirApp())
        return aviso.build()
    }

    private fun abrirApp() = PendingIntent.getActivity(
        this,
        0,
        Intent(this, MainActivity::class.java),
        PendingIntent.FLAG_IMMUTABLE,
    )

    companion object {
        private var vivo: ServicoDeFundo? = null
        private var tocando = false
        private var downloads = 0
        private var porcento = 0
        private var nome = ""

        fun tocando(contexto: Context, sim: Boolean) {
            tocando = sim
            atualizar(contexto)
        }

        fun baixando(contexto: Context, n: Int, feito: Int, qual: String) {
            downloads = n
            porcento = feito
            nome = qual
            atualizar(contexto)
        }

        /**
         * O Android só deixa começar com o app na tela. Não é o
         * `startForegroundService`: ele derruba o app se o serviço parar antes
         * de aparecer, como quando não há VLC.
         */
        fun atualizar(contexto: Context) {
            val servico = Intent(contexto, ServicoDeFundo::class.java)
            val atual = vivo
            if (!tocando && downloads == 0) {
                // O `onDestroy` vem depois: até lá, este já não serve.
                vivo = null
                contexto.stopService(servico)
            } else if (atual != null) {
                atual.mostrar()
            } else {
                try {
                    contexto.startService(servico)
                } catch (e: IllegalStateException) {
                    Log.w(TAG, "sem serviço de fundo", e)
                }
            }
        }
    }
}
