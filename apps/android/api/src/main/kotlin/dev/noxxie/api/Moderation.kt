package dev.noxxie.api

import java.text.Normalizer
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

// Moderação do servidor: filtro de palavras e castigos.

/**
 * O que o servidor não quer nas mensagens, além do filtro geral do Noxxie. [links] são sites
 * (`site.com`); [roles] e [channels] ficam de fora. Sem valores padrão: o `PUT` leva todos os campos.
 */
@Serializable
data class ServerFilter(
    val enabled: Boolean,
    val words: List<String>,
    val links: List<String>,
    val roles: List<String>,
    val channels: List<String>,
) {
    /** Igual a menos da ordem das listas. */
    fun same(other: ServerFilter) = enabled == other.enabled && words.toSet() == other.words.toSet() && links.toSet() == other.links.toSet() &&
        roles.toSet() == other.roles.toSet() && channels.toSet() == other.channels.toSet()

    companion object {
        /** O máximo de cada lista e de cada palavra, como na API. */
        const val MAX_ITEMS = 200
        const val MAX_WORD = 50

        /** A palavra como vai para a lista; null com menos de 2 letras ou números. */
        fun word(text: String): String? = text.trim().split(Regex("\\s+")).joinToString(" ").lowercase()
            .takeIf { it.count(Char::isLetterOrDigit) >= 2 && it.length <= MAX_WORD }

        /** O domínio, com ou sem https, www e caminho; null se não parece um endereço. */
        fun site(text: String): String? {
            val typed = text.trim()
            if (typed.isEmpty() || typed.any(Char::isWhitespace)) return null
            val host = (if ("://" in typed) typed else "https://$typed").toHttpUrlOrNull()?.host?.removePrefix("www.")?.removeSuffix(".") ?: return null
            val labels = host.split('.')
            return host.takeIf { labels.size >= 2 && labels.none(String::isEmpty) && labels.last().any(Char::isLetter) }
        }

        /** Se duas palavras são a mesma para o filtro: sem maiúsculas nem acentos. */
        fun sameWord(a: String, b: String) = fold(a) == fold(b)
        private fun fold(text: String) = Normalizer.normalize(text, Normalizer.Form.NFKD).replace(Regex("\\p{M}+"), "").lowercase()
    }
}

@Serializable
enum class FilterKind { @SerialName("word") WORD, @SerialName("link") LINK }

/** O que a mensagem tem da lista: a palavra ou o site em [term]. */
@Serializable
data class FilterMatch(val kind: FilterKind, val term: String) {
    fun why(server: String) =
        if (kind == FilterKind.WORD) "\"$term\" está na lista de palavras bloqueadas de $server." else "Links de $term não são permitidos em $server."
}

@Serializable internal data class FilterMatches(val matches: List<FilterMatch>)

/** Por que a moderação do servidor recusou uma chamada da API. */
sealed interface Refusal {
    data class Filter(val match: FilterMatch) : Refusal
    data object TimedOut : Refusal
}

/** O castigo como a própria pessoa vê. */
@Serializable
data class OwnTimeout(val serverId: String, val serverName: String, val reason: String, val createdAt: String, val expiresAt: String)

/** O castigo como vê quem pode dar. */
@Serializable
data class ServerTimeout(
    val id: String,
    val user: User,
    /** Null quando a conta de quem deu não existe mais. */
    val by: User? = null,
    val reason: String,
    val durationSeconds: Int,
    val createdAt: String,
    val expiresAt: String,
    /** Só quando foi encerrado antes do prazo. */
    val endedAt: String? = null,
    val endedBy: User? = null,
)

/** [history]: os últimos que terminaram, do mais recente para o mais antigo. */
@Serializable
data class ServerTimeouts(val active: List<ServerTimeout> = emptyList(), val history: List<ServerTimeout> = emptyList())

/** Prazos e textos dos castigos. */
object Timeouts {
    const val MAX_REASON = 300
    val DURATIONS = listOf(60 to "60 segundos", 300 to "5 minutos", 600 to "10 minutos", 3_600 to "1 hora", 86_400 to "1 dia", 604_800 to "1 semana")
    fun duration(seconds: Int) = DURATIONS.firstOrNull { it.first == seconds }?.second ?: "$seconds s"

    /** O motivo sem espaços sobrando; null com menos de 3 caracteres ou acima do limite. */
    fun reason(text: String) = text.trim().takeIf { it.codePointCount(0, it.length) in 3..MAX_REASON }

    fun active(expiresAt: String, now: Instant) = instant(expiresAt)?.isAfter(now) == true

    /** "hoje às 22:30", "amanhã às 14:30" ou "18/12 às 14:30". */
    fun until(end: Instant, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String {
        val at = end.atZone(zone)
        val today = LocalDate.ofInstant(now, zone)
        val day = when (at.toLocalDate()) {
            today -> "hoje"
            today.plusDays(1) -> "amanhã"
            else -> at.format(DateTimeFormatter.ofPattern("dd/MM"))
        }
        return "$day às ${at.format(DateTimeFormatter.ofPattern("HH:mm", Locale.ROOT))}"
    }
    fun until(end: String): String = instant(end)?.let { until(it) }.orEmpty()

    /** "12 min", "3 h 5 min" ou "2 dias e 4 h", arredondado para cima. */
    fun left(end: String, now: Instant): String {
        val seconds = instant(end)?.let { Duration.between(now, it).toMillis() / 1000.0 } ?: 0.0
        val total = maxOf(1, Math.ceil(seconds / 60).toInt())
        if (total < 60) return "$total min"
        if (total < 24 * 60) return "${total / 60} h" + if (total % 60 == 0) "" else " ${total % 60} min"
        val hours = (total + 59) / 60
        return (if (hours / 24 == 1) "1 dia" else "${hours / 24} dias") + if (hours % 24 == 0) "" else " e ${hours % 24} h"
    }

    /** Em quantos milissegundos um dos textos muda ou um castigo acaba; null sem castigo ativo. */
    fun nextChange(ends: List<String>, now: Instant): Long? =
        ends.mapNotNull { end -> instant(end)?.let { Duration.between(now, it).toMillis() }?.takeIf { it > 0 } }
            .minOfOrNull { left -> (left % 60_000).takeIf { it > 0 } ?: 60_000 }

    private fun instant(iso: String) = runCatching { Instant.parse(iso) }.getOrNull()
}
