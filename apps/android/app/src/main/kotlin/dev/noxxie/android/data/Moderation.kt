package dev.noxxie.android.data

import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import dev.noxxie.api.*
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Uma mensagem ([message] é a local) ou edição que o filtro do servidor recusou. */
data class RefusedText(val message: ChatMessage, val match: FilterMatch, val edit: Boolean, val linkPreview: Boolean = true)

/** Moderação dos servidores: os castigos da própria pessoa e, para quem pode dar, os de cada servidor. */
class Moderation(private val store: Store, private val scope: CoroutineScope) {
    private val own = mutableStateMapOf<String, OwnTimeout>()
    val timeouts = mutableStateMapOf<String, ServerTimeouts>()
    /** Anda quando um texto de "faltam…" muda ou um castigo acaba. */
    var now: Instant by mutableStateOf(Instant.now()); private set
    /** À espera de voltar ao campo de mensagem. */
    var refused by mutableStateOf<RefusedText?>(null)
    private var clock: Job? = null

    fun reset() { clock?.cancel(); own.clear(); timeouts.clear(); refused = null }

    // ---- Consultas ----

    /** Meu castigo no servidor, enquanto dura. */
    fun mine(serverId: String?) = serverId?.let(own::get)?.takeIf { Timeouts.active(it.expiresAt, now) }
    fun active(serverId: String) = timeouts[serverId]?.active.orEmpty().filter { Timeouts.active(it.expiresAt, now) }
    /** O castigo de alguém, para quem pode dar castigo ali. */
    fun of(userId: String, serverId: String?) = serverId?.let { id -> active(id).firstOrNull { it.user.id == userId } }
    /** O filtro é só do dono, seja qual for o cargo. */
    fun canFilter(serverId: String) = store.me?.id?.let { it == store.server(serverId)?.ownerId } == true
    fun canGive(serverId: String) = store.can(serverId, Permission.TIMEOUT_MEMBERS)

    /** O cargo mais alto da pessoa, ou null só com o @everyone. */
    fun topRole(serverId: String, member: ServerMember?) = store.roles[serverId].orEmpty().filter { !it.everyone && it.id in member?.roles.orEmpty() }.maxByOrNull { it.position }

    /** Por que a hierarquia impede de castigar [member]; null quando dá. */
    fun blocked(serverId: String, member: ServerMember): String? {
        val name = member.user.name
        val me = store.me?.id
        if (member.owner) return "$name é dono do servidor."
        if (store.server(serverId)?.ownerId == me) return null
        val mine = topRole(serverId, store.members[serverId]?.firstOrNull { it.user.id == me })?.position ?: 0
        val other = topRole(serverId, member)
        return when {
            (other?.position ?: 0) < mine -> null
            other == null -> "$name tem o mesmo nível que você."
            other.position > mine -> "$name tem um cargo acima do seu."
            else -> "$name tem o mesmo cargo que você (${other.name})."
        }
    }

    // ---- Carregar ----

    /** Falha em silêncio: servidor antigo não tem as rotas. */
    private suspend fun quietly(what: String, block: suspend () -> Unit) {
        try { block() }
        catch (error: CancellationException) { throw error }
        catch (error: Exception) { Log.w("noxxie", "$what não carregados", error) }
    }

    suspend fun loadOwn() = quietly("Castigos") {
        val api = store.api
        val all = api.ownTimeouts()
        if (api !== store.api) return@quietly
        own.clear()
        all.forEach { own[it.serverId] = it }
        tick()
    }

    suspend fun load(serverId: String) = quietly("Castigos do servidor") {
        if (!canGive(serverId)) { timeouts.remove(serverId); return@quietly }
        val api = store.api
        val all = api.timeouts(serverId)
        if (api !== store.api) return@quietly
        timeouts[serverId] = all
        tick()
    }

    // ---- Ações ----

    suspend fun give(serverId: String, user: User, seconds: Int, reason: String) {
        val given = store.api.giveTimeout(serverId, user.id, seconds, reason)
        load(serverId)
        store.notify("${user.name} está de castigo até ${Timeouts.until(given.expiresAt)}. Avisamos a pessoa com o motivo.")
    }

    suspend fun end(serverId: String, user: User) {
        store.api.endTimeout(serverId, user.id)
        load(serverId)
        store.notify("Castigo de ${user.name} encerrado. Avisamos que a pessoa já pode falar de novo.")
    }

    /** De castigo, nem tenta entrar na sala: avisa e devolve true. */
    fun refusesVoice(channel: Channel): Boolean {
        val timeout = mine(channel.serverId) ?: return false
        store.notify("Você está de castigo neste servidor até ${Timeouts.until(timeout.expiresAt)} e não pode entrar nas salas de voz.")
        return true
    }

    /** A API recusou por causa de um castigo que o app ainda não conhecia. */
    fun timedOut() { scope.launch { loadOwn() } }

    // ---- Tempo real ----

    fun receive(event: RealtimeEvent) {
        when (event) {
            is RealtimeEvent.TimeoutUpdated -> {
                val timeout = event.timeout
                if (timeout != null) {
                    own[event.serverId] = timeout
                    store.notify("Você está de castigo em ${event.serverName} até ${Timeouts.until(timeout.expiresAt)}. Motivo: ${timeout.reason}")
                } else {
                    own.remove(event.serverId)
                    store.notify("Seu castigo em ${event.serverName} foi encerrado. Você já pode falar de novo.")
                }
                tick()
            }
            is RealtimeEvent.TimeoutsChanged -> scope.launch { load(event.serverId) }
            // Reconectou: o que mudou enquanto estava fora vem pela API.
            is RealtimeEvent.Ready -> scope.launch { loadOwn(); timeouts.keys.toList().forEach { load(it) } }
            is RealtimeEvent.ServerDeleted -> forget(event.serverId)
            is RealtimeEvent.ServerBanned -> forget(event.serverId)
            is RealtimeEvent.ServerLeft -> forget(event.serverId)
            else -> Unit
        }
    }

    private fun forget(serverId: String) { own.remove(serverId); timeouts.remove(serverId) }

    /**
     * Atualiza a hora e acorda na próxima mudança. Um castigo que acaba sozinho não tem evento:
     * a lista é lida de novo para ele ir para o histórico.
     */
    private fun tick() {
        now = Instant.now()
        val over = timeouts.filterValues { all -> all.active.any { !Timeouts.active(it.expiresAt, now) } }.keys.toList()
        val next = Timeouts.nextChange(own.values.map { it.expiresAt } + timeouts.values.flatMap { all -> all.active.map { it.expiresAt } }, now)
        clock?.cancel()
        if (next == null && over.isEmpty()) return
        clock = scope.launch {
            if (over.isNotEmpty()) launch { delay(1_500); over.forEach { load(it) } }
            if (next != null) { delay(next + 50); tick() }
        }
    }
}
