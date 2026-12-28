package dev.noxxie.android.ui

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.staggeredgrid.LazyVerticalStaggeredGrid
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridCells
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridItemSpan
import androidx.compose.foundation.lazy.staggeredgrid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Chat
import androidx.compose.material.icons.outlined.Group
import androidx.compose.material.icons.automirrored.rounded.Reply
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.emoji2.emojipicker.EmojiPickerView
import coil3.compose.AsyncImage
import dev.noxxie.android.data.ChatItem
import dev.noxxie.android.data.Delivery
import dev.noxxie.android.data.RefusedText
import dev.noxxie.android.data.describe
import dev.noxxie.api.*
import java.time.Duration
import java.time.Instant
import kotlin.math.roundToInt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import okio.source


private const val MAX_TEXT = 4000

@Composable
fun ChatScreen(channelId: String, jumpTo: String?) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val haptics = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val channel = store.channel(channelId)
    val person = store.dm(channelId)?.user
    val serverId = channel?.serverId
    val log = store.chats[channelId]
    val list = rememberLazyListState()
    val join = rememberJoinCall()
    // De castigo neste servidor: dá para ler, não para escrever nem reagir.
    val mine = store.moderation.mine(serverId)
    LoadTimeouts(serverId)

    var reply by remember { mutableStateOf<ChatMessage?>(null) }
    var editing by remember { mutableStateOf<ChatMessage?>(null) }
    var acting by remember { mutableStateOf<ChatMessage?>(null) }
    var reacting by remember { mutableStateOf<ChatMessage?>(null) }
    var deleting by remember { mutableStateOf<ChatMessage?>(null) }
    var reporting by remember { mutableStateOf<ChatMessage?>(null) }
    var highlighted by remember { mutableStateOf<String?>(null) }
    // Mensagens de quem foi bloqueado que a pessoa pediu para ver.
    val revealed = remember(channelId) { mutableStateListOf<String>() }
    // Onde começavam as novas quando a conversa abriu.
    val firstUnread = rememberSaveable(channelId) { store.unread[channelId]?.takeIf { it.unread > 0 }?.lastReadId.orEmpty() }.toLongOrNull()

    LaunchedEffect(channelId, store.attempt) { store.act { store.loadChat(channelId) } }
    // Só conta como lida com a conversa na tela.
    DisposableEffect(channelId, store.foreground) {
        if (store.foreground) { store.openChannel = channelId; store.markRead(channelId) }
        onDispose { if (store.openChannel == channelId) store.openChannel = null }
    }
    LaunchedEffect(channel == null && store.online && store.dms != null) { if (channel == null && store.dms != null && log?.loaded == true) nav.popBackStack() }

    val items = log?.items.orEmpty()
    val top by remember { derivedStateOf { list.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0 } }
    LaunchedEffect(top >= items.size - 8, log?.hasMore, items.size) {
        if (log?.hasMore == true && top >= items.size - 8) store.act { store.loadOlder(channelId) }.join()
    }
    LaunchedEffect(items.lastOrNull()?.message?.clientId) {
        if (list.firstVisibleItemIndex <= 2 || items.lastOrNull()?.message?.author?.id == store.me?.id) list.animateScrollToItem(0)
    }
    suspend fun jump(id: String) {
        // Volta no histórico até achar a mensagem, com um limite.
        repeat(20) {
            val all = store.chats[channelId]?.items.orEmpty()
            val index = all.indexOfFirst { it.message.id == id }
            if (index >= 0) { list.animateScrollToItem(all.lastIndex - index); highlighted = id; delay(1800); highlighted = null; return }
            if (store.chats[channelId]?.hasMore != true) return store.notify("Essa mensagem não está mais aqui.")
            try { store.loadOlder(channelId) } catch (error: CancellationException) { throw error } catch (error: Exception) { return store.notify(describe(error)) }
        }
        store.notify("Essa mensagem é muito antiga para abrir por aqui.")
    }
    LaunchedEffect(jumpTo, log?.loaded) { if (jumpTo != null && log?.loaded == true) jump(jumpTo) }

    Scaffold(
        topBar = {
            TopBar({ nav.popBackStack() }, if (person != null) "Voltar para Mensagens" else "Voltar para ${store.server(serverId)?.name ?: "o servidor"}", title = {
                if (person != null) {
                    val status = presence(person.id)
                    BarTitle(person.name, status?.label, { nav.navigate(Profile(person.id)) }) { Avatar(person, 32.dp, status) }
                } else if (channel != null) {
                    val server = store.server(serverId)
                    val people = store.members[serverId]?.size ?: server?.memberCount
                    BarTitle(channel.name, listOfNotNull(server?.name, people?.let { count(it, "pessoa", "pessoas") }).joinToString(" · ").ifEmpty { null }, { nav.navigate(ChatDetails(channelId)) }) {
                        Icon(if (channel.private) Icons.Rounded.Lock else if (channel.type == ChannelType.VOICE) Icons.AutoMirrored.Rounded.VolumeUp else Icons.AutoMirrored.Rounded.Chat, null, Modifier.size(20.dp), noxxie.brandText)
                    }
                }
            }) {
                if (channel?.type == ChannelType.VOICE) BarButton(Icons.Rounded.Headphones, "Entrar na sala", noxxie.successText) { if (store.call.room?.id == channelId) nav.navigate(CallRoute) else join(channel) }
                if (person != null) {
                    store.call.room?.let { room -> if (!store.isBlocked(person.id) && store.call.participants.none { it.user.id == person.id }) BarButton(Icons.Rounded.Call, "Chamar ${person.name} para ${room.name}") { store.call.ring(person.id) } }
                    BarButton(Icons.Rounded.PushPin, "Mensagens fixadas") { nav.navigate(Pins(channelId)) }
                }
                if (serverId != null) BarButton(Icons.Outlined.Group, "Pessoas e detalhes da conversa") { nav.navigate(ChatDetails(channelId)) }
            }
        },
        containerColor = MaterialTheme.colorScheme.surfaceContainer,
        contentWindowInsets = WindowInsets.statusBars,
    ) { padding ->
        Column(Modifier.padding(padding).consumeWindowInsets(padding).imePadding().fillMaxSize()) {
            Box(Modifier.weight(1f)) {
                LazyColumn(Modifier.fillMaxSize(), list, reverseLayout = true, contentPadding = PaddingValues(vertical = 12.dp)) {
                    if (log?.loaded != true && items.isEmpty()) item { Loading() }
                    val shown = items.asReversed()
                    itemsIndexed(shown, { _, item -> item.message.clientId }) { index, item ->
                        val older = shown.getOrNull(index + 1)?.message
                        val newDay = older == null || day(older.createdAt) != day(item.message.createdAt)
                        val startsUnread = firstUnread != null && item.delivery == Delivery.SENT && item.message.author.id != store.me?.id &&
                            (item.message.id.toLongOrNull() ?: 0) > firstUnread && (older?.id?.toLongOrNull() ?: 0) <= firstUnread
                        Column(Modifier.animateItem()) {
                            if (newDay) day(item.message.createdAt)?.let { DayDivider(dayName(it), pill = person == null) }
                            if (startsUnread) NewMessagesDivider()
                            if (item.message.kind == "member_left") {
                                Text("${item.message.author.name} saiu do servidor", Modifier.fillMaxWidth().padding(20.dp, 8.dp), noxxie.subtle, style = MaterialTheme.typography.bodySmall)
                            } else if (store.isBlocked(item.message.author.id) && item.message.id !in revealed) HiddenMessage { revealed += item.message.id }
                            else MessageRow(
                                item, serverId, grouped = !newDay && !startsUnread && !store.isBlocked(item.message.author.id) && follows(older, item.message), highlighted = highlighted == item.message.id,
                                onHold = { if (item.delivery == Delivery.SENT) { haptics.performHapticFeedback(HapticFeedbackType.LongPress); acting = item.message } },
                                onReply = { if (mine == null) { haptics.performHapticFeedback(HapticFeedbackType.GestureThresholdActivate); reply = item.message; editing = null } },
                                onJump = { id -> scope.launch { jump(id) } },
                                onReact = { reacting = item.message },
                            )
                        }
                    }
                    if (log?.loaded == true && !log.hasMore) item {
                        if (person != null) Column(Modifier.fillMaxWidth().padding(16.dp, 8.dp, 16.dp, 20.dp), Arrangement.spacedBy(6.dp), Alignment.CenterHorizontally) {
                            val profile by rememberLoaded(person.id) { store.api.profile(person.id) }
                            Avatar(person, 88.dp)
                            Text(person.name, Modifier.padding(top = 6.dp), fontSize = 26.sp, lineHeight = 32.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                            Text(buildAnnotatedString {
                                append("Esse é o começo da sua conversa com ")
                                withStyle(SpanStyle(color = MaterialTheme.colorScheme.onSurface, fontWeight = FontWeight.Bold)) { append(person.name) }
                                append(".")
                            }, color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 15.sp, lineHeight = 21.sp, textAlign = TextAlign.Center)
                            profile?.mutualServers?.size?.takeIf { it > 0 }?.let {
                                Text(count(it, "servidor em comum", "servidores em comum"), color = noxxie.subtle, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold)
                            }
                        } else if (channel != null) Empty(channelIcon(channel), "Este é o começo de ${channel.name}", if (channel.type == ChannelType.VOICE) "Compartilhe links e converse sem microfone." else null)
                    }
                    else if (log?.hasMore == true) item { Loading() }
                }
                val away by remember { derivedStateOf { list.firstVisibleItemIndex > 4 } }
                androidx.compose.animation.AnimatedVisibility(away, Modifier.align(Alignment.BottomEnd).padding(16.dp)) {
                    SmallFloatingActionButton({ scope.launch { list.animateScrollToItem(0) } }, containerColor = MaterialTheme.colorScheme.surfaceContainerHighest) { Icon(Icons.Rounded.KeyboardArrowDown, "Ir para as mensagens recentes") }
                }
            }
            Text(store.typing[channelId]?.let { buildAnnotatedString { withStyle(SpanStyle(color = MaterialTheme.colorScheme.onSurfaceVariant, fontWeight = FontWeight.Bold)) { append(it.name) }; append(" está digitando…") } } ?: AnnotatedString(""), Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.background).padding(28.dp, 2.dp), noxxie.subtle, fontSize = 12.sp, lineHeight = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (channel?.readOnly == true) Text("Importando o histórico do Discord. Dá para escrever quando terminar.", Modifier.fillMaxWidth().background(noxxie.warningSoft).padding(16.dp), noxxie.warningText)
            else if (person != null && store.isBlocked(person.id)) BlockedNotice(person)
            else if (mine != null) TimedOutNotice(mine)
            else if (channel != null) Composer(channel, person, reply, editing, { reply = null }, { editing = null }, { reply = it }, { editing = it })
        }
    }

    acting?.let { message ->
        MessageSheet(message, serverId, { acting = null }, { reply = message; editing = null }, { editing = message; reply = null }, { deleting = message }, { reporting = message }, { reacting = message })
    }
    reporting?.let { message -> ReportSheet(message.author, message) { reporting = null } }
    reacting?.let { message -> EmojiSheet({ reacting = null }) { store.react(message, it); reacting = null } }
    deleting?.let { message ->
        Confirm("Excluir mensagem?", if (message.author.id == store.me?.id) "A mensagem some para todo mundo, com as reações. Não dá para desfazer." else "A mensagem de ${message.author.name} some para todo mundo, com as reações. Não dá para desfazer.", "Excluir", onDismiss = { deleting = null }) { store.deleteMessage(message); deleting = null }
    }
}

