package dev.noxxie.api

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** Uma categoria do servidor. A API manda as categorias, e os canais, na ordem de mostrar. */
@Serializable
data class ChannelCategory(
    val id: String,
    val serverId: String,
    val name: String,
    val private: Boolean = false,
    /** Quantas pessoas veem; só nas privadas. */
    val people: Int? = null,
    /** A pessoa deixou fechada, em todos os aparelhos dela. */
    val collapsed: Boolean = false,
) {
    companion object { const val NAME_LIMIT = 40 }
}

@Serializable
data class NewCategory(
    val name: String,
    val private: Boolean = false,
    val roles: List<String> = emptyList(),
    val members: List<String> = emptyList(),
)

/** Só o que não for null muda. [access] vale também para os canais da categoria. */
@Serializable
data class CategoryChanges(val name: String? = null, val access: ChannelAccess? = null)

/** Uma mudança de lugar: [beforeId] é o que fica logo depois, `null` para o fim. */
sealed interface ChannelMove {
    val id: String
    val beforeId: String?

    /** [categoryId] null tira das categorias. */
    data class OfChannel(override val id: String, val categoryId: String?, override val beforeId: String?) : ChannelMove
    data class OfCategory(override val id: String, override val beforeId: String?) : ChannelMove

    /** Os nulos vão escritos: aqui eles querem dizer algo. */
    fun toJson(): JsonObject {
        fun text(value: String?) = value?.let { JsonPrimitive(it) } ?: JsonNull
        return JsonObject(when (this) {
            is OfChannel -> mapOf("type" to text("channel"), "id" to text(id), "categoryId" to text(categoryId), "beforeId" to text(beforeId))
            is OfCategory -> mapOf("type" to text("category"), "id" to text(id), "beforeId" to text(beforeId))
        })
    }
}

/**
 * Os canais de um servidor nos seus grupos, e a conta de para onde algo vai ao ser arrastado.
 * Segue `lib/channelOrder.ts` do computador e `Categories.swift` do iPhone.
 */
data class ChannelLayout(val channels: List<Channel>, val categories: List<ChannelCategory>) {
    /** [category] null nos canais sem categoria, que vêm primeiro. */
    data class Group(val category: ChannelCategory?, val channels: List<Channel>)

    /** Uma linha da tela de ordenar. */
    sealed interface Row {
        val id: String
        data class Header(val category: ChannelCategory, val count: Int) : Row { override val id get() = category.id }
        data class Item(val channel: Channel) : Row { override val id get() = channel.id }
    }

    val groups: List<Group> by lazy {
        val known = categories.map { it.id }.toSet()
        listOf(Group(null, channels.filter { it.categoryId !in known })) +
            categories.map { category -> Group(category, channels.filter { it.categoryId == category.id }) }
    }

    /** Tudo aberto, para ordenar. Sem categorias, as conversas vêm antes das salas de voz. */
    val rows: List<Row> by lazy {
        if (categories.isEmpty()) channels.sortedBy { it.type == ChannelType.VOICE }.map { Row.Item(it) }
        else groups.flatMap { group -> listOfNotNull(group.category?.let { Row.Header(it, group.channels.size) }) + group.channels.map { Row.Item(it) } }
    }

    /** A mudança de levar a linha [from] para ficar em [to]; null quando nada muda. */
    fun move(from: Int, to: Int): ChannelMove? {
        val moved = rows.getOrNull(from) ?: return null
        val rest = rows - moved
        if (to !in 0..rest.size) return null
        val below = rest.drop(to)
        val move = when (moved) {
            // No meio dos canais de outra categoria, vai para depois dela.
            is Row.Header -> ChannelMove.OfCategory(moved.id, below.firstNotNullOfOrNull { (it as? Row.Header)?.id })
            is Row.Item -> ChannelMove.OfChannel(
                moved.id,
                rest.take(to).lastOrNull { it is Row.Header }?.id,
                // Sem categorias, conversas e salas de voz têm uma lista cada.
                below.takeWhile { it is Row.Item }.map { (it as Row.Item).channel }
                    .firstOrNull { categories.isNotEmpty() || (it.type == ChannelType.VOICE) == (moved.channel.type == ChannelType.VOICE) }?.id,
            )
        }
        val next = apply(move)
        // Trocar de categoria sem mudar de linha também conta.
        return move.takeIf { next.rows.map { it.id } != rows.map { it.id } || next.categoryOf(moved.id) != categoryOf(moved.id) }
    }

    /** Um passo para cima (-1) ou para baixo (1). */
    fun step(from: Int, direction: Int): ChannelMove? =
        generateSequence(from + direction) { it + direction }.takeWhile { it in rows.indices }.firstNotNullOfOrNull { move(from, it) }

    private fun categoryOf(channelId: String) = channels.firstOrNull { it.id == channelId }?.categoryId

    /** As listas depois da mudança. */
    fun apply(move: ChannelMove): ChannelLayout = when (move) {
        is ChannelMove.OfCategory -> {
            val category = categories.firstOrNull { it.id == move.id }
            if (category == null) this else copy(categories = categories.place(category, move.beforeId) { it.id })
        }
        is ChannelMove.OfChannel -> {
            val channel = channels.firstOrNull { it.id == move.id }
            if (channel == null) this else {
                // Entrando numa privada, segue o acesso dela; saindo, mantém o que tinha.
                val follows = move.categoryId != channel.categoryId && categories.any { it.id == move.categoryId && it.private }
                copy(channels = channels.place(channel.copy(categoryId = move.categoryId, private = channel.private || follows), move.beforeId) { it.id })
            }
        }
    }

    private fun <T> List<T>.place(item: T, before: String?, id: (T) -> String): List<T> {
        val rest = filter { id(it) != id(item) }
        val at = rest.indexOfFirst { id(it) == before }.takeIf { it >= 0 } ?: rest.size
        return rest.take(at) + item + rest.drop(at)
    }
}
