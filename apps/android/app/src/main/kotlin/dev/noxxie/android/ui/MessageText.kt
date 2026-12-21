package dev.noxxie.android.ui

import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import dev.noxxie.api.User

private const val EVERYONE = "<@everyone>"
private val MENTION = Regex("<@([0-9a-zA-Z-]{1,36})>")
private val TOKENS = Regex("```(?:\\w*\\n)?([\\s\\S]+?)```|`([^`\\n]+)`|\\*\\*(.+?)\\*\\*|~~(.+?)~~|(?<![\\w*])[*_]([^*_\\n]+)[*_](?!\\w)|(https?://[^\\s<>]+)|<@([0-9a-zA-Z-]{1,36})>")

/** Para prévias: `<@id>` vira `@Nome`. */
fun mentionText(content: String, people: List<User>) =
    content.replace(EVERYONE, "@everyone").replace(MENTION) { match -> "@" + (people.firstOrNull { it.id == match.groupValues[1] }?.name ?: "alguém") }

/** Antes de enviar: `@Nome` vira `<@id>`. Nomes maiores vencem ("@Ana Souza" antes de "@Ana"). */
fun encodeMentions(text: String, people: List<User>, everyone: Boolean): String {
    val sorted = people.sortedByDescending { it.name.length }
    val out = StringBuilder()
    var i = 0
    while (i < text.length) {
        if (text[i] == '@' && (i == 0 || text[i - 1].isWhitespace() || text[i - 1] in "([{\"'“")) {
            val rest = text.substring(i + 1)
            fun ends(length: Int) = rest.getOrNull(length)?.let { it.isLetterOrDigit() || it == '_' } != true
            if (everyone && rest.startsWith("everyone") && ends(8)) { out.append(EVERYONE); i += 9; continue }
            val person = sorted.firstOrNull { rest.startsWith(it.name) && ends(it.name.length) }
            if (person != null) { out.append("<@${person.id}>"); i += 1 + person.name.length; continue }
        }
        out.append(text[i++])
    }
    return out.toString()
}

/** O que está sendo digitado depois de um `@` antes do cursor. */
fun mentionQuery(text: String, caret: Int): String? {
    val before = text.take(caret)
    val at = before.lastIndexOf('@')
    if (at < 0 || (at > 0 && !before[at - 1].isWhitespace())) return null
    return before.substring(at + 1).takeIf { it.length <= 32 && '\n' !in it && !it.startsWith(" ") && "  " !in it }
}

/** O Markdown do noxxie: negrito, itálico, riscado, código, links, citações, títulos e menções. */
@Composable
fun messageText(content: String, people: List<User>, me: String?): AnnotatedString {
    val link = TextLinkStyles(SpanStyle(color = MaterialTheme.colorScheme.primary, textDecoration = TextDecoration.Underline))
    val code = SpanStyle(fontFamily = FontFamily.Monospace, background = MaterialTheme.colorScheme.surfaceContainerHighest)
    val quote = SpanStyle(color = MaterialTheme.colorScheme.onSurfaceVariant)
    val mention = SpanStyle(color = noxxie.brandText, background = noxxie.brandSoft, fontWeight = FontWeight.SemiBold)
    val mine = SpanStyle(color = OnBrand, background = Brand, fontWeight = FontWeight.Bold)

    fun AnnotatedString.Builder.inline(text: String) {
        var end = 0
        for (match in TOKENS.findAll(text)) {
            append(text.substring(end, match.range.first))
            end = match.range.last + 1
            val (block, short, bold, strike, italic, url, person) = match.destructured
            when {
                block.isNotEmpty() -> withStyle(code) { append(block.trimEnd()) }
                short.isNotEmpty() -> withStyle(code) { append(short) }
                bold.isNotEmpty() -> withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { inline(bold) }
                strike.isNotEmpty() -> withStyle(SpanStyle(textDecoration = TextDecoration.LineThrough)) { inline(strike) }
                italic.isNotEmpty() -> withStyle(SpanStyle(fontStyle = FontStyle.Italic)) { inline(italic) }
                url.isNotEmpty() -> {
                    val clean = url.trimEnd('.', ',', ';', ':', '!', '?', ')', '"', '\'')
                    withLink(LinkAnnotation.Url(clean, link)) { append(clean) }
                    append(url.removePrefix(clean))
                }
                person == "everyone" -> withStyle(mine) { append("@everyone") }
                else -> withStyle(if (person == me) mine else mention) { append("@" + (people.firstOrNull { it.id == person }?.name ?: "alguém")) }
            }
        }
        append(text.substring(end))
    }
    return buildAnnotatedString {
        // Blocos de código passam inteiros; no resto, cada linha pode ser citação ou título.
        if ("```" in content) inline(content) else content.lines().forEachIndexed { i, line ->
            if (i > 0) append('\n')
            val title = Regex("^#{1,3} (.+)").find(line)
            when {
                line.startsWith("> ") -> withStyle(quote) { append("▎ "); inline(line.drop(2)) }
                title != null -> withStyle(SpanStyle(fontWeight = FontWeight.ExtraBold)) { inline(title.groupValues[1]) }
                line.startsWith("- ") || line.startsWith("* ") -> { append("•  "); inline(line.drop(2)) }
                else -> inline(line)
            }
        }
    }
}

fun roleColor(color: Int?, dark: Boolean, fallback: Color): Color {
    if (color == null) return fallback
    // Aproxima do texto do tema para o nome continuar legível.
    return androidx.compose.ui.graphics.lerp(Color(0xFF000000 or color.toLong()), if (dark) Color.White else Color.Black, if (dark) .25f else .5f)
}
