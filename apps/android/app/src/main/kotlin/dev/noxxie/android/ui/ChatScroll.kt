package dev.noxxie.android.ui

import androidx.compose.animation.*
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowDownward
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.noxxie.android.data.*
import dev.noxxie.api.*
import kotlinx.coroutines.delay

/** Mensagens da borda em que a próxima página começa a carregar. */
private const val EDGE = 8

/** A posição da conversa na tela. A lista é invertida: o item 0 é o mais recente. */
@Stable
class ChatScroll(private val store: Store, private val channelId: String, private val list: LazyListState, private val landed: MutableState<String?>, private val slack: Int) {
    /** A lista já parou no lugar em que abriu; antes disso nada conta como lido. */
    val positioned get() = landed.value != null
    /** A mensagem aberta pela busca ou por uma resposta. */
    var highlighted by mutableStateOf<String?>(null); private set
    /** A mais de uma tela da mensagem mais recente. */
    var away by mutableStateOf(false); private set
    private var side by mutableStateOf(Side.VISIBLE)
    /** Uma rolagem do app em andamento. */
    private var moving = false
    /** Alturas já medidas, para saber a distância até o final. */
    private val heights = HashMap<Any, Int>()

    /** As mensagens enviadas pela chave do item. A posição não serve: logo depois de a lista mudar, a tela ainda tem a anterior. */
    private var sent: Pair<List<ChatItem>, Map<String, Long>> = emptyList<ChatItem>() to emptyMap()
    private fun sequenceOf(key: Any): Long? {
        val items = log?.items ?: return null
        if (sent.first !== items) sent = items to items.filter { it.delivery == Delivery.SENT }.associate { it.message.clientId to it.message.sequence }
        return sent.second[key]
    }

    private val log get() = store.chats[channelId]
    val guide get() = if (positioned) log?.batch?.guide(side) else null

    /** Item da lista de uma mensagem; com histórico por carregar abaixo, o item 0 é o aviso disso. */
    private fun indexOf(id: String): Int? {
        val log = log ?: return null
        val index = log.shown.indexOfFirst { it.message.id == id }
        return if (index < 0) null else log.shown.lastIndex - index + base(log)
    }
    private fun base(log: ChatLog) = if (log.hasNewer) 1 else 0

    suspend fun land(landing: Landing) {
        if (landed.value == landing.id) return
        moving = true
        try {
            when (val target = landing.target) {
                Landing.Target.End -> if (landing.animated) list.animateScrollToItem(0) else list.scrollToItem(0)
                Landing.Target.Unread -> {
                    val index = log?.firstUnread(store.me?.id)?.let { indexOf(it.id) }
                    // Perto do topo, com um pouco do que veio antes.
                    if (index == null) list.scrollToItem(0) else place(index, .12f, landing.animated)
                }
                is Landing.Target.Message -> {
                    val index = indexOf(target.id)
                    if (index != null) { place(index, .5f, landing.animated); highlighted = target.id }
                    else {
                        store.notify("Essa mensagem não está mais aqui.")
                        // O que veio logo depois dela.
                        val next = log?.shown?.firstOrNull { it.message.sequence > (target.id.toLongOrNull() ?: 0) }
                        next?.let { indexOf(it.message.id) }?.let { place(it, .5f, false) }
                    }
                }
            }
        } finally {
            moving = false
            landed.value = landing.id
            report()
        }
    }

    /** Deixa [index] a uma fração da altura da tela, a partir do topo. */
    private suspend fun place(index: Int, fraction: Float, animated: Boolean) {
        fun offset(): Int {
            val info = list.layoutInfo
            val height = info.visibleItemsInfo.firstOrNull { it.index == index }?.size ?: 0
            // A lista cresce de baixo para cima: o deslocamento negativo sobe o item.
            return -((info.viewportSize.height - height) * (1 - fraction)).toInt().coerceAtLeast(0)
        }
        if (animated) list.animateScrollToItem(index, offset()) else list.scrollToItem(index)
        // Com o item medido, a posição fica exata.
        list.scrollToItem(index, offset())
    }

