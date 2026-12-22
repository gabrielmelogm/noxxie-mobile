package dev.noxxie.android.data

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person
import androidx.core.app.RemoteInput
import androidx.core.content.ContextCompat
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import dev.noxxie.android.MainActivity
import dev.noxxie.android.NoxxieApplication
import dev.noxxie.android.R
import dev.noxxie.android.RingActivity
import dev.noxxie.api.NewMessage
import dev.noxxie.api.NoxxieApi
import dev.noxxie.api.PushClient
import dev.noxxie.api.User
import java.util.UUID
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull

private val Context.store get() = (applicationContext as NoxxieApplication).store

/** Avisos que chegam pelo Firebase com o app fechado ou em segundo plano. */
class PushService : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) = Push.receive(this, message.data)
    override fun onNewToken(token: String) = store.pushTokenChanged()
}

object Push {
    const val CHANNEL = "channelId"
    const val SERVER = "serverId"
    const val RING = "ring"
    const val ANSWER = "answer"
    private const val RING_ID = 2
    private const val MESSAGE_ID = 3
    private const val ARRIVAL_ID = 4
    private const val REPLY = "reply"
    private const val KEEP = 8

    /** Inscreve este aparelho na instância atual; `false` quando ela não tem notificações. */
    suspend fun register(context: Context, api: NoxxieApi): Boolean {
        val client = api.pushConfig() ?: return false
        val options = options(client)
        FirebaseApp.getApps(context).firstOrNull { it.name == FirebaseApp.DEFAULT_APP_NAME && it.options != options }?.delete()
        start(context, client)
        val token = suspendCancellableCoroutine { next ->
            FirebaseMessaging.getInstance().token
                .addOnSuccessListener { next.resume(it) }
                .addOnFailureListener { next.resumeWithException(it) }
        }
        api.registerPush(token)
        context.store.prefs.push = PushRegistration(client, token)
        return true
    }

    /** O Firebase precisa estar de pé antes de um aviso acordar o app. */
    fun start(context: Context, client: PushClient) {
        if (FirebaseApp.getApps(context).none { it.name == FirebaseApp.DEFAULT_APP_NAME }) FirebaseApp.initializeApp(context, options(client))
    }

    private fun options(client: PushClient) = FirebaseOptions.Builder()
        .setProjectId(client.projectId).setApplicationId(client.appId).setApiKey(client.apiKey).setGcmSenderId(client.senderId).build()

    fun receive(context: Context, data: Map<String, String>) {
        val store = context.store
        if (!store.signedIn) return
        when (data["type"]) {
            "voice.ring.ended" -> { store.ringEnded(data["ringId"]); cancelRing(context, data["ringId"]) }
            // Com o app na tela, quem avisa é a conexão em tempo real.
            "message.created" -> if (!store.foreground) message(context, data)
            "voice.ring" -> if (!store.foreground) ring(context, data)
            "voice.member.joined" -> if (!store.foreground && store.prefs.voiceJoinNotice) arrival(context, data)
        }
    }

