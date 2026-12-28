package dev.noxxie.android.data

import dev.noxxie.api.*
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope

// O histórico de uma conversa: abre no final, na primeira não lida ou numa mensagem, carrega
// para os dois lados e avança a leitura com o que aparece na tela.

/** Um destino da rolagem. Cada pedido é novo, mesmo para o mesmo lugar. */
data class Landing(val target: Target, val animated: Boolean = false, val id: String = UUID.randomUUID().toString()) {
    sealed interface Target {
        data object End : Target
        data object Unread : Target
        data class Message(val id: String) : Target
    }
}

/** Quantas mensagens ao vivo guardar enquanto a lista não chega ao final. */
private const val MAX_LATE = 200

val ChatMessage.sequence get() = id.toLongOrNull() ?: 0
private val ChatLog.sent get() = items.filter { it.delivery == Delivery.SENT }.map { it.message }
/** As que estão na tela: com histórico por carregar abaixo, as que ainda não foram enviadas esperam. */
val ChatLog.shown get() = if (hasNewer) items.filter { it.delivery == Delivery.SENT } else items
val ChatLog.unreadStartsAbove get() = batch?.startsAbove(sent.firstOrNull()?.sequence, hasMore) == true
/** A primeira não lida, se já está carregada: a linha "Novas mensagens" fica nela. */
fun ChatLog.firstUnread(me: String?): ChatMessage? {
    val from = batch?.from ?: return null
    if (unreadStartsAbove) return null
    return items.firstOrNull { it.delivery == Delivery.SENT && it.message.sequence > from && it.message.author.id != me }?.message
}

private fun Store.change(channelId: String, change: (ChatLog) -> ChatLog) { chats[channelId]?.let { chats[channelId] = change(it) } }

fun Store.land(channelId: String, target: Landing.Target, animated: Boolean = false) =
    change(channelId) { it.copy(landing = Landing(target, animated)) }

/** Com a conversa na tela e no final: o que chega é visto na hora. */
fun Store.following(channelId: String) =
    openChannel == channelId && atEnd && chats[channelId]?.let { it.loaded && !it.hasNewer } == true

/** Abre na mensagem [focus], na primeira não lida ou no final. */
suspend fun Store.openChat(channelId: String, focus: String? = null) {
    val log = chats[channelId] ?: ChatLog().also { chats[channelId] = it }
    val batch = UnreadBatch.opening(unread[channelId])
    val at = focus?.toLongOrNull()
    try {
        when {
            at != null -> loadAround(channelId, at - 1, batch, Landing.Target.Message(focus))
            batch == null -> {
                change(channelId) { it.copy(batch = null) }
                // O que já estava na memória aparece logo, e a página mais nova confere o resto.
                if (log.loaded && !log.hasNewer) land(channelId, Landing.Target.End)
                loadLatest(channelId, land = !log.loaded || log.hasNewer)
            }
            // Tudo o que falta ler já chegou ao vivo.
            log.loaded && !log.hasNewer && !batch.startsAbove(log.sent.firstOrNull()?.sequence, log.hasMore) &&
                log.sent.count { it.sequence > batch.from && it.author.id != me?.id } >= batch.count ->
                chats[channelId] = log.copy(batch = batch, landing = Landing(Landing.Target.Unread))
            else -> loadAround(channelId, batch.from, batch, Landing.Target.Unread)
        }
    } catch (error: CancellationException) {
        throw error
    } catch (error: Exception) {
        // Sem conexão, vale o que já estava carregado.
        if (chats[channelId]?.loaded == true) land(channelId, Landing.Target.End)
        throw error
    }
}

/** Numera as cargas de cada conversa: só a mais recente troca a lista. */
private fun Store.startLoad(channelId: String): Int = ((chatLoads[channelId] ?: 0) + 1).also { chatLoads[channelId] = it }