fun channelIcon(channel: Channel) = when {
    channel.private -> Icons.Rounded.Lock
    channel.type == ChannelType.VOICE -> Icons.AutoMirrored.Rounded.VolumeUp
    else -> Icons.Rounded.Tag
}

@Composable
fun presence(userId: String): PresenceStatus? {
    val store = LocalStore.current
    return store.friends?.friends?.firstOrNull { it.user.id == userId }?.status
        ?: store.members.values.firstNotNullOfOrNull { all -> all.firstOrNull { it.user.id == userId }?.status }
}

@Composable
fun Modifier.clipRow() = clip(MaterialTheme.shapes.medium)

/** Mensagens seguidas da mesma pessoa ficam juntas. */
private fun follows(older: ChatMessage?, message: ChatMessage) = older != null && older.kind == null && message.replyTo == null && older.author.id == message.author.id &&
    runCatching { Duration.between(Instant.parse(older.createdAt), Instant.parse(message.createdAt)).toMinutes() < 7 }.getOrDefault(false)

/** "Hoje", "Ontem" ou a data: cápsula nos canais, entre linhas nas conversas diretas. */
@Composable
private fun DayDivider(text: String, pill: Boolean) =
    if (pill) Box(Modifier.fillMaxWidth().padding(vertical = 8.dp).semantics { heading() }, Alignment.Center) {
        Text(text, Modifier.background(noxxie.fill, CircleShape).padding(12.dp, 2.dp), MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp, lineHeight = 20.sp, fontWeight = FontWeight.Bold)
    } else Row(Modifier.fillMaxWidth().padding(16.dp, 8.dp).semantics { heading() }, Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Box(Modifier.weight(1f).height(1.dp).background(noxxie.line))
        Text(text, color = noxxie.subtle, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold)
        Box(Modifier.weight(1f).height(1.dp).background(noxxie.line))
    }