    /** Uma mensagem nova chegou com a pessoa no final, ou ela enviou uma. */
    suspend fun follow() {
        if (!positioned) return
        moving = true
        try { list.animateScrollToItem(0) } finally { moving = false; report() }
    }

    suspend fun clearHighlight() {
        if (highlighted == null) return
        delay(3_000)
        highlighted = null
    }

    suspend fun loadNewer() {
        if (!positioned) return
        val added = store.loadNewer(channelId)
        // No aviso de carregamento, a lista ficaria presa ao fundo e pularia a página inteira.
        if (added > 0 && list.firstVisibleItemIndex == 0) list.requestScrollToItem(added + (log?.let(::base) ?: 0))
    }

    /** Lê a posição da lista: final, guia e o que já passou pela tela. */
    fun report() {
        val log = log ?: return
        val info = list.layoutInfo
        val visible = info.visibleItemsInfo
        if (visible.isEmpty()) return
        visible.forEach { heights[it.key] = it.size }
        val bottom = visible.first()
        away = awayFromEnd(distance(visible.sumOf { it.size } / visible.size), info.viewportSize.height, log.hasNewer)
        val atEnd = bottom.key == log.shown.lastOrNull()?.message?.clientId && -bottom.offset <= slack
        // Uma mensagem nova afasta o final por um instante, até a lista acompanhar.
        if (atEnd || !moving) store.atEnd = atEnd
        if (!positioned || moving) return
        val ids = visible.mapNotNull { sequenceOf(it.key) }
        log.batch?.let { side = it.side(log.firstUnread(store.me?.id)?.sequence, log.unreadStartsAbove, if (ids.isEmpty()) null else ids.min()..ids.max()) }
        if (atEnd && !log.hasNewer) return store.reachedEnd(channelId)
        // A mais nova com o fim já na tela.
        visible.filter { it.offset >= -1 }.firstNotNullOfOrNull { sequenceOf(it.key) }?.let { store.seen(channelId, it) }
    }

    /** Pixels abaixo da tela; para assim que passa de uma tela. */
    private fun distance(average: Int): Int {
        val first = list.layoutInfo.visibleItemsInfo.first()
        var total = -first.offset
        val log = log ?: return total
        val shown = log.shown
        for (index in first.index - 1 downTo 0) {
            if (total > list.layoutInfo.viewportSize.height) break
            total += shown.getOrNull(shown.lastIndex - (index - base(log)))?.let { heights[it.message.clientId] } ?: average
        }
        return total
    }
}

/** Abre a conversa no lugar certo e acompanha a rolagem. */
@Composable
fun rememberChatScroll(channelId: String, focus: String?, list: LazyListState): ChatScroll {
    val store = LocalStore.current
    val landed = rememberSaveable(channelId) { mutableStateOf<String?>(null) }
    val slack = with(LocalDensity.current) { 24.dp.roundToPx() }
    val scroll = remember(channelId, list) { ChatScroll(store, channelId, list, landed, slack) }
    val log = store.chats[channelId]

    LaunchedEffect(channelId, store.attempt) {
        // Voltando de outra tela, a conversa continua onde estava.
        if (scroll.positioned && store.chats[channelId]?.loaded == true) store.act { store.catchUp(channelId) }
        else store.act { store.openChat(channelId, focus) }
    }
    LaunchedEffect(log?.landing) { log?.landing?.let { scroll.land(it) } }
    var followed by remember(channelId) { mutableIntStateOf(log?.follow ?: 0) }
    LaunchedEffect(log?.follow) {
        val tick = log?.follow ?: return@LaunchedEffect
        if (tick != followed) { followed = tick; scroll.follow() }
    }
    LaunchedEffect(scroll.highlighted) { scroll.clearHighlight() }
    // Cada passo da rolagem, cada mudança da lista e a volta ao app.
    LaunchedEffect(scroll, store.foreground, log?.items, log?.batch) { snapshotFlow { list.layoutInfo }.collect { scroll.report() } }

    val newer by remember(scroll) { derivedStateOf { scroll.positioned && list.firstVisibleItemIndex <= EDGE } }
    LaunchedEffect(newer, log?.hasNewer, log?.items?.size, store.attempt) {
        if (newer && log?.hasNewer == true) store.act { scroll.loadNewer() }.join()
    }
    DisposableEffect(channelId) { onDispose { store.atEnd = false } }
    return scroll
}

