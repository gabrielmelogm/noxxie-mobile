package dev.noxxie.android.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Forward
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.Tag
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import dev.noxxie.api.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope

private val CardShape = RoundedCornerShape(14.dp)

/** O que "Copiar texto" leva: o comentário e o texto encaminhado, sem o aviso para apps antigos. */
fun ChatMessage.copyableText() = forwarded?.let { copy ->
    listOf(mentionText(copy.comment, mentions), mentionText(copy.content, copy.mentions)).filter { it.isNotEmpty() }.joinToString("\n\n")
} ?: mentionText(content, mentions)

/** A mensagem encaminhada, dentro da que a carrega: origem, autor, texto e mídias. */
@Composable
fun ForwardedCard(forwarded: ForwardedMessage) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val origin = forwarded.origin
    var revealed by remember { mutableStateOf(false) }
    fun open() = store.act {
        val channel = origin.channelId ?: return@act
        val server = origin.serverId
        // A lista de canais de outro servidor pode ainda não ter carregado.
        if (server != null && store.channel(channel) == null) store.channels[server] = store.api.channels(server)
        nav.navigate(Chat(channel, origin.messageId))
    }
    Column(
        Modifier.fillMaxWidth().clip(CardShape).background(MaterialTheme.colorScheme.surfaceContainerHigh).drawLine(noxxie.line).padding(14.dp, 10.dp, 12.dp, 10.dp),
        Arrangement.spacedBy(6.dp),
    ) {
        Row(
            if (origin.canOpen) Modifier.clipRow().clickable(onClickLabel = "Abrir a mensagem original", role = Role.Button) { open() }.heightIn(min = 32.dp) else Modifier,
            Arrangement.spacedBy(6.dp), Alignment.CenterVertically,
        ) {
            Icon(Icons.AutoMirrored.Rounded.Forward, null, Modifier.size(16.dp), MaterialTheme.colorScheme.onSurfaceVariant)
            Text(
                origin.label, Modifier.weight(1f, false), MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall,
                fontWeight = if (origin.canOpen) FontWeight.SemiBold else null, textDecoration = if (origin.canOpen) TextDecoration.Underline else null,
            )
            if (origin.isPrivate) Icon(Icons.Rounded.Lock, null, Modifier.size(14.dp), MaterialTheme.colorScheme.onSurfaceVariant)
        }
        val author = forwarded.author
        if (author != null && store.isBlocked(author.id) && !revealed) return@Column HiddenMessage { revealed = true }
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            if (author != null) {
                Avatar(author, 20.dp)
                Text(author.name, Modifier.weight(1f, false), style = MaterialTheme.typography.labelLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Text("${shortDate(forwarded.sentAt)}, ${clock(forwarded.sentAt)}", color = noxxie.subtle, style = MaterialTheme.typography.labelSmall)
        }
        if (forwarded.moderated != null) Text(forwarded.content, color = noxxie.subtle, fontStyle = FontStyle.Italic)
        else if (forwarded.content.isNotEmpty()) Text(messageText(forwarded.content, forwarded.mentions, null), style = MaterialTheme.typography.bodyLarge)
        val (deleted, kept) = forwarded.attachments.partition { it.deleted }
        if (kept.isNotEmpty()) MessageAttachments(kept)
        deleted.forEach { _ -> DeletedMedia() }
    }
}

/** O traço à esquerda do cartão. */
private fun Modifier.drawLine(color: androidx.compose.ui.graphics.Color) = drawBehind { drawRect(color, size = size.copy(width = 3.dp.toPx())) }

@Composable
private fun DeletedMedia() {
    val line = noxxie.subtle
    Row(
        Modifier.drawBehind { drawRoundRect(line, cornerRadius = CornerRadius(10.dp.toPx()), style = Stroke(1.dp.toPx(), pathEffect = PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 4.dp.toPx())))) }.padding(12.dp, 10.dp),
        Arrangement.spacedBy(8.dp), Alignment.CenterVertically,
    ) {
        Icon(Icons.Rounded.Delete, null, Modifier.size(18.dp), MaterialTheme.colorScheme.onSurfaceVariant)
        Text("Esta mídia foi excluída por quem enviou.", color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
    }
}

