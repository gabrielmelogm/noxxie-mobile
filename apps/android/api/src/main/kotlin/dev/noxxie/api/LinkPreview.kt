package dev.noxxie.api

import java.time.Duration
import java.time.Instant
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** Um tipo que este app não conhece vira [NONE], o padrão do campo. */
@Serializable
enum class LinkKind {
    @SerialName("loading") LOADING,
    @SerialName("none") NONE,
    @SerialName("article") ARTICLE,
    @SerialName("video") VIDEO,
    /** Vídeo em pé; pode vir sem título e sem imagem. */
    @SerialName("reel") REEL,
    /** Post de rede social; o texto vem em [LinkPreview.description]. */
    @SerialName("post") POST,
}

/** Prévia de um link, montada pela API. As imagens são `/api/files/...`: resolva com [NoxxieApi.mediaUrl]. */
@Serializable
data class LinkPreview(
    val url: String = "",
    /** Domínio sem `www`. */
    val site: String = "",
    val kind: LinkKind = LinkKind.NONE,
    val title: String? = null,
    val description: String? = null,
    val image: LinkImage? = null,
    val icon: String? = null,
    val author: LinkAuthor? = null,
    val publishedAt: String? = null,
    /** Em segundos. */
    val duration: Double? = null,
    /** Caminho do player em `/api/embed/`. Use [NoxxieApi.playerUrl], que confere o endereço. */
    val player: String? = null,
) {
    /** O app só abre dentro dele a página de player da própria API. */
    internal val playerPath get() = player?.takeIf { PLAYER.matches(it) }
    val playable get() = playerPath != null

    /** A linha embaixo do título. Num vídeo, quem fez diz mais que a descrição, quase sempre uma lista de links. */
    val byline get() = if (kind == LinkKind.VIDEO || kind == LinkKind.REEL) author?.name?.ifEmpty { null } ?: description else description

    /** Tipo a mostrar: uma busca que não terminou em [LOADING_LIMIT] fica sem prévia. */
    fun shownKind(createdAt: String, now: Instant = Instant.now()): LinkKind =
        if (kind == LinkKind.LOADING && loadingLeft(createdAt, now) == 0L) LinkKind.NONE else kind

    /** Milissegundos até desistir da busca; 0 quando o prazo já passou. */
    fun loadingLeft(createdAt: String, now: Instant = Instant.now()): Long {
        val sent = runCatching { Instant.parse(createdAt) }.getOrNull() ?: return 0
        // Com o relógio do aparelho atrasado, a espera não passa do limite.
        return Duration.between(now, sent.plus(LOADING_LIMIT)).toMillis().coerceIn(0, LOADING_LIMIT.toMillis())
    }

    /** A resposta do envio pode chegar depois do evento com a prévia pronta: não volta a "buscando". */
    fun keepingFinished(known: LinkPreview?): LinkPreview =
        if (kind == LinkKind.LOADING && known != null && known.url == url) known else this

    companion object {
        val LOADING_LIMIT: Duration = Duration.ofSeconds(15)
        private val PLAYER = Regex("/api/embed/[a-z]+/[A-Za-z0-9_-]+")
        private val CODE = Regex("```[\\s\\S]*?```|`[^`\\n]+`")
        private val LINK = Regex("https?://[^\\s<>]+", RegexOption.IGNORE_CASE)
        private val INVITE = Regex("[?&]invite=")

        /**
         * O link que ganha prévia: o primeiro do texto, fora de trechos de código. Convites do
         * noxxie ficam de fora, porque já têm o próprio cartão.
         */
        fun firstLink(text: String): String? = LINK.findAll(text.replace(CODE, " "))
            .map { it.value.trimEnd('.', ',', ';', ':', '!', '?', ')', '"', '\'', '*', '_', '~') }
            .firstOrNull { link -> link.substringAfter("://").isNotEmpty() && !INVITE.containsMatchIn(link) }
    }
}

@Serializable
data class LinkImage(val url: String, val width: Int? = null, val height: Int? = null)

@Serializable
data class LinkAuthor(val name: String = "", val handle: String? = null)
