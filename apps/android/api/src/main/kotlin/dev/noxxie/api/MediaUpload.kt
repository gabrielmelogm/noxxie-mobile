package dev.noxxie.api

import java.util.Locale
import kotlin.math.max

/** Limites e textos do envio de fotos, vídeos e documentos. */
object MediaUpload {
    const val MAX_BYTES = 15L * 1024 * 1024
    const val MAX_FILES = 10
    const val FULL = "Dá para enviar até $MAX_FILES arquivos de uma vez."

    private val BR = Locale.forLanguageTag("pt-BR")

    /** "825 KB", "1,2 MB": base 1024, no mínimo 1 KB e com no máximo uma casa. */
    fun size(bytes: Long): String {
        if (bytes < 1024 * 1024) return "${max(1, bytes / 1024)} KB"
        // Um arquivo pouco acima do limite não pode aparecer como "15 MB".
        val tenths = if (bytes > MAX_BYTES) (bytes * 10 + 1_048_575) / 1_048_576 else bytes * 10 / 1_048_576
        return if (tenths % 10 == 0L) "${tenths / 10} MB" else String.format(BR, "%d,%d MB", tenths / 10, tenths % 10)
    }

    fun tooLarge(bytes: Long) = bytes > MAX_BYTES
    fun tooLargeNotice(name: String, bytes: Long) = "$name tem ${size(bytes)}. O limite é 15 MB por arquivo."

    /** O que entra na mensagem e o que avisar sobre o que ficou de fora. */
    class Choice<T>(val accepted: List<T>, val notice: String?)

    /** Primeiro saem os grandes demais; depois, os que passam da conta de [MAX_FILES] com os [already] anexados. */
    fun <T> choose(items: List<T>, already: Int, name: (T) -> String, bytes: (T) -> Long): Choice<T> {
        val (large, fit) = items.partition { tooLarge(bytes(it)) }
        val accepted = fit.take(max(0, MAX_FILES - already))
        val extra = fit.size - accepted.size
        val notices = listOfNotNull(
            when (large.size) {
                0 -> null
                1 -> tooLargeNotice(name(large[0]), bytes(large[0]))
                else -> "${large.size} arquivos passam de 15 MB e ficaram de fora."
            },
            when (extra) {
                0 -> null
                1 -> "$FULL 1 ficou de fora."
                else -> "$FULL $extra ficaram de fora."
            },
        )
        return Choice(accepted, notices.joinToString(" ").ifEmpty { null })
    }

    /** "3 de 10 arquivos · até 15 MB cada". */
    fun counter(count: Int) = "$count de $MAX_FILES arquivos · até 15 MB cada"

    fun sendLabel(count: Int) = when (count) { 0 -> "Enviar"; 1 -> "Enviar com 1 anexo"; else -> "Enviar com $count anexos" }

    /** Rodapé da gaveta. Sem [gallery] (ainda carregando ou sem conexão), não diz quanto sobra. */
    fun footer(gallery: FileGallery?, pro: Boolean): String {
        val limits = "Até $MAX_FILES arquivos por envio, com no máximo 15 MB cada. Tudo conta no seu espaço na nuvem"
        if (gallery == null) return "$limits."
        val free = PlanText.storage(max(0, gallery.quota - gallery.used))
        return "$limits: $free livres de ${PlanText.storage(gallery.quota)} ${if (pro) "no Pro" else "no plano grátis"}."
    }

    /** "0:07", "12:30", "1:02:03". */
    fun duration(seconds: Long): String {
        val s = max(0, seconds)
        return if (s >= 3600) "%d:%02d:%02d".format(Locale.ROOT, s / 3600, s / 60 % 60, s % 60) else "%d:%02d".format(Locale.ROOT, s / 60, s % 60)
    }

    /** "PDF", "XLSX"; "ARQ" quando o nome não tem extensão reconhecível. */
    fun extension(name: String): String =
        name.substringAfterLast('.', "").takeIf { it.length in 1..5 && it.all(Char::isLetterOrDigit) }?.uppercase(Locale.ROOT) ?: "ARQ"

    /** Formato do iPhone e de vários Androids, que a API guarda sem mostrar como imagem. */
    fun needsJpeg(name: String, type: String?): Boolean =
        type?.lowercase(Locale.ROOT)?.substringBefore(';') in HEIC_TYPES || extension(name) in HEIC_EXTENSIONS

    fun jpegName(name: String): String =
        (if (extension(name) in HEIC_EXTENSIONS) name.substringBeforeLast('.') else name).ifBlank { "foto" } + ".jpg"

    private val HEIC_TYPES = setOf("image/heic", "image/heif", "image/heic-sequence", "image/heif-sequence")
    private val HEIC_EXTENSIONS = setOf("HEIC", "HEIF", "HIF")
}

/** Imagem ou vídeo que o app mostra na própria conversa; o resto é um cartão de documento. */
val Attachment.isImage get() = !unavailable && !deleted && contentType?.startsWith("image/") == true
val Attachment.isVideo get() = !unavailable && !deleted && contentType?.startsWith("video/") == true

/** Quadros da grade: no máximo [CELLS], e o último diz quantos não couberam. */
object MediaGrid {
    const val CELLS = 4
    fun shown(total: Int) = minOf(total, CELLS)
    /** "+N" no quarto quadro: ele mesmo também conta, porque fica coberto. */
    fun hidden(total: Int) = if (total > CELLS) total - (CELLS - 1) else 0
}
