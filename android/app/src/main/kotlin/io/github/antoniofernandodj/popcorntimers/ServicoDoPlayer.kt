package io.github.antoniofernandodj.popcorntimers

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.IBinder
import android.util.Log

private const val CANAL = "player"
private const val TAG = "popcorn_time_rs"

/**
 * Mantém o app vivo enquanto o VLC toca: é ele quem baixa e serve o vídeo, e
 * sem isto o Android o congela em segundo plano.
 */
class ServicoDoPlayer : Service() {
    override fun onBind(pedido: Intent?): IBinder? = null

    override fun onStartCommand(pedido: Intent?, sinais: Int, id: Int): Int {
        getSystemService(NotificationManager::class.java)
            .createNotificationChannel(
                NotificationChannel(
                    CANAL,
                    getString(R.string.canal_do_player),
                    NotificationManager.IMPORTANCE_LOW,
                ),
            )
        val aviso = Notification.Builder(this, CANAL)
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle(getString(R.string.enviando_ao_vlc))
            .build()
        try {
            startForeground(1, aviso)
        } catch (e: IllegalStateException) {
            Log.w(TAG, "o vídeo pode parar em segundo plano", e)
        }
        return START_NOT_STICKY
    }

    companion object {
        /**
         * Com o app na tela. Não é o `startForegroundService`: ele derruba o
         * app se o serviço parar antes de aparecer, como quando não há VLC.
         */
        fun iniciar(contexto: Context) {
            try {
                contexto.startService(
                    Intent(contexto, ServicoDoPlayer::class.java),
                )
            } catch (e: IllegalStateException) {
                Log.w(TAG, "o vídeo pode parar em segundo plano", e)
            }
        }

        fun parar(contexto: Context) {
            contexto.stopService(Intent(contexto, ServicoDoPlayer::class.java))
        }
    }
}
