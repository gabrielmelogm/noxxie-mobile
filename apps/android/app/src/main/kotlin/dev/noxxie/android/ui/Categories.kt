package dev.noxxie.android.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Chat
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import dev.noxxie.android.data.Categories
import dev.noxxie.api.*
import kotlinx.serialization.Serializable

// Categorias de canais: a lista por grupos, a ordem e os formulários ("AndroidCategories" do protótipo).

@Serializable data class ChannelOrderRoute(val server: String)
/** [category] null para criar. */
@Serializable data class CategoryRoute(val server: String, val category: String? = null)

/** Os canais nos grupos das categorias; quem desenha cada canal é a tela do servidor. */
fun LazyListScope.categoryGroups(layout: ChannelLayout, manage: Boolean, categories: Categories, channel: @Composable (Channel) -> Unit) = layout.groups.forEach { group ->
    val category = group.category
    if (category != null) item(category.id) { CategoryHeader(category, group.channels) { categories.collapse(category, !category.collapsed) } }
    if (category?.collapsed == true) return@forEach
    if (category != null && group.channels.isEmpty()) item("${category.id}-vazia") {
        GroupFooter(if (manage) "Sem canais. Em Editar ordem, arraste um canal para cá." else "Sem canais.", Modifier.padding(bottom = 8.dp))
    }
    group.channels.forEach { item(it.id) { channel(it) } }
}

