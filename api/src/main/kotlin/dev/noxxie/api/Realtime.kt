package dev.noxxie.api

import kotlin.math.min
import kotlin.random.Random
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener

enum class RealtimeStatus { OFFLINE, CONNECTING, CONNECTED, RECONNECTING }

/**
 * Conexão com `/realtime`, com o mesmo comportamento do `realtime.ts` do desktop.
 *
 * Chame [run] numa corrotina: ele conecta, reconecta e só termina quando é cancelado ou a
 * sessão expira. Ao receber [RealtimeEvent.Ready], recarregue os dados da conta (DMs,
 * amigos, lidas); ao receber [RealtimeEvent.ServerSnapshot], os do servidor aberto. Assim
 * nada se perde entre a resposta HTTP e os eventos ao vivo.
 */
class Realtime(private val api: NoxxieApi) {
    private class Resume(val peerId: String, val proof: String)

    private sealed interface Frame {
        data object Open : Frame
        class Text(val text: String) : Frame
        class Closed(val code: Int?) : Frame
    }

    private val http = api.http.newBuilder().pingInterval(PING_SECONDS, java.util.concurrent.TimeUnit.SECONDS).build()
    private val _status = MutableStateFlow(RealtimeStatus.OFFLINE)
    private val _events = MutableSharedFlow<RealtimeEvent>(extraBufferCapacity = 256)
    @Volatile private var socket: WebSocket? = null
    @Volatile private var watching: String? = null
    private var resume: Resume? = null
    private var attempts = 0

    val status: StateFlow<RealtimeStatus> = _status.asStateFlow()
    /** Sem replay: comece a coletar antes de chamar [run]. */
    val events: SharedFlow<RealtimeEvent> = _events.asSharedFlow()

    /** Servidor na tela; é reenviado a cada reconexão. */
    fun watch(serverId: String?) {
        watching = serverId
        send(RealtimeCommand.WatchServer(serverId))
    }

    /** `false` quando não há conexão; o comando não fica guardado. */
    fun send(command: RealtimeCommand): Boolean =
        socket?.send(NoxxieJson.encodeToString(RealtimeCommand.serializer(), command)) ?: false

    suspend fun run() {
        attempts = 0
        try {
            while (true) {
                val token = api.token ?: return
                _status.value = if (attempts == 0) RealtimeStatus.CONNECTING else RealtimeStatus.RECONNECTING
                val code = connection(token) ?: return
                _status.value = RealtimeStatus.RECONNECTING
                delay(backoff(code))
            }
        } finally {
            resume = null
            _status.value = RealtimeStatus.OFFLINE
        }
    }

    /** Devolve o código de fechamento (0 se a rede caiu), ou null se a sessão expirou. */
    private suspend fun connection(token: String): Int? {
        val frames = Channel<Frame>(Channel.UNLIMITED)
        val current = http.newWebSocket(Request.Builder().url(api.realtimeUrl).build(), listener(frames))
        try {
            for (frame in frames) when (frame) {
                is Frame.Open -> current.send(authenticate(token))
                is Frame.Closed -> return frame.code ?: 0
                is Frame.Text -> {
                    val event = try {
                        decodeEvent(frame.text)
                    } catch (error: CancellationException) {
                        throw error
                    } catch (_: Exception) {
                        return 0
                    }
                    if (event is RealtimeEvent.SessionExpired) {
                        api.expired(token)
                        _events.emit(event)
                        return null
                    }
                    if (event is RealtimeEvent.Ready) {
                        attempts = 0
                        resume = event.resume?.let { Resume(event.peerId, it) }
                        socket = current
                        _status.value = RealtimeStatus.CONNECTED
                        send(RealtimeCommand.WatchServer(watching))
                    }
                    _events.emit(event)
                }
            }
            return 0
        } finally {
            socket = null
            // Fecha direito para a API tirar a pessoa do "online" na hora.
            if (!current.close(1000, null)) current.cancel()
        }
    }

    // O token vai na primeira mensagem, nunca na URL; a API espera por ele até 5 s.
    private fun authenticate(token: String) = buildJsonObject {
        put("type", "authenticate")
        put("token", token)
        resume?.let {
            putJsonObject("resume") {
                put("peerId", it.peerId)
                put("proof", it.proof)
            }
        }
    }.toString()

    private fun backoff(code: Int): Duration =
        // Deploy: a API nova já responde. Volta logo, espalhando os apps por um segundo.
        if (code == SERVICE_RESTART) Random.nextLong(1_000).milliseconds
        else min(10_000L, 500L shl min(attempts++, 5)).milliseconds

    private fun listener(frames: Channel<Frame>) = object : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) { frames.trySend(Frame.Open) }
        override fun onMessage(webSocket: WebSocket, text: String) { frames.trySend(Frame.Text(text)) }
        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) { frames.trySend(Frame.Closed(code)) }
        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            frames.trySend(Frame.Closed(null))
        }
    }

    private companion object {
        const val SERVICE_RESTART = 1012
        /** Percebe conexões mortas; os pings da API o OkHttp já responde sozinho. */
        const val PING_SECONDS = 20L
    }
}
