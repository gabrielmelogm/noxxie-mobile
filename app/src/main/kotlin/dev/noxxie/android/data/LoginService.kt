package dev.noxxie.android.data

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import dev.noxxie.android.MainActivity
import dev.noxxie.android.R

/**
 * Mantém o app vivo enquanto a pessoa entra pelo navegador. Sem isso o Android pode congelar
 * ou encerrar o app, e ninguém responde quando o navegador volta para 127.0.0.1.
 */
class LoginService : Service() {
    override fun onBind(intent: Intent?) = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        getSystemService(NotificationManager::class.java)
            .createNotificationChannel(NotificationChannel("login", "Login em andamento", NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(this, 2, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val notification = NotificationCompat.Builder(this, "login")
            .setSmallIcon(R.drawable.ic_mono)
            .setContentTitle("Entrando no noxxie")
            .setContentText("Conclua o login no navegador.")
            .setContentIntent(open)
            .build()
        val type = if (Build.VERSION.SDK_INT >= 34) ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE else 0
        ServiceCompat.startForeground(this, 2, notification, type)
        return START_NOT_STICKY
    }

    /** O Android dá cerca de 3 minutos a este tipo de serviço. */
    override fun onTimeout(startId: Int) = stopSelf()

    companion object {
        fun start(context: Context) =
            ContextCompat.startForegroundService(context, Intent(context, LoginService::class.java))
        fun stop(context: Context) { context.stopService(Intent(context, LoginService::class.java)) }
    }
}
