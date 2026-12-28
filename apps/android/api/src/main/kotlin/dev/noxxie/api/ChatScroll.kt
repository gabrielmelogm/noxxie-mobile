package dev.noxxie.api

// O que o chat decide enquanto a pessoa rola: onde abre, quando guia até a primeira não lida
// e quando oferece a volta ao final. São as mesmas regras do desktop (`lib/chatScroll.ts`) e
// do iPhone (`ChatScroll.swift`).

/** A guia aparece a partir desta quantidade; menos que isso é fácil de achar. */
const val GUIDE_FROM = 3
/** Teto da API: a partir dele a conta vira "100+". */
const val UNREAD_CAP = 100

/** Onde a primeira não lida está em relação à parte visível da lista. */
enum class Side { ABOVE, VISIBLE, BELOW }
enum class Guide { TOP, BOTTOM }

/** As não lidas até onde o chat guia. */
data class UnreadBatch(
    /** Elas vêm depois deste id. */
    val from: Long,
    val count: Int,
    /** A pessoa chegou ao final: a linha "Novas mensagens" fica, a guia sai. */
    val seen: Boolean = false,
) {
    /**
     * As mensagens carregadas começam depois das não lidas: a primeira delas está numa página
     * mais antiga e não há onde desenhar a linha.
     */
    fun startsAbove(firstLoaded: Long?, hasOlder: Boolean) = hasOlder && firstLoaded != null && firstLoaded > from

    /** [firstUnread]: a primeira não lida carregada. [visible]: ids na tela. */
    fun side(firstUnread: Long?, startsAbove: Boolean, visible: LongRange?): Side = when {
        visible == null || visible.isEmpty() -> Side.VISIBLE
        startsAbove -> Side.ABOVE
        firstUnread == null || firstUnread > visible.last -> Side.BELOW
        firstUnread < visible.first -> Side.ABOVE
        else -> Side.VISIBLE
    }

    /** No topo para as não lidas que ficaram acima, embaixo para as que chegaram. */
    fun guide(side: Side): Guide? = when {
        seen || count < GUIDE_FROM -> null
        side == Side.ABOVE -> Guide.TOP
        side == Side.BELOW -> Guide.BOTTOM
        else -> null
    }

    companion object {
        /** As não lidas de quando o chat abre. Sem elas (`null`), ele abre no final. */
        fun opening(state: ReadState?): UnreadBatch? {
            if (state == null || state.unread <= 0) return null
            // Conversa nunca lida: o marcador fica logo antes da primeira.
            val from = state.marker.takeIf { it > 0 } ?: state.firstUnreadId?.toLongOrNull()?.minus(1) ?: return null
            return UnreadBatch(from, state.unread)
        }

        /**
         * Depois que chegam mensagens de outras pessoas com o chat aberto. Quem está no final
         * ([following]) as vê chegar; para quem lê mais acima, elas somam às não lidas, ou
         * começam uma nova leva se tudo antes já tinha sido visto.
         */
        fun adding(batch: UnreadBatch?, ids: List<Long>, following: Boolean): UnreadBatch? = when {
            following || ids.isEmpty() -> batch
            batch != null && !batch.seen -> batch.copy(count = minOf(batch.count + ids.size, UNREAD_CAP))
            else -> UnreadBatch(ids.min() - 1, minOf(ids.size, UNREAD_CAP))
        }
    }
}

/** "Ir para o final" aparece a mais de uma tela da mensagem mais recente. */
fun awayFromEnd(distance: Int, screen: Int, hasNewer: Boolean) = hasNewer || distance > screen

val ReadState.marker get() = lastReadId.toLongOrNull() ?: 0

/**
 * A pessoa viu até [id]. [others]: as mensagens carregadas de outras pessoas, em ordem.
 * [complete]: elas vão até a mais recente. `null` se nada mudou.
 */
fun ReadState.read(id: Long, others: List<Long>, complete: Boolean): ReadState? {
    val left = others.filter { it > id }
    if (id <= marker && !(id == marker && complete && left.isEmpty() && unread > 0)) return null
    return copy(
        lastReadId = id.toString(),
        // Com histórico por carregar, desconta o que foi visto; a resposta da API acerta a conta.
        unread = if (complete) minOf(left.size, UNREAD_CAP) else maxOf(left.size, unread - others.count { it > marker && it <= id }, 0),
        firstUnreadId = left.firstOrNull()?.toString(),
    )
}

/** Chegou uma mensagem que a pessoa não está vendo. */
fun ReadState.received(messageId: String) =
    copy(unread = minOf(unread + 1, UNREAD_CAP), firstUnreadId = if (unread == 0) messageId else firstUnreadId)

/**
 * `read.updated`: este ou outro aparelho leu até [id]. [left] não vem de servidores antigos,
 * onde ler sempre lia tudo.
 */
fun ReadState.synced(id: String, left: Int?): ReadState {
    val upTo = id.toLongOrNull() ?: 0
    if (upTo < marker) return this
    val ahead = upTo > marker
    return copy(lastReadId = id, unread = left ?: if (ahead) 0 else unread, firstUnreadId = if (ahead) null else firstUnreadId)
}

/** O estado vindo da API não volta atrás no que já foi lido aqui e ainda não chegou lá. */
fun ReadState.over(local: ReadState?) = if (local != null && local.marker > marker) local else this

/** Um trecho do texto de uma mensagem achada; [match] é um termo da busca. */
data class ExcerptPiece(val text: String, val match: Boolean)

/** Texto antes do primeiro termo, para ele caber na linha. */
private const val LEAD = 24
private val SPACES = Regex("\\s+")
private val NOT_WORD = Regex("[^\\p{L}\\p{N}]+")

/** Uma letra sem acento nem caixa; sempre um caractere, para os índices baterem com o texto. */
private fun plain(char: Char) = java.text.Normalizer.normalize(char.toString(), java.text.Normalizer.Form.NFD).first().lowercaseChar()

/** O trecho da mensagem achada, com os termos da busca separados do resto. */
fun searchExcerpt(content: String, query: String): List<ExcerptPiece> {
    fun String.plain() = String(CharArray(length) { plain(this[it]) })
    val words = query.plain().split(NOT_WORD).filter { it.isNotEmpty() }
    var text = content.trim().replace(SPACES, " ")
    fun next(from: Int, source: String) = words.mapNotNull { word -> source.indexOf(word, from).takeIf { it >= 0 }?.let { it until it + word.length } }
        .minWithOrNull(compareBy({ it.first }, { -it.last }))
    next(0, text.plain())?.first?.let { if (it > LEAD) text = "…" + text.substring(it - LEAD).trimStart() }
    val source = text.plain()
    return buildList {
        var position = 0
        while (true) {
            val range = next(position, source) ?: break
            if (range.first > position) add(ExcerptPiece(text.substring(position, range.first), false))
            add(ExcerptPiece(text.substring(range), true))
            position = range.last + 1
        }
        if (position < text.length) add(ExcerptPiece(text.substring(position), false))
    }
}