private class Destination(val id: String, val name: String, val detail: String, val user: User? = null, val private: Boolean = false)

/** Escolhe para onde vai a [message], com um comentário opcional. */
@Composable
fun ForwardDialog(message: ChatMessage, onDismiss: () -> Unit) {
    val store = LocalStore.current
    val task = rememberTask()
    var query by remember { mutableStateOf("") }
    var picked by remember { mutableStateOf(emptyList<String>()) }
    var comment by remember { mutableStateOf("") }
    var errors by remember { mutableStateOf(emptyList<String>()) }
    // Quantos já receberam, somando as tentativas.
    var delivered by remember { mutableIntStateOf(0) }
    val ids = remember { ForwardIds() }
    var reload by remember { mutableIntStateOf(0) }
    val servers = store.servers.orEmpty()
    // Um servidor que falha fica de fora, com um aviso.
    val lists by produceState<Map<String, List<Channel>?>?>(null, reload, servers.map { it.id }) {
        value = coroutineScope {
            servers.map { server ->
                async { server.id to try { store.api.channels(server.id) } catch (error: CancellationException) { throw error } catch (_: Exception) { store.channels[server.id] } }
            }.awaitAll().toMap()
        }
    }
    val people = store.dms.orEmpty().filter { !store.isBlocked(it.user.id) }.map { Destination(it.channel.id, it.user.name, "Conversa direta", it.user) }
    val channels = servers.flatMap { server ->
        lists?.get(server.id).orEmpty().filter { it.type == ChannelType.TEXT && !it.readOnly }.map { Destination(it.id, it.name, server.name, private = it.private) }
    }
    val all = people + channels
    val search = query.trim().removePrefix("#")
    fun shown(item: Destination) = item.name.matches(search) || (item.user == null && item.detail.matches(search))
    fun close() {
        if (task.busy) return
        if (delivered > 0) store.notify(if (delivered == 1) "Encaminhada para 1 destino." else "Encaminhada para $delivered destinos.")
        onDismiss()
    }

    Dialog(::close, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
            Column(Modifier.navigationBarsPadding().imePadding()) {
                TopBar(title = { BarButton(Icons.Rounded.Close, "Cancelar", onClick = ::close); BarTitle("Encaminhar") })
                LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(bottom = 16.dp)) {
                    item { Source(message) }
                    item { PillSearch(query, "Buscar pessoas e canais", Modifier.padding(top = 12.dp)) { query = it } }
                    if (picked.isNotEmpty()) item {
                        Row(Modifier.horizontalScroll(rememberScrollState()).padding(16.dp, 8.dp, 16.dp, 0.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
                            Text("${picked.size} de ${ForwardRules.MAX_DESTINATIONS}", color = noxxie.subtle, style = MaterialTheme.typography.labelMedium)
                            picked.mapNotNull { id -> all.firstOrNull { it.id == id } }.forEach { item ->
                                InputChip(
                                    true, { picked = picked - item.id }, { Text(if (item.user == null) "#${item.name}" else item.name, maxLines = 1) }, enabled = !task.busy,
                                    trailingIcon = { Icon(Icons.Rounded.Close, "Tirar ${item.name}", Modifier.size(16.dp)) },
                                    colors = InputChipDefaults.inputChipColors(selectedContainerColor = noxxie.brandSoft, selectedLabelColor = noxxie.brandText, selectedTrailingIconColor = noxxie.brandText),
                                )
                            }
                        }
                    }
                    listOf("Conversas diretas" to people.filter(::shown), "Canais" to channels.filter(::shown)).filter { it.second.isNotEmpty() }.forEach { (title, found) ->
                        item(title) { GroupHeader(title) }
                        items(found, { it.id }) { item ->
                            DestinationRow(item, item.id in picked, !task.busy && (item.id in picked || picked.size < ForwardRules.MAX_DESTINATIONS)) { picked = ForwardRules.toggle(picked, item.id) }
                        }
                    }
                    if (lists == null) item { Box(Modifier.fillMaxWidth().padding(24.dp), Alignment.Center) { CircularProgressIndicator() } }
                    else if (all.none(::shown)) item { EmptyNote("Nenhum destino com esse nome.") }
                    if (lists?.values?.any { it == null } == true) item { Item("Alguns servidores não carregaram.", "Toque para tentar de novo") { reload++ } }
                    item { GroupFooter("Se a mensagem vier de um canal privado, quem não tem acesso vê só “canal privado” como origem. Até 5 destinos.", Modifier.padding(top = 8.dp)) }
                }
                Column(Modifier.padding(16.dp, 8.dp, 16.dp, 12.dp), Arrangement.spacedBy(10.dp)) {
                    (errors + listOfNotNull(task.error)).forEach { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
                    TextField(
                        comment, { comment = ForwardRules.limit(it) }, Modifier.fillMaxWidth(), enabled = !task.busy, maxLines = 3,
                        placeholder = { Text("Adicionar um comentário") }, shape = RoundedCornerShape(24.dp), colors = plainField(),
                    )
                    val label = when (picked.size) { 0 -> "Escolha um destino"; 1 -> "Encaminhar para 1 destino"; else -> "Encaminhar para ${picked.size} destinos" }
                    FillButton(label, enabled = picked.isNotEmpty(), busy = task.busy) {
                        errors = emptyList()
                        task(inline = true) {
                            val results = store.api.forwardMessage(message.channelId, message.id, ids.request(picked, comment))
                            val failed = results.filter { it.error != null }
                            delivered += results.size - failed.size
                            // Só os que falharam continuam escolhidos, para tentar de novo.
                            picked = failed.map { it.channelId }
                            errors = failed.map { result -> "Não foi para ${all.firstOrNull { it.id == result.channelId }?.name.orEmpty()}: ${result.error}" }
                        }
                    }
                }
            }
        }
    }
    // Depois da tarefa: com ela em andamento, a tela não fecha.
    LaunchedEffect(delivered, task.busy) { if (delivered > 0 && !task.busy && picked.isEmpty() && errors.isEmpty() && task.error == null) close() }
}

