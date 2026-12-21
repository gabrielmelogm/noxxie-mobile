package dev.noxxie.android.data

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import dev.noxxie.android.MainActivity
import dev.noxxie.android.NoxxieApplication
import dev.noxxie.android.R

/** Mantém a chamada viva com o app em segundo plano, com a notificação de ligação do sistema. */
class CallService : Service() {
    override fun onBind(intent: Intent?) = null
    override fun onCreate() { super.onCreate(); running = this }
    override fun onDestroy() { running = null; super.onDestroy() }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val call = (application as NoxxieApplication).store.call
        if (intent?.action == HANG_UP) { call.leave(); stopSelf(); return START_NOT_STICKY }
        val types = if (Build.VERSION.SDK_INT < 30) 0 else
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or
                if (intent?.getBooleanExtra(CAMERA, false) == true) ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA else 0
        ServiceCompat.startForeground(this, 1, notification(call.room?.name ?: "Chamada"), types)
        if (call.room == null) stopSelf()
        return START_NOT_STICKY
    }

    private fun notification(room: String): Notification {
        getSystemService(NotificationManager::class.java)
            .createNotificationChannel(NotificationChannel("call", "Chamada em andamento", NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val hangUp = PendingIntent.getService(this, 1, Intent(this, CallService::class.java).setAction(HANG_UP), PendingIntent.FLAG_IMMUTABLE)
        return NotificationCompat.Builder(this, "call")
            .setSmallIcon(R.drawable.ic_mono)
            .setContentIntent(open)
            .setOngoing(true)
            .setUsesChronometer(true)
            .setStyle(NotificationCompat.CallStyle.forOngoingCall(Person.Builder().setName(room).build(), hangUp))
            .build()
    }

    companion object {
        private const val HANG_UP = "hang-up"
        private const val CAMERA = "camera"
        fun start(context: Context, camera: Boolean) =
            ContextCompat.startForegroundService(context, Intent(context, CallService::class.java).putExtra(CAMERA, camera))
        private var running: CallService? = null
        /** Se ainda está iniciando, o próprio serviço vê que a chamada acabou e para. */
        fun stop() { running?.stopSelf() }
    }
}
