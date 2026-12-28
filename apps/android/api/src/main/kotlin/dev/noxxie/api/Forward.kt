package dev.noxxie.api

import java.util.UUID
import kotlinx.serialization.Serializable

/** De onde veio uma mensagem encaminhada, até onde quem lê pode saber. */
@Serializable
data class ForwardOrigin(
    /** `channel`, `private`, `server`, `direct` ou `unknown`; a API pode criar outros. */
    val type: String,
    val channelId: String? = null,
    val channelName: String? = null,
    val serverId: String? = null,
    val serverName: String? = null,
    /** Some quando a original é apagada. */
    val messageId: String? = null,
) {
    val isPrivate get() = type == "private"
    /** Dá para abrir a mensagem original. */
    val canOpen get() = (type == "channel" || type == "direct") && channelId != null && messageId != null
    /** "Encaminhada de #geral · Clube". */
    val label get() = when (type) {
        "channel" -> "Encaminhada de " + listOfNotNull("#${channelName.orEmpty()}", serverName).joinToString(" · ")
        "private" -> "Encaminhada de um canal privado"
        "server" -> "Encaminhada de outro servidor"
        "direct" -> "Encaminhada de uma conversa direta"
        else -> "Mensagem encaminhada"
    }
}

/** A cópia da mensagem, como estava quando foi encaminhada. */
@Serializable
data class ForwardedMessage(
    /** O que escreveu quem encaminhou. Editar a mensagem muda só isto. */
    val comment: String = "",
    val content: String = "",
    val mentions: List<User> = emptyList(),
    val attachments: List<Attachment> = emptyList(),
    /** null quando veio de uma conversa direta de que a pessoa não participa. */
    val author: User? = null,
    val sentAt: String,
    /** Removida pela moderação: [content] é só o aviso. */
    val moderated: String? = null,
    val origin: ForwardOrigin,
)

/** O texto de quem mandou: numa encaminhada, só o comentário. */
val ChatMessage.ownContent get() = forwarded?.comment ?: content

@Serializable
data class ForwardTarget(val channelId: String, val clientId: String)

@Serializable
data class ForwardRequest(val destinations: List<ForwardTarget>, val comment: String)

/** O que aconteceu com um dos destinos: cada um dá certo ou falha sozinho. */
@Serializable
data class ForwardResult(val channelId: String, val message: ChatMessage? = null, val error: String? = null, val status: Int? = null)

@Serializable
data class ForwardResults(val results: List<ForwardResult>)

/** Regras do envio, iguais às da API. */
object ForwardRules {
    const val MAX_DESTINATIONS = 5
    /** Em pontos de código, como a API conta. */
    const val MAX_COMMENT = 500

    /** Escolhe ou tira um destino; o sexto não entra. */
    fun toggle(picked: List<String>, id: String) = when {
        id in picked -> picked - id
        picked.size < MAX_DESTINATIONS -> picked + id
        else -> picked
    }

    fun limit(text: String) = if (text.codePointCount(0, text.length) <= MAX_COMMENT) text else text.substring(0, text.offsetByCodePoints(0, MAX_COMMENT))
}

/** Os ids de um envio: o mesmo destino com o mesmo comentário repete o id, e a API não duplica. */
class ForwardIds {
    private val ids = mutableMapOf<Pair<String, String>, String>()
    fun request(picked: List<String>, comment: String): ForwardRequest {
        val text = comment.trim()
        return ForwardRequest(picked.map { ForwardTarget(it, ids.getOrPut(it to text) { UUID.randomUUID().toString() }) }, text)
    }
}