/** A mensagem que vai ser encaminhada, em uma linha. */
@Composable
private fun Source(message: ChatMessage) {
    val store = LocalStore.current
    val copy = message.forwarded
    val author = if (copy != null) copy.author else message.author
    val channel = store.channel(message.channelId)
    val place = if (channel?.serverId == null) "Conversa direta" else listOfNotNull("#${channel.name}", store.server(channel.serverId)?.name).joinToString(" · ")
    val text = if (copy != null) mentionText(copy.content, copy.mentions) else mentionText(message.content, message.mentions)
    Column(Modifier.padding(16.dp, 8.dp, 16.dp, 0.dp).fillMaxWidth().clip(CardShape).background(MaterialTheme.colorScheme.surfaceContainerHigh).drawLine(noxxie.line).padding(14.dp, 10.dp)) {
        Text(listOfNotNull(author?.name, place).joinToString(" · "), color = noxxie.subtle, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(text.replace('\n', ' ').ifBlank { "Mídia" }, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun DestinationRow(item: Destination, checked: Boolean, enabled: Boolean, onToggle: () -> Unit) =
    ListRow(Modifier.toggleable(checked, enabled = enabled, role = Role.Checkbox) { onToggle() }.alpha(if (enabled) 1f else .45f)) {
        if (item.user != null) Avatar(item.user, 40.dp)
        else Box(Modifier.size(40.dp).background(noxxie.fill, RoundedCornerShape(12.dp)), Alignment.Center) {
            Icon(if (item.private) Icons.Rounded.Lock else Icons.Rounded.Tag, if (item.private) "Canal privado" else null, Modifier.size(20.dp), MaterialTheme.colorScheme.onSurfaceVariant)
        }
        RowText(item.name, item.detail)
        Checkbox(checked, null, enabled = enabled)
    }
