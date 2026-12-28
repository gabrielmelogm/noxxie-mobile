package dev.noxxie.android.ui

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import dev.noxxie.api.User
import dev.noxxie.api.searchExcerpt

enum class SearchFilter(val label: String) { ALL("Tudo"), DIRECT("Conversas diretas"), SERVERS("Servidores") }

@Composable
fun SearchFilters(selected: SearchFilter, onSelect: (SearchFilter) -> Unit) =
    Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) {
        SearchFilter.entries.forEach { FilterChip(it == selected, { onSelect(it) }, { Text(it.label) }) }
    }

/** Uma mensagem achada: onde ela está, quem escreveu e o trecho com o termo da busca marcado. */
@Composable
fun FoundMessage(title: String, place: String, date: String, author: User, text: String, query: String, leading: @Composable () -> Unit, onClick: () -> Unit) {
    val mine = LocalStore.current.me?.id == author.id
    ListRow(minHeight = 72.dp, vertical = 10.dp, onClick = onClick) {
        leading()
        Column(Modifier.weight(1f).padding(start = 12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(title, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(shortDate(date), Modifier.padding(start = 8.dp), noxxie.subtle, style = MaterialTheme.typography.bodySmall)
            }
            Text(place, color = noxxie.subtle, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(
                buildAnnotatedString {
                    append(if (mine) "Você: " else "${author.name.substringBefore(' ')}: ")
                    searchExcerpt(text, query).forEach { piece ->
                        if (piece.match) withStyle(SpanStyle(noxxie.brandText, fontWeight = FontWeight.Bold)) { append(piece.text) } else append(piece.text)
                    }
                },
                color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium, maxLines = 2, overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