/** Linha vermelha antes da primeira mensagem não lida. */
@Composable
private fun NewMessagesDivider() = Row(Modifier.fillMaxWidth().padding(16.dp, 10.dp, 16.dp, 6.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
    Box(Modifier.weight(1f).height(2.dp).background(noxxie.danger, CircleShape))
    Text("Novas mensagens", Modifier.background(noxxie.danger, CircleShape).padding(10.dp, 2.dp), Color.White, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.Bold)
}

@Composable
private fun MessageRow(item: ChatItem, serverId: String?, grouped: Boolean, highlighted: Boolean, onHold: () -> Unit, onReply: () -> Unit, onJump: (String) -> Unit, onReact: () -> Unit) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val message = item.message
    val sent = item.delivery == Delivery.SENT
    val punished = store.moderation.mine(serverId) != null
    val mentioned = message.mentions.any { it.id == store.me?.id } || "<@everyone>" in message.content
    var drag by remember { mutableFloatStateOf(0f) }
    val offset by animateFloatAsState(drag, label = "resposta")
    val limit = with(androidx.compose.ui.platform.LocalDensity.current) { 72.dp.toPx() }
    val shade = when { highlighted -> noxxie.brandSoft; mentioned -> noxxie.brandSoft.copy(alpha = .45f); else -> Color.Transparent }

    Box {
        // Arrastar para a esquerda responde, como em outros apps de conversa.
        if (offset < -8) Icon(Icons.AutoMirrored.Rounded.Reply, null, Modifier.align(Alignment.CenterEnd).padding(end = 20.dp).graphicsLayer { alpha = (-offset / limit).coerceIn(0f, 1f) }, noxxie.brandText)
        Row(
            Modifier.fillMaxWidth().offset { IntOffset(offset.roundToInt(), 0) }
                .draggable(rememberDraggableState { drag = (drag + it).coerceIn(-limit * 1.2f, 0f) }, Orientation.Horizontal, enabled = sent, onDragStopped = { if (drag <= -limit) onReply(); drag = 0f })
                .background(shade)
                .combinedClickable(onLongClickLabel = "Ações da mensagem", onLongClick = onHold, onClickLabel = null) {}
                .graphicsLayer { alpha = if (item.delivery == Delivery.SENDING) .55f else 1f }
                .padding(start = 16.dp, end = 16.dp, top = if (grouped) 2.dp else 10.dp, bottom = 2.dp),
        ) {
            Box(Modifier.width(54.dp)) { if (!grouped) Avatar(message.author, 42.dp, modifier = Modifier.clip(CircleShape).clickable(onClickLabel = "Ver perfil") { nav.navigate(Profile(message.author.id, serverId)) }) }
            Column(Modifier.weight(1f), Arrangement.spacedBy(4.dp)) {
                message.replyTo?.let { quoted ->
                    Row(Modifier.clickable(!quoted.deleted) { onJump(quoted.id) }.height(IntrinsicSize.Min), Arrangement.spacedBy(8.dp)) {
                        Box(Modifier.width(3.dp).fillMaxHeight().background(noxxie.brandText, CircleShape))
                        Text(
                            if (quoted.deleted) "Mensagem original excluída" else if (quoted.author?.let { store.isBlocked(it.id) } == true) "Mensagem de alguém que você bloqueou." else "${quoted.author?.name.orEmpty()}: " + mentionText(quoted.content, quoted.mentions).ifEmpty { "Anexo" }, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                if (!grouped) Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(if (message.author.removed) "Usuário removido" else message.author.name, Modifier.weight(1f, false), memberColor(serverId, message.author.id), style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if ((if (message.author.id == store.me?.id) store.me ?: message.author else message.author).showsProBadge(ProBadgePlace.MESSAGES)) ProBadge(9.sp)
                    TimeoutPill(message.author.id, serverId)
                    Text(clock(message.createdAt), color = noxxie.subtle, style = MaterialTheme.typography.labelSmall)
                    if (message.pinnedAt != null) Icon(Icons.Rounded.PushPin, "Fixada", Modifier.size(14.dp), noxxie.subtle)
                }
                if (message.content.isNotEmpty()) Text(messageText(message.content, message.mentions, store.me?.id), style = MaterialTheme.typography.bodyLarge)
                if (message.editedAt != null) Text("editada", color = noxxie.subtle, style = MaterialTheme.typography.labelSmall)
                if ("invite=" in message.content) inviteCode(message.content)?.let { InviteCard(it) }
                MessageAttachments(message.attachments)
                message.linkPreview?.let { LinkCard(it, message.editedAt ?: message.createdAt) }
                if (message.reactions.isNotEmpty()) FlowRow(Modifier.padding(vertical = 4.dp), Arrangement.spacedBy(6.dp), Arrangement.spacedBy(6.dp)) {
                    message.reactions.forEach { reaction ->
                        val mine = store.me?.id in reaction.users
                        Row(
                            Modifier.clip(CircleShape).background(if (mine) noxxie.brandSoft else MaterialTheme.colorScheme.surfaceContainerHigh)
                                .then(if (mine) Modifier.border(1.dp, noxxie.brandText, CircleShape) else Modifier)
                                .clickable(mine || !punished, onClickLabel = if (mine) "Remover sua reação" else "Reagir também") { store.react(message, reaction.emoji) }.heightIn(min = 34.dp).padding(horizontal = 12.dp),
                            Arrangement.spacedBy(6.dp), Alignment.CenterVertically,
                        ) { Text(reaction.emoji); Text("${reaction.count}", style = MaterialTheme.typography.labelMedium, color = if (mine) noxxie.brandText else MaterialTheme.colorScheme.onSurfaceVariant) }
                    }
                    if (!punished) Box(Modifier.clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainerHigh).clickable(onClick = onReact).size(44.dp, 34.dp), Alignment.Center) { Icon(Icons.Rounded.AddReaction, "Adicionar reação", Modifier.size(18.dp), noxxie.subtle) }
                }
                if (item.delivery == Delivery.FAILED) Row(Modifier.clipRow().clickable { item.draft?.let { store.deliver(message.channelId, it) } }.padding(vertical = 6.dp), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
                    Icon(Icons.Rounded.ErrorOutline, null, Modifier.size(16.dp), MaterialTheme.colorScheme.error)
                    Text(listOfNotNull("Não foi enviada.", item.refused?.why(store.server(serverId)?.name.orEmpty()), "Toque para tentar de novo.").joinToString(" "), color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
                }
            }
        }
    }
}

/** O nome usa a cor do cargo mais alto que tem cor. */
@Composable
fun memberColor(serverId: String?, userId: String): Color {
    val store = LocalStore.current
    val ink = MaterialTheme.colorScheme.onSurface
    val held = store.members[serverId]?.firstOrNull { it.user.id == userId }?.roles ?: return ink
    val color = store.roles[serverId].orEmpty().filter { it.id in held && it.color != null }.maxByOrNull { it.position }?.color
    return roleColor(color, MaterialTheme.colorScheme.surface.luminance() < .5f, ink)
}

@Composable
private fun InviteCard(code: String) {
    val store = LocalStore.current
    val nav = LocalNav.current
    var failed by remember(code) { mutableStateOf(false) }
    val invite by produceState<Invite?>(null, code) { try { value = store.api.previewInvite(code) } catch (error: CancellationException) { throw error } catch (_: Exception) { failed = true } }
    Surface(Modifier.widthIn(max = 340.dp), MaterialTheme.shapes.large, MaterialTheme.colorScheme.surfaceContainerHigh) {
        Row(Modifier.padding(12.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            val server = invite?.server
            if (server == null) Text(if (failed) "Convite inválido ou expirado." else "Carregando convite…", color = MaterialTheme.colorScheme.onSurfaceVariant)
            else {
                ServerIcon(server, 44.dp)
                Column(Modifier.weight(1f)) {
                    Text(server.name, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text("Convite para servidor", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                val inside = store.server(server.id) != null
                FilledTonalButton({ nav.navigate(if (inside) ServerHome(server.id) else AddServer(code)) }) { Text(if (inside) "Abrir" else "Entrar") }
            }
        }
    }
}

// ---- Escrever ----

@Composable
private fun Composer(channel: Channel, person: User?, reply: ChatMessage?, editing: ChatMessage?, onReplyDone: () -> Unit, onEditDone: () -> Unit, onReplyBack: (ChatMessage) -> Unit, onEditBack: (ChatMessage) -> Unit) {
    val store = LocalStore.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val people = channel.serverId?.let { id -> store.members[id].orEmpty().map { it.user } } ?: listOfNotNull(person, store.me)
    val everyone = channel.serverId?.let { store.can(it, Permission.MENTION_EVERYONE) } == true
    var text by rememberSaveable(channel.id, stateSaver = TextFieldValue.Saver) { mutableStateOf(TextFieldValue()) }
    val tray = viewModel { DraftTray() }
    val files = tray.files
    var sheet by remember { mutableStateOf<String?>(null) }
    var typedAt by remember { mutableLongStateOf(0L) }
    val focus = remember { androidx.compose.ui.focus.FocusRequester() }
    val keyboard = androidx.compose.ui.platform.LocalSoftwareKeyboardController.current

    LaunchedEffect(editing?.id) { editing?.let { val shown = mentionText(it.content, it.mentions); text = TextFieldValue(shown, TextRange(shown.length)); focus.requestFocus(); keyboard?.show() } }
    LaunchedEffect(reply?.id) { if (reply != null) { focus.requestFocus(); keyboard?.show() } }

    fun attach(uris: List<Uri>) = tray.add(context, store, uris)
    val photos = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(MediaUpload.MAX_FILES)) { attach(it) }
    val documents = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { attach(it) }
    val camera = rememberCamera { uri, file -> tray.add(context, store, listOf(uri), file) }

    // Ao editar não há rascunho de prévia: a API refaz a prévia se o link mudar.
    val link = remember(text.text, editing == null) { if (editing == null) LinkPreview.firstLink(text.text) else null }
    val preview by produceState<LinkPreview?>(null, link) {
        value = null
        if (link != null) { delay(600); value = store.api.linkPreview(link)?.takeIf { it.kind != LinkKind.LOADING } }
    }
    // O link de que a pessoa tirou a prévia. Trocar o link traz a prévia de volta.
    var bare by rememberSaveable(channel.id) { mutableStateOf<String?>(null) }

    // O texto que o filtro do servidor recusou volta para o campo, se a pessoa não começou outro.
    var refusal by remember(channel.id) { mutableStateOf<RefusedText?>(null) }
    // O aviso é da mensagem nova ou da edição que voltou, não de outra que a pessoa abriu depois.
    val warning = refusal?.takeIf { it.message.id == editing?.id || (!it.edit && editing == null) }
    val refused = store.moderation.refused?.takeIf { it.message.channelId == channel.id }
    LaunchedEffect(refused) {
        if (refused == null) return@LaunchedEffect
        store.moderation.refused = null
        if (text.text.isNotBlank() || files.isNotEmpty() || editing != null) {
            if (refused.edit) store.notify("Não salvamos a edição: foi recusada pelas regras do servidor. ${refused.match.why(store.server(channel.serverId)?.name.orEmpty())}")
            return@LaunchedEffect
        }
        val message = refused.message
        refusal = refused
        if (refused.edit) return@LaunchedEffect onEditBack(message)
        store.takeBack(message)
        val shown = mentionText(message.content, people)
        text = TextFieldValue(shown, TextRange(shown.length))
        tray.restore(store, message.attachments.map { CloudFile(it.id, it.filename, it.url, it.size, it.contentType.orEmpty(), it.width, it.height, message.createdAt) })
        if (!refused.linkPreview) bare = LinkPreview.firstLink(shown)
        if (reply == null) message.replyTo?.let { quoted -> store.chats[channel.id]?.items?.firstOrNull { it.message.id == quoted.id }?.let { onReplyBack(it.message) } }
    }

    val body = text.text.trim()
    val ready = files.all { it.ready != null }
    val canSend = (body.isNotEmpty() || (editing == null && files.isNotEmpty())) && ready && body.length <= MAX_TEXT
    fun send() {
        if (!canSend) return
        val encoded = encodeMentions(body, people, everyone)
        if (editing != null) { if (encoded != editing.content || warning != null) store.editMessage(editing, encoded); onEditDone() }
        else { store.send(channel.id, encoded, files = files.mapNotNull { it.ready }, replyTo = reply, linkPreview = link == null || bare != link); tray.clear(); bare = null; onReplyDone() }
        text = TextFieldValue()
        refusal = null
    }
    fun insert(part: String) { text = TextFieldValue(text.text.replaceRange(text.selection.min, text.selection.max, part), TextRange(text.selection.min + part.length)) }

    Surface(color = MaterialTheme.colorScheme.background) {
        Column(Modifier.padding(12.dp, 0.dp, 12.dp, 16.dp)) {
            val query = mentionQuery(text.text, text.selection.start)
            if (query != null) {
                val matches = people.filter { p -> p.id != store.me?.id && fold(p.name).split(' ').plus(fold(p.name)).any { it.startsWith(fold(query)) } }.take(4)
                val all = everyone && ("everyone".startsWith(fold(query)) || "todos".startsWith(fold(query)))
                fun pick(name: String) { val start = text.selection.start - query.length; text = TextFieldValue(text.text.replaceRange(start, text.selection.start, "$name "), TextRange(start + name.length + 1)) }
                // Depois de escolher, "@Ana Souza " ainda casaria: some quando o nome está completo.
                if ((matches.isNotEmpty() && matches.none { query.trimEnd() == it.name }) || all) Surface(Modifier.fillMaxWidth().padding(bottom = 8.dp), MaterialTheme.shapes.large, MaterialTheme.colorScheme.surfaceContainerHigh) {
                    Column {
                        matches.forEach { Item(it.name, leading = { Avatar(it, 34.dp) }) { pick(it.name) } }
                        if (all) Item("@everyone", "Todos do servidor", Icons.Rounded.Campaign) { pick("everyone") }
                    }
                }
            }
            warning?.let { RefusedNotice(it.match, store.server(channel.serverId)?.name.orEmpty(), editing != null) }
            if (reply != null || editing != null) Row(Modifier.padding(start = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(if (editing != null) Icons.Rounded.Edit else Icons.AutoMirrored.Rounded.Reply, null, Modifier.size(18.dp), noxxie.brandText)
                Text(if (editing != null) "Editando mensagem" else "Respondendo a ${reply?.author?.name}", Modifier.weight(1f).padding(horizontal = 10.dp), style = MaterialTheme.typography.labelLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
                IconButton({ if (editing != null) { text = TextFieldValue(); refusal = null; onEditDone() } else onReplyDone() }) { Icon(Icons.Rounded.Close, "Cancelar") }
            }
            if (link != null && bare == link) LinkDraftRemoved { bare = null } else preview?.let { LinkDraft(it) { bare = link } }
            if (files.isNotEmpty() && editing == null) DraftRow(tray)
            Row(Modifier.padding(top = 8.dp), Arrangement.spacedBy(8.dp), Alignment.Bottom) {
                if (editing == null) BarButton(Icons.Rounded.Add, "Anexar foto, vídeo ou documento", size = 48.dp) { sheet = "attach" }
                Row(Modifier.weight(1f).clip(RoundedCornerShape(24.dp)).background(MaterialTheme.colorScheme.surfaceContainerHigh).heightIn(min = 48.dp).padding(start = 16.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                    BasicTextField(
                        text, {
                            text = it
                            val now = System.currentTimeMillis()
                            if (it.text.isNotBlank() && now - typedAt > 3_000) { typedAt = now; store.typing(channel.id) }
                        }, Modifier.weight(1f).padding(vertical = 12.dp).focusRequester(focus), maxLines = 6,
                        textStyle = TextStyle(color = MaterialTheme.colorScheme.onSurface, fontSize = 16.sp, lineHeight = 24.sp),
                        cursorBrush = SolidColor(Brand), keyboardOptions = KeyboardOptions(KeyboardCapitalization.Sentences),
                        decorationBox = { field ->
                            Box {
                                if (text.text.isEmpty()) Text(if (files.isNotEmpty() && editing == null) "Adicionar legenda" else if (person != null) "Escrever para ${person.name}" else "Escrever em ${channel.name}", color = noxxie.subtle, fontSize = 16.sp, lineHeight = 24.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                field()
                            }
                        },
                    )
                    if (body.isNotEmpty() || files.isNotEmpty()) BrandIconButton(if (editing != null) Icons.Rounded.Check else Icons.Rounded.ArrowUpward, if (editing != null) "Salvar" else MediaUpload.sendLabel(files.size), 40.dp, 20.dp, canSend, ::send)
                    else BarButton(Icons.Rounded.Mood, "Inserir emoji", size = 40.dp, iconSize = 22.dp) { sheet = "emoji" }
                }
            }
            if (body.length > MAX_TEXT - 200) Text("${body.length}/$MAX_TEXT", Modifier.padding(start = 72.dp, top = 4.dp), if (body.length > MAX_TEXT) MaterialTheme.colorScheme.error else noxxie.subtle, style = MaterialTheme.typography.bodySmall)
        }
    }
    when (sheet) {
        "emoji" -> EmojiSheet({ sheet = null }) { insert(it); sheet = null }
        "gif" -> GifSheet({ sheet = null }) { store.send(channel.id, "", it.choice(), replyTo = reply); onReplyDone(); sheet = null }
        "attach" -> MediaDrawer(
            files.size, { sheet = null },
            onPick = { sheet = null; attach(it) },
            onGallery = { sheet = null; photos.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo)) },
            onCamera = { sheet = null; camera(it) },
            onDocument = { sheet = null; documents.launch(arrayOf("*/*")) },
            onGif = { sheet = "gif" },
        )
    }
}

@Composable
private fun MessageSheet(message: ChatMessage, serverId: String?, onDismiss: () -> Unit, onReply: () -> Unit, onEdit: () -> Unit, onDelete: () -> Unit, onReport: () -> Unit, onMoreEmoji: () -> Unit) {
    val store = LocalStore.current
    val context = LocalContext.current
    val mine = message.author.id == store.me?.id
    val punished = store.moderation.mine(serverId) != null
    fun close(then: () -> Unit) { onDismiss(); then() }
    ModalBottomSheet(onDismiss) {
        Column(Modifier.padding(bottom = 24.dp)) {
            if (!punished) Row(Modifier.fillMaxWidth().padding(16.dp, 0.dp, 16.dp, 12.dp), Arrangement.SpaceBetween) {
                listOf("👍", "❤️", "😂", "🎉", "👀").forEach { emoji ->
                    Box(Modifier.size(52.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainerHighest).clickable(onClickLabel = "Reagir") { close { store.react(message, emoji) } }, Alignment.Center) { Text(emoji, style = MaterialTheme.typography.headlineSmall) }
                }
                Box(Modifier.size(52.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainerHighest).clickable { close(onMoreEmoji) }, Alignment.Center) { Icon(Icons.Rounded.Add, "Mais emojis") }
            }
            if (!punished) Item("Responder", icon = Icons.AutoMirrored.Rounded.Reply) { close(onReply) }
            if (message.content.isNotEmpty()) Item("Copiar texto", icon = Icons.Rounded.ContentCopy) { close { copy(context, mentionText(message.content, message.mentions)) } }
            if (mine && !punished && message.content.isNotEmpty()) Item("Editar mensagem", icon = Icons.Rounded.Edit) { close(onEdit) }
            if (serverId == null || store.can(serverId, Permission.PIN_MESSAGES)) Item(if (message.pinnedAt == null) "Fixar mensagem" else "Desafixar mensagem", icon = Icons.Rounded.PushPin) { close { store.pin(message) } }
            if (mine || (serverId != null && store.can(serverId, Permission.MANAGE_MESSAGES))) Item("Excluir mensagem", icon = Icons.Rounded.Delete, danger = true) { close(onDelete) }
            if (message.discordId == null && message.author.reportable(store.me)) Item("Denunciar mensagem", icon = Icons.Rounded.Flag, danger = true) { close(onReport) }
        }
    }
}

/** O seletor de emoji do próprio Android, com recentes e tons de pele. */
@Composable
fun EmojiSheet(onDismiss: () -> Unit, onPick: (String) -> Unit) {
    val pick by rememberUpdatedState(onPick)
    val style = if (MaterialTheme.colorScheme.surface.luminance() < .5f) android.R.style.Theme_DeviceDefault else android.R.style.Theme_DeviceDefault_Light
    ModalBottomSheet(onDismiss, sheetState = rememberModalBottomSheetState(true), sheetGesturesEnabled = false) {
        AndroidView({ context -> EmojiPickerView(android.view.ContextThemeWrapper(context, style)).apply { emojiGridColumns = 9; setOnEmojiPickedListener { pick(it.emoji) } } }, Modifier.fillMaxWidth().height(440.dp))
    }
}

@Composable
fun GifSheet(onDismiss: () -> Unit, onPick: (Gif) -> Unit) {
    val store = LocalStore.current
    var query by rememberSaveable { mutableStateOf("") }
    val gifs = remember { mutableStateListOf<Gif>() }
    var page by remember { mutableIntStateOf(1) }
    var more by remember { mutableStateOf(false) }
    var state by remember { mutableStateOf("Carregando GIFs…") }
    LaunchedEffect(query, page) {
        if (page == 1) { gifs.clear(); state = "Carregando GIFs…"; delay(350) }
        try {
            val result = store.api.gifs(query.trim(), page)
            gifs += result.results.filter { new -> gifs.none { it.id == new.id } }
            more = result.hasNext
            state = if (gifs.isEmpty()) "Nenhum GIF encontrado. Tente outras palavras." else ""
        } catch (error: CancellationException) { throw error } catch (error: Exception) { state = describe(error) }
    }
    ModalBottomSheet(onDismiss, sheetState = rememberModalBottomSheetState(true)) {
        Column(Modifier.fillMaxHeight(.85f).padding(horizontal = 12.dp)) {
            SearchField(query, "Buscar GIFs no Klipy") { query = it; page = 1 }
            if (state.isNotEmpty()) Text(state, Modifier.padding(16.dp), MaterialTheme.colorScheme.onSurfaceVariant)
            LazyVerticalStaggeredGrid(StaggeredGridCells.Fixed(2), Modifier.padding(top = 12.dp), verticalItemSpacing = 8.dp, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(gifs, { it.id }) { gif ->
                    AsyncImage(gif.thumbnail, gif.title.ifEmpty { "GIF sem título" }, Modifier.fillMaxWidth().aspectRatio(gif.width.coerceAtLeast(1).toFloat() / gif.height.coerceAtLeast(1)).clip(MaterialTheme.shapes.medium).background(MaterialTheme.colorScheme.surfaceContainerHighest).clickable { onPick(gif) }, contentScale = ContentScale.Crop)
                }
                item(span = StaggeredGridItemSpan.FullLine) { Column(horizontalAlignment = Alignment.CenterHorizontally) { if (more) TextButton({ page++ }) { Text("Carregar mais") }; Text("GIFs por KLIPY", Modifier.padding(12.dp), noxxie.subtle, style = MaterialTheme.typography.labelSmall) } }
            }
        }
    }
}

// ---- Detalhes, fixadas e pessoas ----

@Composable
fun ChatDetailsScreen(channelId: String) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val channel = store.channel(channelId) ?: return Loading()
    val serverId = channel.serverId ?: return
    var muting by remember { mutableStateOf(false) }
    Screen("Detalhes") {
        Scrolling {
            Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally) {
                Box(Modifier.size(80.dp).background(noxxie.brandSoft, MaterialTheme.shapes.extraLarge), Alignment.Center) { Icon(channelIcon(channel), null, Modifier.size(36.dp), noxxie.brandText) }
                Text(channel.name, style = MaterialTheme.typography.headlineSmall)
                Text(listOfNotNull(store.server(serverId)?.name, if (channel.private) "Canal privado" else null, if (channel.source == "discord") "Importado do Discord" else null).joinToString(" · "), color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Group {
                Item("Mensagens fixadas", icon = Icons.Rounded.PushPin, chevron = true) { nav.navigate(Pins(channelId)) }
                Item("Pessoas", icon = Icons.Rounded.Group, chevron = true) { nav.navigate(Members(serverId)) }
                Item("Convidar pessoas", icon = Icons.Rounded.PersonAdd, chevron = true) { nav.navigate(InvitePeople(serverId)) }
            }
            Group {
                val mute = channel.mute
                Item(if (mute == null) "Silenciar canal" else "Reativar notificações", mute?.let { m -> m.until?.let { "Silenciado até ${shortDate(it)}, ${clock(it)}" } ?: "Silenciado até você reativar" }, if (mute == null) Icons.Rounded.NotificationsOff else Icons.Rounded.NotificationsActive) { if (mute == null) muting = true else store.mute(channel, null) }
                if (store.can(serverId, Permission.MANAGE_CHANNELS)) Item("Editar canal", "Nome, quem pode ver e exclusão.", Icons.Rounded.Edit, chevron = true) { nav.navigate(ChannelSettings(channelId)) }
            }
        }
    }
    if (muting) ModalBottomSheet({ muting = false }) { Column(Modifier.padding(bottom = 24.dp)) { MUTES.forEach { (duration, label) -> Item("Silenciar $label") { store.mute(channel, duration); muting = false } } } }
}

@Composable
fun PinsScreen(channelId: String) {
    val store = LocalStore.current
    val nav = LocalNav.current
    var pins by rememberLoaded(channelId) { store.api.pins(channelId) }
    val channel = store.channel(channelId)
    val canPin = channel?.serverId?.let { store.can(it, Permission.PIN_MESSAGES) } ?: true
    Screen("Mensagens fixadas", store.dm(channelId)?.user?.name ?: channel?.name) {
        val all = pins ?: return@Screen Loading()
        if (all.isEmpty()) return@Screen Empty(Icons.Rounded.PushPin, "Nenhuma mensagem fixada", "Segure uma mensagem e escolha “Fixar mensagem” para guardá-la aqui.")
        LazyColumn(contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            items(all, { it.id }) { message ->
                Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainer) {
                    Column(Modifier.clickable(onClickLabel = "Ir para a mensagem") { nav.navigate(Chat(channelId, message.id)) { popUpTo<Chat> { inclusive = true } } }.padding(16.dp, 14.dp, 8.dp, 8.dp), Arrangement.spacedBy(8.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Avatar(message.author, 32.dp)
                            Text(message.author.name, Modifier.weight(1f).padding(horizontal = 10.dp), style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(shortDate(message.createdAt), Modifier.padding(end = 8.dp), noxxie.subtle, style = MaterialTheme.typography.labelSmall)
                        }
                        Text(messageText(message.content.ifEmpty { "Anexo" }, message.mentions, store.me?.id), Modifier.padding(end = 8.dp), maxLines = 6, overflow = TextOverflow.Ellipsis)
                        if (canPin) TextButton({ store.pin(message.copy(pinnedAt = message.pinnedAt ?: message.createdAt)); pins = all - message }, Modifier.align(Alignment.End)) { Text("Desafixar") }
                    }
                }
            }
        }
    }
}

@Composable
fun MembersScreen(serverId: String) {
    val store = LocalStore.current
    val nav = LocalNav.current
    var query by rememberSaveable { mutableStateOf("") }
    LaunchedEffect(serverId, store.attempt) { store.act { store.loadServer(serverId) } }
    Screen("Pessoas", store.server(serverId)?.name) {
        val all = store.members[serverId] ?: return@Screen Loading()
        val shown = all.filter { it.user.name.matches(query) }.sortedBy { fold(it.user.name) }
        val roles = store.roles[serverId].orEmpty().filter { !it.everyone }.sortedByDescending { it.position }
        val online = shown.filter { it.status != PresenceStatus.OFFLINE }
        // Cada pessoa aparece uma vez, no cargo mais alto dela.
        val byRole = online.groupBy { member -> roles.firstOrNull { it.id in member.roles } }
        val groups = roles.mapNotNull { role -> byRole[role]?.let { role.name to it } } + listOf("Online" to byRole[null].orEmpty(), "Offline" to (shown - online.toSet()))
        SearchField(query, "Buscar pessoas", Modifier.padding(16.dp, 8.dp)) { query = it }
        LazyColumn {
            if (shown.isEmpty()) item { Empty(Icons.Rounded.SearchOff, "Ninguém encontrado com esse nome") }
            groups.filter { it.second.isNotEmpty() }.forEach { (title, people) ->
                item(title) { Heading("$title · ${people.size}") }
                items(people, { it.user.id }) { member ->
                    Item(member.user.name, store.activities[member.user.id]?.let(::activityText), leading = { Avatar(member.user, status = member.status) }, trailing = if (member.owner) ({ Tag("Dono") }) else null, maxLines = 1) { nav.navigate(Profile(member.user.id, serverId)) }
                }
            }
        }
    }
}

fun activityText(activity: Activity) = when (activity.kind) {
    "playing" -> "Jogando ${activity.name}"
    "streaming" -> "Transmitindo ${activity.name}"
    "listening" -> "Ouvindo ${listOfNotNull(activity.details, activity.name).joinToString(" · ")}"
    "watching" -> "Assistindo ${activity.name}"
    "competing" -> "Competindo em ${activity.name}"
    else -> activity.name
}