@Composable
private fun CategoryHeader(category: ChannelCategory, channels: List<Channel>, onToggle: () -> Unit) {
    val store = LocalStore.current
    val turn by animateFloatAsState(if (category.collapsed) -90f else 0f, label = "seta")
    Row(
        Modifier.fillMaxWidth().padding(top = 8.dp)
            .clickable(onClickLabel = if (category.collapsed) "Expandir" else "Recolher", onClick = onToggle)
            .semantics(mergeDescendants = true) { heading(); stateDescription = if (category.collapsed) "Recolhida" else "Expandida" }
            .heightIn(min = 48.dp).padding(start = 12.dp, end = 24.dp),
        Arrangement.spacedBy(8.dp), Alignment.CenterVertically,
    ) {
        Icon(Icons.Rounded.KeyboardArrowDown, null, Modifier.size(20.dp).rotate(turn), noxxie.brandText)
        Text(category.name, Modifier.weight(1f, false), noxxie.brandText, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
        if (category.private) Icon(Icons.Rounded.Lock, "Categoria privada", Modifier.size(14.dp), noxxie.subtle)
        if (category.collapsed) {
            Text(count(channels.size, "canal", "canais"), color = noxxie.subtle, style = MaterialTheme.typography.bodySmall)
            if (channels.any { it.mute == null && (store.unread[it.id]?.unread ?: 0) > 0 })
                Box(Modifier.size(8.dp).background(MaterialTheme.colorScheme.onSurface, CircleShape).semantics { contentDescription = "Novas mensagens" })
        }
    }
}

// ---- Ordem ----

/** A linha sendo arrastada, enquanto o dedo está na tela. */
private class RowDrag(private val list: LazyListState) {
    var id by mutableStateOf<String?>(null); private set
    /** O topo da linha, medido na área visível: rolar a lista não a tira de baixo do dedo. */
    private var top by mutableFloatStateOf(0f)
    private var height = 0
    private var from = 0
    var rows by mutableStateOf<List<ChannelLayout.Row>>(emptyList()); private set

    private fun visible(id: String?) = list.layoutInfo.visibleItemsInfo.firstOrNull { it.key == id }

    fun start(id: String, all: List<ChannelLayout.Row>) {
        val item = visible(id) ?: return
        rows = all; from = all.indexOfFirst { it.id == id }
        top = item.offset.toFloat(); height = item.size
        this.id = id
    }

    fun drag(by: Float) { top += by; settle() }

    /** Troca de lugar com a linha que está sob o meio da arrastada. */
    fun settle() {
        val id = id ?: return
        val middle = top + height / 2
        val over = list.layoutInfo.visibleItemsInfo.firstOrNull { middle >= it.offset && middle < it.offset + it.size && it.key != id } ?: return
        val to = rows.indexOfFirst { it.id == over.key }
        val now = rows.indexOfFirst { it.id == id }
        if (to < 0 || now < 0) return
        // A lista acompanha a primeira linha visível; se ela troca, a rolagem não pode ir junto.
        if (minOf(to, now) <= list.firstVisibleItemIndex) list.requestScrollToItem(list.firstVisibleItemIndex, list.firstVisibleItemScrollOffset)
        rows = rows.toMutableList().apply { add(to, removeAt(now)) }
    }

    fun shift(id: String) = if (id != this.id) 0f else visible(id)?.let { top - it.offset } ?: 0f

    /** Quanto rolar por quadro quando a linha encosta na borda. */
    fun edge(): Float {
        val info = list.layoutInfo
        val above = info.viewportStartOffset - top
        val below = top + height - info.viewportEndOffset
        return when { above > 0 -> -minOf(above, 24f); below > 0 -> minOf(below, 24f); else -> 0f }
    }

    /** De onde saiu e onde ficou. */
    fun drop(): Pair<Int, Int>? {
        val moved = id ?: return null
        id = null
        return from to rows.indexOfFirst { it.id == moved }
    }

    fun cancel() { id = null }
}

/** Arrasta canais e categorias pelas alças; cada mudança vai na hora. */
@Composable
fun ChannelOrderScreen(serverId: String) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val haptics = LocalHapticFeedback.current
    val server = store.server(serverId) ?: return Loading()
    val layout by rememberUpdatedState(store.categories.layout(serverId))
    val list = rememberLazyListState()
    val drag = remember { RowDrag(list) }
    val refused = rememberSaveable { store.categories.refused }
    var moved by rememberSaveable { mutableStateOf(false) }
    var actions by remember { mutableStateOf<ChannelCategory?>(null) }
    var deleting by remember { mutableStateOf<ChannelCategory?>(null) }
    LaunchedEffect(serverId, store.attempt) { if (store.members[serverId] == null) store.act { store.loadServer(serverId) } }

    fun perform(move: ChannelMove?) { if (move != null) { store.categories.move(serverId, move); moved = true } }
    fun finish() {
        nav.popBackStack()
        if (moved) store.act {
            store.categories.settled()
            // Se algo foi recusado, o aviso do erro já apareceu.
            if (store.categories.refused == refused) store.notify("Ordem salva. Todo mundo vê os canais nessa ordem, no computador e no celular.")
        }
    }
    LaunchedEffect(drag.id) {
        while (drag.id != null) {
            withFrameNanos { }
            val edge = drag.edge()
            if (edge != 0f && list.scrollBy(edge) != 0f) drag.settle()
        }
    }

    Screen("Editar ordem", server.name, actions = { CapsuleButton("Concluir") { finish() } }) {
        if (!store.can(serverId, Permission.MANAGE_CHANNELS)) return@Screen Empty(Icons.Rounded.Lock, "Sem permissão", "Seu cargo não permite gerenciar os canais deste servidor.")
        Text(
            "Arraste as alças para mudar a ordem. Uma categoria leva os canais junto. Todo mundo vê a nova ordem.",
            Modifier.fillMaxWidth().padding(16.dp, 4.dp, 16.dp, 12.dp), MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium,
        )
        LazyColumn(Modifier.fillMaxSize(), list, contentPadding = PaddingValues(bottom = 24.dp)) {
            itemsIndexed(if (drag.id != null) drag.rows else layout.rows, { _, row -> row.id }) { index, row ->
                val held = drag.id == row.id
                val name = when (row) { is ChannelLayout.Row.Header -> row.category.name; is ChannelLayout.Row.Item -> row.channel.name }
                Row(
                    Modifier.then(if (held) Modifier else Modifier.animateItem()).zIndex(if (held) 1f else 0f)
                        .graphicsLayer { translationY = drag.shift(row.id) }
                        .fillMaxWidth().background(if (held) noxxie.fillHover else MaterialTheme.colorScheme.background)
                        .heightIn(min = 56.dp).padding(start = if (row is ChannelLayout.Row.Item && row.channel.categoryId != null) 28.dp else 16.dp, end = 4.dp),
                    Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
                ) {
                    when (row) {
                        is ChannelLayout.Row.Header -> {
                            Text(row.category.name, Modifier.weight(1f, false), noxxie.brandText, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (row.category.private) Icon(Icons.Rounded.Lock, "Categoria privada", Modifier.size(14.dp), noxxie.subtle)
                            Text(count(row.count, "canal", "canais"), color = noxxie.subtle, style = MaterialTheme.typography.bodySmall)
                            Spacer(Modifier.weight(1f))
                            BarButton(Icons.Rounded.MoreHoriz, "Opções da categoria $name") { actions = row.category }
                        }
                        is ChannelLayout.Row.Item -> {
                            val icon = if (row.channel.private) Icons.Rounded.Lock else if (row.channel.type == ChannelType.VOICE) Icons.AutoMirrored.Rounded.VolumeUp else Icons.AutoMirrored.Rounded.Chat
                            Icon(icon, null, Modifier.size(22.dp), noxxie.subtle)
                            Text(name, Modifier.weight(1f), MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                    Box(
                        Modifier.size(48.dp).semantics {
                            contentDescription = if (row is ChannelLayout.Row.Header) "Mover a categoria $name" else "Mover $name"
                            // Quem usa leitor de tela move por estas ações.
                            customActions = listOf("Mover para cima" to -1, "Mover para baixo" to 1).mapNotNull { (label, direction) ->
                                layout.step(index, direction)?.let { move -> CustomAccessibilityAction(label) { perform(move); true } }
                            }
                        }.pointerInput(row.id) {
                            detectDragGestures(
                                onDragStart = { haptics.performHapticFeedback(HapticFeedbackType.LongPress); drag.start(row.id, layout.rows) },
                                onDragEnd = { drag.drop()?.let { (from, to) -> perform(layout.move(from, to)) } },
                                onDragCancel = { drag.cancel() },
                            ) { change, amount -> change.consume(); drag.drag(amount.y) }
                        },
                        Alignment.Center,
                    ) { Icon(Icons.Rounded.DragHandle, null, tint = noxxie.subtle) }
                }
            }
        }
    }

    actions?.let { category ->
        ModalBottomSheet({ actions = null }) {
            Column(Modifier.padding(bottom = 24.dp)) {
                Text(category.name, Modifier.padding(horizontal = 16.dp), style = MaterialTheme.typography.titleLarge)
                val size = layout.channels.count { it.categoryId == category.id }
                Text(listOfNotNull(count(size, "canal", "canais"), if (category.private) "privada" else null).joinToString(" · "), Modifier.padding(16.dp, 0.dp, 16.dp, 8.dp), noxxie.subtle, style = MaterialTheme.typography.bodyMedium)
                Item("Editar nome e acesso", "Renomear ou deixar privada", Icons.Rounded.Edit) { actions = null; nav.navigate(CategoryRoute(serverId, category.id)) }
                Item("Excluir categoria", "Escolha o que fazer com os canais", Icons.Rounded.Delete, danger = true) { actions = null; deleting = category }
            }
        }
    }
    deleting?.let { DeleteCategorySheet(it, layout.channels.filter { channel -> channel.categoryId == it.id }) { deleting = null } }
}

/** Pergunta se os canais da categoria vão junto. */
@Composable
private fun DeleteCategorySheet(category: ChannelCategory, channels: List<Channel>, onDismiss: () -> Unit) {
    val store = LocalStore.current
    val task = rememberTask()
    fun delete(everything: Boolean) = task(inline = true) {
        store.api.deleteCategory(category.id, everything)
        store.categories.load(category.serverId)
        onDismiss()
    }
    ModalBottomSheet({ if (!task.busy) onDismiss() }) {
        Column(Modifier.padding(bottom = 24.dp)) {
            Text("Excluir ${category.name}?", Modifier.padding(horizontal = 16.dp), style = MaterialTheme.typography.titleLarge)
            Text(
                if (channels.isEmpty()) "Ela está vazia. Nenhum canal é apagado."
                else "Ela tem ${count(channels.size, "canal", "canais")}: ${channels.joinToString { it.name }}. O que fazer com ${if (channels.size == 1) "ele" else "eles"}?",
                Modifier.padding(16.dp, 4.dp, 16.dp, 8.dp), MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium,
            )
            Item("Excluir só a categoria", if (channels.isEmpty()) null else "Os canais ficam sem categoria, no topo da lista, na mesma ordem.", Icons.Rounded.FolderOff, enabled = !task.busy) { delete(false) }
            if (channels.isNotEmpty()) Item("Excluir a categoria e os canais", "Apaga os canais e todas as mensagens deles. Não dá para desfazer.", Icons.Rounded.DeleteForever, danger = true, enabled = !task.busy) { delete(true) }
            task.error?.let { Text(it, Modifier.padding(16.dp, 8.dp), noxxie.dangerText, style = MaterialTheme.typography.bodyMedium) }
            TextButton(onDismiss, Modifier.align(Alignment.CenterHorizontally).padding(top = 8.dp), enabled = !task.busy) { Text("Cancelar") }
        }
    }
}

// ---- Criar e editar ----

@Composable
fun CategoryScreen(serverId: String, categoryId: String?) {
    val store = LocalStore.current
    val title = if (categoryId == null) "Criar categoria" else "Editar categoria"
    LaunchedEffect(serverId, store.attempt) { if (store.members[serverId] == null) store.act { store.loadServer(serverId) } }
    val server = store.server(serverId) ?: return Loading()
    val category = store.categories.of(serverId).firstOrNull { it.id == categoryId }
    val loaded by rememberLoaded(categoryId) { if (categoryId == null) ChannelAccess(false, emptyList(), emptyList()) else store.api.categoryAccess(categoryId) }
    Screen(title, server.name) {
        val access = loaded
        if (access == null || (categoryId != null && category == null)) Loading() else CategoryForm(serverId, category, access)
    }
}

@Composable
private fun CategoryForm(serverId: String, category: ChannelCategory?, access: ChannelAccess) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val task = rememberTask()
    var name by rememberSaveable { mutableStateOf(category?.name.orEmpty()) }
    var private by rememberSaveable { mutableStateOf(access.private) }
    val roles = remember { access.roles.toMutableStateList() }
    val people = remember { access.members.toMutableStateList() }
    val next = ChannelAccess(private, if (private) roles.toList() else emptyList(), if (private) people.toList() else emptyList())
    val changed = private != access.private || (private && (roles.toSet() != access.roles.toSet() || people.toSet() != access.members.toSet()))
    Scrolling {
        OutlinedTextField(
            name, { name = it.take(ChannelCategory.NAME_LIMIT) }, Modifier.fillMaxWidth(), label = { Text("Nome da categoria") }, singleLine = true, shape = MaterialTheme.shapes.medium,
            keyboardOptions = KeyboardOptions(KeyboardCapitalization.Sentences),
            supportingText = { Text("Aparece como título acima dos canais dela. Até ${ChannelCategory.NAME_LIMIT} caracteres.") },
        )
        AccessFields(serverId, private, { private = it }, roles, people, category = true)
        if (private) {
            val seen = store.members[serverId].orEmpty().count { it.owner || it.user.id in people || it.roles.any(roles::contains) || (category == null && it.user.id == store.me?.id) }
            Text("${count(seen, "pessoa vai", "pessoas vão")} ver esta categoria e os canais dela.", color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
        }
        if (category != null && changed) Text("Os canais desta categoria passam a seguir este acesso.", color = noxxie.warningText, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodyMedium)
        val renamed = name.trim() != category?.name
        BrandButton(if (category != null) "Salvar alterações" else if (private) "Criar categoria privada" else "Criar categoria", Modifier.fillMaxWidth(), name.isNotBlank() && (category == null || changed || renamed), task.busy) {
            task {
                if (category == null) store.api.createCategory(serverId, NewCategory(name.trim(), private, next.roles, next.members))
                // O acesso só vai quando muda: ele troca o de cada canal da categoria.
                else store.api.updateCategory(category.id, CategoryChanges(name.trim().takeIf { renamed }, next.takeIf { changed }))
                store.categories.load(serverId)
                nav.popBackStack()
            }
        }
    }
}