/** Troca a lista por uma página de cada lado de [marker]. */
suspend fun Store.loadAround(channelId: String, marker: Long, batch: UnreadBatch?, target: Landing.Target) = coroutineScope {
    val load = startLoad(channelId)
    val before = async { api.messages(channelId, before = "${marker + 1}") }
    val after = async { api.messages(channelId, after = "$marker") }
    val (older, newer) = before.await() to after.await()
    val now = chats[channelId] ?: return@coroutineScope
    if (chatLoads[channelId] != load) return@coroutineScope
    val page = (older.messages + newer.messages).distinctBy { it.id }.sortedBy { it.sequence }
    chats[channelId] = now.with(page, emptyList(), older.hasMore, newer.hasMore).copy(batch = batch, landing = Landing(target))
}

/** A última página, emendada no que já havia quando não sobra buraco entre as duas. */
private suspend fun Store.loadLatest(channelId: String, land: Boolean) {
    val load = startLoad(channelId)
    val page = api.messages(channelId)
    val now = chats[channelId] ?: return
    if (chatLoads[channelId] != load) return
    chats[channelId] = now.withLatest(page).let { if (land) it.copy(landing = Landing(Landing.Target.End)) else it }
}

private fun ChatLog.withLatest(page: MessagePage): ChatLog {
    val fresh = page.messages.map { it.id }.toSet()
    val oldest = page.messages.firstOrNull()?.sequence ?: 0
    val before = if (sent.any { it.id in fresh }) sent.filter { it.sequence < oldest } else emptyList()
    return with(page.messages, before, if (before.isEmpty()) page.hasMore else hasMore, false)
}

/** Com a lista até o final, entra também o que chegou ao vivo durante a carga. */
private fun ChatLog.with(page: List<ChatMessage>, before: List<ChatMessage>, hasMore: Boolean, hasNewer: Boolean): ChatLog {
    val last = page.lastOrNull()?.sequence ?: 0
    val live = if (hasNewer) emptyList() else (sent + late).filter { it.sequence > last }.distinctBy { it.id }.sortedBy { it.sequence }
    val all = before + page + live
    val here = all.map { it.clientId }.toSet()
    return copy(
        items = all.map { ChatItem(it) } + items.filter { it.delivery != Delivery.SENT && it.message.clientId !in here },
        hasMore = hasMore, hasNewer = hasNewer, loaded = true, late = if (hasNewer) late else emptyList(),
        counted = maxOf(counted, all.lastOrNull()?.sequence ?: 0),
    )
}

/** A página seguinte, quando a conversa abriu no meio do histórico. Devolve quantas entraram. */
suspend fun Store.loadNewer(channelId: String): Int {
    val last = chats[channelId]?.takeIf { it.hasNewer }?.sent?.lastOrNull() ?: return 0
    val page = api.messages(channelId, after = last.id)
    val now = chats[channelId]?.takeIf { it.hasNewer && it.sent.lastOrNull()?.id == last.id } ?: return 0
    val next = now.with(now.sent + page.messages, emptyList(), now.hasMore, page.hasMore)
    chats[channelId] = next
    return next.shown.size - now.shown.size
}

/** Depois de reconectar: junta o que chegou enquanto a conexão estava fora. */
suspend fun Store.catchUp(channelId: String) {
    if (chats[channelId]?.loaded != true) return
    val load = chatLoads[channelId]
    val page = api.messages(channelId)
    val now = chats[channelId]?.takeIf { !it.hasNewer } ?: return
    if (chatLoads[channelId] != load) return
    val last = now.sent.lastOrNull()?.sequence
    if (last != null && page.hasMore && page.messages.first().sequence > last) {
        // Chegou mais de uma página: o que falta no meio carrega ao rolar.
        val state = api.reads().firstOrNull { it.channelId == channelId }
        change(channelId) { it.copy(hasNewer = true, batch = UnreadBatch.opening(state) ?: it.batch, counted = maxOf(it.counted, page.messages.last().sequence)) }
        return
    }
    val follow = following(channelId)
    val fresh = page.messages.filter { it.sequence > now.counted && it.author.id != me?.id }.map { it.sequence }
    chats[channelId] = now.withLatest(page).copy(
        batch = UnreadBatch.adding(now.batch, fresh, follow), follow = if (follow && fresh.isNotEmpty()) now.follow + 1 else now.follow,
    )
}