    private fun allowed(context: Context) = Build.VERSION.SDK_INT < 33 ||
        ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    fun createChannels(context: Context) {
        val ringtone = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
        val sound = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE).build()
        context.getSystemService(NotificationManager::class.java).createNotificationChannels(
            listOf(
                NotificationChannel("messages", "Mensagens", NotificationManager.IMPORTANCE_HIGH),
                NotificationChannel("rings", "Chamadas recebidas", NotificationManager.IMPORTANCE_HIGH).apply {
                    setSound(ringtone, sound); enableVibration(true); vibrationPattern = longArrayOf(0, 800, 800)
                },
                NotificationChannel("arrivals", "Entradas em salas de voz", NotificationManager.IMPORTANCE_DEFAULT),
            ),
        )
    }

    private fun builder(context: Context, channel: String) = NotificationCompat.Builder(context, channel)
        .setSmallIcon(R.drawable.ic_mono).setAutoCancel(true)

    @Suppress("MissingPermission") // Conferida em [allowed].
    private fun post(context: Context, tag: String?, id: Int, builder: NotificationCompat.Builder, insistent: Boolean = false) {
        if (!allowed(context)) return
        val notification = builder.build()
        if (insistent) notification.flags = notification.flags or android.app.Notification.FLAG_INSISTENT
        NotificationManagerCompat.from(context).notify(tag, id, notification)
    }

    private fun open(context: Context, tag: String, extras: Intent.() -> Unit): PendingIntent = PendingIntent.getActivity(
        context, tag.hashCode(), Intent(context, MainActivity::class.java).setAction(tag).apply(extras),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun person(id: String, name: String) = Person.Builder().setKey(id).setName(name).build()

    // ---- Mensagens: uma notificação por conversa ----

    private fun message(context: Context, data: Map<String, String>) {
        val channel = data[CHANNEL] ?: return
        val author = person(data["authorId"] ?: return, data["authorName"] ?: return)
        val text = data["text"].orEmpty().ifEmpty { if ((data["attachments"]?.toIntOrNull() ?: 0) > 1) "Enviou arquivos" else "Enviou um arquivo" }
        val title = data["channelName"]?.let { "#$it · ${data["serverName"]}" }
        conversation(context, channel, data[SERVER], title, NotificationCompat.MessagingStyle.Message(text, System.currentTimeMillis(), author), false)
    }

    private fun conversation(
        context: Context, channel: String, server: String?, title: String?, message: NotificationCompat.MessagingStyle.Message, quiet: Boolean,
    ) {
        val shown = NotificationManagerCompat.from(context).activeNotifications.firstOrNull { it.tag == channel && it.id == MESSAGE_ID }
        val old = shown?.let { NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(it.notification) }
        val style = NotificationCompat.MessagingStyle(person("me", "Você"))
            .setConversationTitle(title ?: old?.conversationTitle).also { it.isGroupConversation = (title ?: old?.conversationTitle) != null }
        (old?.messages.orEmpty() + message).takeLast(KEEP).forEach(style::addMessage)
        val reply = PendingIntent.getBroadcast(
            context, channel.hashCode(),
            Intent(context, PushActions::class.java).setAction("$REPLY:$channel").putExtra(CHANNEL, channel).putExtra(SERVER, server),
            PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0),
        )
        val action = NotificationCompat.Action.Builder(R.drawable.ic_mono, "Responder", reply)
            .addRemoteInput(RemoteInput.Builder(REPLY).setLabel("Mensagem").build())
            .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_REPLY).setShowsUserInterface(false).build()
        post(
            context, channel, MESSAGE_ID,
            builder(context, "messages").setStyle(style).setCategory(NotificationCompat.CATEGORY_MESSAGE).setOnlyAlertOnce(quiet)
                .setContentIntent(open(context, channel) { putExtra(CHANNEL, channel).putExtra(SERVER, server) }).addAction(action),
        )
    }

    /** A conversa foi aberta: os avisos dela não servem mais. */
    fun read(context: Context, channel: String) = NotificationManagerCompat.from(context).cancel(channel, MESSAGE_ID)

    fun clear(context: Context) = NotificationManagerCompat.from(context).run {
        activeNotifications.filter { it.id in RING_ID..ARRIVAL_ID }.forEach { cancel(it.tag, it.id) }
    }

    suspend fun reply(context: Context, intent: Intent) {
        val channel = intent.getStringExtra(CHANNEL) ?: return
        val text = RemoteInput.getResultsFromIntent(intent)?.getCharSequence(REPLY)?.toString()?.trim().orEmpty()
        val sent = text.isNotEmpty() && withTimeoutOrNull(8_000) {
            runCatching { context.store.api.sendMessage(channel, NewMessage(UUID.randomUUID().toString(), text)) }.isSuccess
        } == true
        // Sem publicar de novo, o campo de resposta ficaria girando.
        val shown = if (sent) text else "Não foi possível enviar: $text"
        conversation(context, channel, intent.getStringExtra(SERVER), null, NotificationCompat.MessagingStyle.Message(shown, System.currentTimeMillis(), null as Person?), true)
    }

    // ---- Salas e chamadas ----

    private fun arrival(context: Context, data: Map<String, String>) {
        val server = data[SERVER] ?: return
        val tag = data[CHANNEL] ?: return
        post(
            context, tag, ARRIVAL_ID,
            builder(context, "arrivals").setContentTitle("${data["userName"]} entrou em ${data["channelName"]}").setContentText(data["serverName"])
                .setContentIntent(open(context, "server:$server") { putExtra(SERVER, server) }),
        )
    }

    private fun ring(context: Context, data: Map<String, String>) {
        val ring = Ring(
            User(data["callerId"] ?: return, data["callerName"] ?: return),
            data[SERVER] ?: return, data["serverName"].orEmpty(), data[CHANNEL] ?: return, data["channelName"].orEmpty(),
            data["ringId"], data["expiresAt"]?.toLongOrNull(),
        )
        val left = ring.left()
        if (left <= 0) return
        val store = context.store
        val extras = ring.bundle()
        val answer = open(context, "$ANSWER:${ring.id}") { putExtra(RING, extras).putExtra(ANSWER, true) }
        val decline = PendingIntent.getBroadcast(
            context, RING_ID, Intent(context, PushActions::class.java).setAction("decline:${ring.id}").putExtra(RING, extras),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val screen = PendingIntent.getActivity(
            context, RING_ID, Intent(context, RingActivity::class.java).setAction("ring:${ring.id}").putExtra(RING, extras),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        store.ringing(ring)
        post(
            context, ring.id, RING_ID,
            builder(context, "rings").setAutoCancel(false).setOngoing(true).setTimeoutAfter(left)
                .setCategory(NotificationCompat.CATEGORY_CALL).setPriority(NotificationCompat.PRIORITY_MAX)
                .setContentText("${ring.channelName} · ${ring.serverName}")
                .setStyle(NotificationCompat.CallStyle.forIncomingCall(person(ring.caller.id, ring.caller.name), decline, answer))
                .setContentIntent(screen).setFullScreenIntent(screen, true),
            insistent = true,
        )
    }

    /** Desde o Android 14 a pessoa (ou a loja) pode negar a tela cheia; a chamada ainda toca, como aviso no topo. */
    fun canFillScreen(context: Context) =
        Build.VERSION.SDK_INT < 34 || context.getSystemService(android.app.NotificationManager::class.java).canUseFullScreenIntent()

    fun cancelRing(context: Context, id: String?) = NotificationManagerCompat.from(context).cancel(id, RING_ID)
}

/** Botões das notificações que não abrem o app. */
class PushActions : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        context.store.act {
            try {
                val ring = intent.getBundleExtra(Push.RING)?.let(::ringOf)
                if (ring != null) context.store.declineFromOutside(ring) else Push.reply(context, intent)
            } finally {
                pending.finish()
            }
        }
    }
}