/** As guias até a primeira não lida e o botão que volta ao final. */
@Composable
fun BoxScope.ChatScrollTools(channelId: String, scroll: ChatScroll) {
    val store = LocalStore.current
    val task = rememberTask()
    val log = store.chats[channelId]
    val guide = scroll.guide
    val count = log?.batch?.count ?: 0
    val label = if (count >= UNREAD_CAP) "100+ novas mensagens" else "$count novas mensagens"

    AnimatedVisibility(guide == Guide.TOP, Modifier.align(Alignment.TopCenter), fadeIn() + slideInVertically { -it }, fadeOut() + slideOutVertically { -it }) {
        val since = log?.firstUnread(store.me?.id)?.createdAt?.let { if (day(it) == java.time.LocalDate.now()) clock(it) else "${shortDate(it)}, ${clock(it)}" }
        Surface(Modifier.padding(12.dp, 8.dp).fillMaxWidth(), CircleShape, MaterialTheme.colorScheme.surfaceContainerHighest, shadowElevation = 3.dp) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Row(
                    Modifier.weight(1f).clip(CircleShape).clickable(!task.busy, "Ir para a primeira não lida", Role.Button) { task { store.goToUnread(channelId) } }.heightIn(min = 48.dp).padding(start = 16.dp, end = 8.dp),
                    Arrangement.spacedBy(8.dp), Alignment.CenterVertically,
                ) {
                    Icon(Icons.Rounded.ArrowUpward, null, Modifier.size(18.dp), noxxie.brandText)
                    Text(if (since != null) "$label desde $since" else label, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold)
                }
                TextButton({ task { store.markAllRead(channelId) } }, Modifier.heightIn(min = 48.dp), !task.busy) { Text("Marcar lida") }
            }
        }
    }
    AnimatedVisibility(guide == Guide.BOTTOM, Modifier.align(Alignment.BottomCenter), fadeIn() + slideInVertically { it }, fadeOut() + slideOutVertically { it }) {
        // Deixa livre o botão de ir ao final.
        Surface({ task { store.goToUnread(channelId) } }, Modifier.padding(horizontal = 76.dp, vertical = 16.dp), shape = CircleShape, color = MaterialTheme.colorScheme.primary, contentColor = MaterialTheme.colorScheme.onPrimary, shadowElevation = 3.dp) {
            Row(Modifier.heightIn(min = 48.dp).padding(horizontal = 18.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
                Text(label, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.Bold)
                Icon(Icons.Rounded.ArrowDownward, null, Modifier.size(18.dp))
            }
        }
    }
    AnimatedVisibility(scroll.positioned && (scroll.away || log?.hasNewer == true), Modifier.align(Alignment.BottomEnd), fadeIn() + scaleIn(), fadeOut() + scaleOut()) {
        FilledIconButton(
            { task { store.goToEnd(channelId) } }, Modifier.padding(16.dp).size(48.dp), shape = RoundedCornerShape(16.dp),
            colors = IconButtonDefaults.filledIconButtonColors(MaterialTheme.colorScheme.surfaceContainerHighest, MaterialTheme.colorScheme.onSurface),
        ) { Icon(Icons.Rounded.ArrowDownward, "Ir para o final") }
    }
}