/** Uma mensagem ao vivo entra na lista, ou espera a lista chegar até ela. */
fun Store.append(message: ChatMessage) = change(message.channelId) { log ->
    val follow = following(message.channelId)
    val mine = message.author.id == me?.id
    val batch = if (mine || message.sequence <= log.counted) log.batch else UnreadBatch.adding(log.batch, listOf(message.sequence), follow)
    val counted = maxOf(log.counted, message.sequence)
    when {
        log.items.any { it.message.id == message.id } -> log
        log.hasNewer || !log.loaded -> log.waiting(message).copy(batch = batch, counted = counted)
        else -> log.copy(
            items = log.items.filter { it.message.clientId != message.clientId } + ChatItem(message),
            batch = batch, counted = counted, follow = if (follow) log.follow + 1 else log.follow,
        )
    }
}

private fun ChatLog.waiting(message: ChatMessage) = copy(
    items = items.filter { it.message.clientId != message.clientId }, late = (late.filter { it.id != message.id } + message).takeLast(MAX_LATE),
)

/** Enviada com histórico por carregar abaixo: na lista, ela esconderia o buraco. */
fun Store.keepSent(message: ChatMessage): Boolean {
    if (chats[message.channelId]?.hasNewer != true) return false
    change(message.channelId) { it.waiting(message) }
    return true
}

/** A pessoa viu até [upTo], com a conversa na tela. */
fun Store.seen(channelId: String, upTo: Long) {
    if (channelId != openChannel || !foreground) return
    val log = chats[channelId] ?: return
    read(channelId, upTo, log.sent.filter { it.author.id != me?.id }.map { it.sequence }, !log.hasNewer)
}

private fun Store.read(channelId: String, upTo: Long, others: List<Long>, complete: Boolean) {
    val state = unread[channelId] ?: ReadState(channelId, channel(channelId)?.serverId, "0", 0)
    unread[channelId] = state.read(upTo, others, complete) ?: return
    reportRead(channelId)
}

/** Nada mais falta ler: a guia sai, a linha fica. */
fun Store.allSeen(channelId: String) {
    if (chats[channelId]?.batch?.seen == false) change(channelId) { it.copy(batch = it.batch?.copy(seen = true)) }
}

/** Chegou ao final da conversa. */
fun Store.reachedEnd(channelId: String) {
    val last = chats[channelId]?.takeIf { it.loaded && !it.hasNewer }?.sent?.lastOrNull() ?: return
    if (channelId != openChannel || !foreground) return
    allSeen(channelId)
    seen(channelId, last.sequence)
}

/** "Ir para o final": mostra a mais recente e marca tudo como lido. */
suspend fun Store.goToEnd(channelId: String) {
    if (chats[channelId]?.hasNewer == true) loadLatest(channelId, land = true) else land(channelId, Landing.Target.End, animated = true)
    reachedEnd(channelId)
}

/** Vai até a primeira não lida, carregando a parte do histórico em que ela está. */
suspend fun Store.goToUnread(channelId: String) {
    val log = chats[channelId] ?: return
    val batch = log.batch ?: return
    if (log.firstUnread(me?.id) != null) land(channelId, Landing.Target.Unread, animated = true)
    else loadAround(channelId, batch.from, batch, Landing.Target.Unread)
}

/** Vai até uma mensagem da conversa (resposta citada, fixada ou busca). */
suspend fun Store.goToMessage(channelId: String, id: String) {
    val log = chats[channelId] ?: return
    if (log.items.any { it.message.id == id }) land(channelId, Landing.Target.Message(id), animated = true)
    else loadAround(channelId, (id.toLongOrNull() ?: return) - 1, log.batch, Landing.Target.Message(id))
}

/** "Marcar lida": some a guia e a pessoa continua onde está. */
suspend fun Store.markAllRead(channelId: String) {
    val log = chats[channelId] ?: return
    val newest = if (log.hasNewer) api.messages(channelId, limit = 1).messages.lastOrNull() else log.sent.lastOrNull()
    newest ?: return
    allSeen(channelId)
    read(channelId, newest.sequence, emptyList(), true)
    notify("Marcadas como lidas.")
}
