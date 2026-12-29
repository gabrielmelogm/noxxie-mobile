package dev.noxxie.android.ui

import android.content.Context
import android.graphics.SurfaceTexture
import android.view.TextureView
import androidx.compose.animation.core.animateOffsetAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.awaitLongPressOrCancellation
import androidx.compose.foundation.gestures.drag
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.zIndex
import dev.noxxie.android.data.Call
import dev.noxxie.api.*
import java.util.concurrent.CountDownLatch
import kotlin.math.roundToInt
import org.webrtc.EglBase
import org.webrtc.EglRenderer
import org.webrtc.GlRectDrawer
import org.webrtc.ThreadUtils
import org.webrtc.VideoFrame
import org.webrtc.VideoSink
import org.webrtc.VideoTrack

private const val AVATAR = 48f
private const val ZONE = 76f
private const val NOT_PRIVATE = "Não é privado: todos na sala recebem o áudio, só que mais baixo."
private const val HOW_LOUD = "Na mesma mesa, todo mundo se ouve no mesmo volume. As outras mesas ficam mais baixas conforme a distância, até 15%."

/** "Grade | Modo mesa" para quem gerencia os canais; para os outros, quem ligou. */
@Composable
fun TableModeSwitch(call: Call, room: Channel) {
    val store = LocalStore.current
    val task = rememberTask()
    var asking by remember { mutableStateOf(false) }
    val server = room.serverId ?: return
    val on = call.table != null
    // Um servidor antigo não manda o campo: nada aparece.
    val known = (store.channels[server]?.firstOrNull { it.id == room.id } ?: room).tableMode != null
    fun turn(value: Boolean) = task { call.setTableMode(room.id, value) }
    if (known && store.can(server, Permission.MANAGE_CHANNELS)) {
        Row(Modifier.fillMaxWidth().padding(bottom = 12.dp).background(MaterialTheme.colorScheme.surfaceContainerHigh, CircleShape).padding(4.dp)) {
            Option("Grade", Icons.Rounded.GridView, !on, !task.busy) { if (on) turn(false) }
            Option("Modo mesa", Icons.Rounded.TableRestaurant, on, !task.busy) { if (!on) asking = true }
        }
    } else call.table?.let { table ->
        Box(Modifier.fillMaxWidth().padding(bottom = 12.dp), Alignment.Center) {
            Row(Modifier.background(MaterialTheme.colorScheme.surfaceContainerHigh, CircleShape).padding(14.dp, 8.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
                Icon(Icons.Rounded.TableRestaurant, null, Modifier.size(18.dp), noxxie.brandText)
                Text(table.by?.let { "Modo mesa ligado por ${it.name}" } ?: "Modo mesa ligado", style = MaterialTheme.typography.labelLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
    if (asking) EnableSheet({ asking = false }) { asking = false; turn(true) }
}

@Composable
private fun RowScope.Option(label: String, icon: ImageVector, selected: Boolean, enabled: Boolean, onClick: () -> Unit) {
    val color = if (selected) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurfaceVariant
    Row(
        Modifier.weight(1f).clip(CircleShape).background(if (selected) MaterialTheme.colorScheme.primaryContainer else Color.Transparent)
            .selectable(selected, enabled, Role.RadioButton, onClick = onClick).heightIn(min = 40.dp).padding(horizontal = 10.dp),
        Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), Alignment.CenterVertically,
    ) {
        Icon(icon, null, Modifier.size(18.dp), color)
        Text(label, color = color, style = MaterialTheme.typography.labelLarge, maxLines = 1)
    }
}

/** "Ligar o modo mesa?": vale para todos e não é privado. */
@Composable
private fun EnableSheet(onDismiss: () -> Unit, onConfirm: () -> Unit) = ModalBottomSheet(onDismiss, sheetState = rememberModalBottomSheetState(true)) {
    Column(Modifier.verticalScroll(rememberScrollState()).padding(24.dp, 0.dp, 24.dp, 24.dp), Arrangement.spacedBy(16.dp)) {
        Text("Ligar o modo mesa?", Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineSmall)
        listOf(
            Icons.Rounded.Groups to "Vale para todo mundo na sala, até alguém com permissão desligar.",
            Icons.AutoMirrored.Rounded.VolumeUp to HOW_LOUD,
            Icons.Rounded.Info to NOT_PRIVATE,
        ).forEach { (icon, text) ->
            Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                Icon(icon, null, Modifier.size(22.dp), noxxie.brandText)
                Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
            }
        }
        Column(Modifier.padding(top = 4.dp), Arrangement.spacedBy(8.dp)) {
            Button(onConfirm, Modifier.fillMaxWidth().heightIn(min = 48.dp)) { Text("Ligar para a sala") }
            TextButton(onDismiss, Modifier.fillMaxWidth().heightIn(min = 48.dp)) { Text("Agora não") }
        }
    }
}

private sealed interface Target {
    data class Seat(val seat: TableSeat) : Target
    data class New(val number: Int) : Target
    data object Full : Target
}

/** Fechada nesta sessão, sem "Não mostrar novamente". */
private var tipClosed by mutableStateOf(false)

/**
 * O salão: mesas uma embaixo da outra. Segurar o próprio avatar e arrastar troca de cadeira;
 * soltar na área tracejada cria uma mesa. [area]: onde a chamada rola, para rolar sozinha
 * quando o dedo chega perto da borda.
 */
@Composable
fun TableHall(call: Call, scroll: ScrollState, area: () -> Rect, onOpen: (VoiceParticipant) -> Unit) {
    val store = LocalStore.current
    val people = call.participants
    val me = people.firstOrNull { it.peerId == call.peerId }
    val taken = people.filter { it.peerId != call.peerId }.map { it.seat }
    /** A tela ou a câmera aberta em tela cheia. */
    var zoomed by remember { mutableStateOf<Zoom?>(null) }

    val table = me?.seat?.table
    var last by remember { mutableStateOf(table) }
    LaunchedEffect(table) {
        val before = last
        last = table
        if (before == null || table == null || before == table) return@LaunchedEffect
        store.notify(
            if (table != 1 && taken.none { it?.table == table }) "Você criou a Mesa $table e sentou nela. Quem quiser conversar com você é só arrastar o avatar para lá."
            else "Você sentou na Mesa $table.",
        )
    }

    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        val shared = people.firstNotNullOfOrNull { p -> call.screens[p.peerId]?.let { p to it } }
        shared?.let { (person, track) ->
            Box(Modifier.fillMaxWidth().height(210.dp).clip(RoundedCornerShape(22.dp)).background(Color.Black).clickable(onClickLabel = "Ampliar a tela de ${person.user.name}") { zoomed = Zoom(person.peerId, true) }) {
                FittedVideo(track)
                Text("Tela de ${person.user.name}", Modifier.align(Alignment.BottomStart).padding(8.dp).background(Color(0x99000000), CircleShape).padding(8.dp, 3.dp), Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            }
        }
        if (store.me?.tableTipHidden != true && !tipClosed) Tip(shared != null)
        BoxWithConstraints(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(22.dp))) {
            val layout = remember(taken, me?.seat, maxWidth) { TableMode.Layout(TableMode.tables(taken + me?.seat), maxWidth.value) }
            Hall(call, layout, taken, me, scroll, area) { person ->
                if (person.peerId == call.peerId) Unit
                else if (call.cameras[person.peerId] != null) zoomed = Zoom(person.peerId, false)
                else onOpen(person)
            }
        }
    }
    zoomed?.let { zoom ->
        val person = people.firstOrNull { it.peerId == zoom.peerId }
        val track = (if (zoom.screen) call.screens else call.cameras)[zoom.peerId]
        if (person == null || track == null) LaunchedEffect(zoom) { zoomed = null }
        else Zoomed(person, track, zoom.screen, { zoomed = null }) { zoomed = null; onOpen(person) }
    }
}

private data class Zoom(val peerId: String, val screen: Boolean)

@Composable
private fun Hall(
    call: Call, layout: TableMode.Layout, taken: List<TableSeat?>, me: VoiceParticipant?,
    scroll: ScrollState, area: () -> Rect, onOpen: (VoiceParticipant) -> Unit,
) {
    val density = LocalDensity.current
    val haptic = LocalHapticFeedback.current
    /** Onde está o dedo, em dp dentro do salão, com o próprio avatar seguro. */
    var held by remember { mutableStateOf<Offset?>(null) }
    var place by remember { mutableStateOf<LayoutCoordinates?>(null) }

    fun target(at: Offset): Target =
        if (at.y >= layout.height) TableMode.newTable(taken)?.let(Target::New) ?: Target.Full
        else layout.nearest(at.x, at.y, taken)?.let(Target::Seat) ?: Target.Full

    val mine by rememberUpdatedState(layout.chair(me?.seat))
    val drop by rememberUpdatedState { at: Offset ->
        when (val target = target(at)) {
            is Target.Seat -> if (target.seat != me?.seat) call.sit(target.seat)
            is Target.New -> call.newTable()
            Target.Full -> Unit
        }
    }
    // Perto da borda, rola enquanto o avatar está seguro; o salão anda sob o dedo.
    LaunchedEffect(held != null) {
        while (held != null) {
            withFrameNanos { }
            val at = held ?: break
            val box = place?.takeIf { it.isAttached } ?: continue
            val y = box.localToRoot(Offset(0f, at.y * density.density)).y
            val edge = 72 * density.density
            val pull = when {
                y > area().bottom - edge -> (y - area().bottom + edge) / edge
                y < area().top + edge -> (y - area().top - edge) / edge
                else -> continue
            }.coerceIn(-1f, 1f)
            val moved = scroll.dispatchRawDelta(pull * 9 * density.density)
            held = held?.let { it.copy(y = it.y + moved / density.density) }
        }
    }

    val aim = held?.let(::target)
    val next = when (aim) {
        is Target.Seat -> aim.seat
        is Target.New -> TableSeat(aim.number, 0)
        else -> null
    }
    val volumes = TableMode.volumes(call.participants, call.peerId, next)
    val line = MaterialTheme.colorScheme.onSurface
    Box(
        Modifier.fillMaxWidth().height((layout.height + ZONE).dp).onGloballyPositioned { place = it }.pointerInput(Unit) {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false)
                val chair = mine ?: return@awaitEachGesture
                val start = down.position / density.density
                if ((start - Offset(chair.x, chair.y)).getDistance() > 32) return@awaitEachGesture
                val press = awaitLongPressOrCancellation(down.id) ?: return@awaitEachGesture
                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                held = press.position / density.density
                var travelled = false
                val finished = try {
                    drag(press.id) { change ->
                        val at = change.position / density.density
                        if ((at - start).getDistance() > 8) travelled = true
                        held = at
                        change.consume()
                    }
                } catch (error: kotlinx.coroutines.CancellationException) {
                    held = null
                    throw error
                }
                val at = held
                held = null
                // Solto sem sair do lugar, ou interrompido: não muda nada.
                if (finished && travelled && at != null) drop(at)
            }
        },
    ) {
        layout.tables.forEach { table ->
            val here = table.number == (if (aim == null) me?.seat?.table else next?.table)
            Box(
                Modifier.at(table.x, table.y).size(table.width.dp, table.height.dp)
                    .background(Brush.linearGradient(listOf(Color(0xFF6B4A2E), Color(0xFF4B321E), Color(0xFF3D2817))), CircleShape)
                    .then(if (here) Modifier.border(2.dp, noxxie.speaking, CircleShape) else Modifier),
                Alignment.Center,
            ) { Text("Mesa ${table.number}", Modifier.semantics { heading() }, Color.White, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold) }
        }
        val occupied = call.participants.map { it.seat }
        layout.chairs.filter { it.seat !in occupied }.forEach { chair ->
            val lit = aim == Target.Seat(chair.seat)
            Box(
                Modifier.at(chair.x, chair.y).size(44.dp).clip(CircleShape).background(if (lit) noxxie.speaking.copy(alpha = .2f) else Color.Transparent)
                    .dashed(if (lit) noxxie.speaking else line.copy(alpha = .25f), 22.dp, solid = lit)
                    // O TalkBack troca de mesa pelas ações do próprio avatar.
                    .clearAndSetSemantics { }.clickable { call.sit(chair.seat) },
            )
        }
        Zone(call, layout, aim, held != null, taken)
        call.participants.forEach { person ->
            key(person.peerId) {
                val chair = layout.chair(person.seat)
                if (chair != null) {
                    val self = person.peerId == call.peerId
                    val finger = held.takeIf { self }
                    val spot by animateOffsetAsState(finger ?: Offset(chair.x, chair.y), if (finger != null) snap() else tween(250), label = "cadeira")
                    Seated(person, call, self, chair.above, volumes[person.peerId] ?: 1.0, finger != null,
                        Modifier.zIndex(if (finger != null) 2f else 1f).at(spot.x, spot.y),
                        if (self) seatActions(call, layout, taken) else emptyList()) { onOpen(person) }
                }
            }
        }
        val finger = held
        val text = aim?.let { bubble(it, call) }
        if (finger != null && text != null) Text(
            text,
            Modifier.zIndex(3f).at(finger.x.coerceIn(110f, maxOf(110f, layout.tables.first().x * 2 - 110)), finger.y - 58).background(MaterialTheme.colorScheme.primaryContainer, CircleShape).padding(12.dp, 6.dp),
            MaterialTheme.colorScheme.onPrimaryContainer, style = MaterialTheme.typography.labelLarge, maxLines = 1,
        )
    }
}

/** Põe o centro do elemento neste ponto do salão, em dp. */
private fun Modifier.at(x: Float, y: Float) = layout { measurable, constraints ->
    val placeable = measurable.measure(constraints.copy(minWidth = 0, minHeight = 0))
    layout(placeable.width, placeable.height) {
        placeable.place((x.dp.toPx() - placeable.width / 2f).roundToInt(), (y.dp.toPx() - placeable.height / 2f).roundToInt())
    }
}

private fun Modifier.dashed(color: Color, radius: Dp, solid: Boolean = false) = drawBehind {
    val width = 2.dp.toPx()
    drawRoundRect(
        color, Offset(width / 2, width / 2), size.copy(size.width - width, size.height - width), CornerRadius(radius.toPx()),
        Stroke(width, pathEffect = if (solid) null else PathEffect.dashPathEffect(floatArrayOf(5.dp.toPx(), 4.dp.toPx()))),
    )
}

@Composable
private fun Zone(call: Call, layout: TableMode.Layout, aim: Target?, holding: Boolean, taken: List<TableSeat?>) {
    val number = TableMode.newTable(taken)
    val over = aim is Target.New
    val color = if (over) noxxie.speaking else MaterialTheme.colorScheme.onSurface.copy(alpha = if (holding) .5f else .2f)
    Row(
        Modifier.offset(y = layout.height.dp).fillMaxWidth().height(ZONE.dp).padding(12.dp, 0.dp, 12.dp, 12.dp)
            .clip(RoundedCornerShape(16.dp)).background(if (over) noxxie.speaking.copy(alpha = .18f) else Color.Transparent).dashed(color, 16.dp)
            .clickable(number != null, role = Role.Button) { call.newTable() },
        Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), Alignment.CenterVertically,
    ) {
        val ink = if (number == null) noxxie.subtle else MaterialTheme.colorScheme.onSurface
        if (number != null) Icon(Icons.Rounded.Add, null, Modifier.size(20.dp), ink)
        Text(
            when {
                number == null -> "Limite de ${TableMode.MAX_TABLES} mesas"
                over -> "Solte para criar a Mesa $number"
                holding -> "Solte aqui para criar uma nova mesa"
                else -> "Nova mesa"
            },
            color = ink, style = MaterialTheme.typography.labelLarge,
        )
    }
}

private fun firstName(user: User) = user.name.substringBefore(' ')

private fun bubble(aim: Target, call: Call): String? = when (aim) {
    is Target.New -> null
    Target.Full -> "Limite de ${TableMode.MAX_TABLES} mesas"
    is Target.Seat -> {
        val names = call.participants.filter { it.peerId != call.peerId && it.seat?.table == aim.seat.table }.map { firstName(it.user) }
        "Sentar na Mesa ${aim.seat.table}" + when (names.size) {
            0 -> ""
            1 -> " com ${names[0]}"
            2 -> " com ${names[0]} e ${names[1]}"
            else -> " com ${names[0]}, ${names[1]} e +${names.size - 2}"
        }
    }
}

/** Para o TalkBack, que não arrasta. */
private fun seatActions(call: Call, layout: TableMode.Layout, taken: List<TableSeat?>): List<CustomAccessibilityAction> {
    val current = call.participants.firstOrNull { it.peerId == call.peerId }?.seat?.table
    val tables = layout.tables.map { it.number }.filter { it != current }.mapNotNull { number ->
        layout.chairs.firstOrNull { it.seat.table == number && it.seat !in taken }
            ?.let { free -> CustomAccessibilityAction("Sentar na Mesa $number") { call.sit(free.seat); true } }
    }
    return if (TableMode.newTable(taken) == null) tables else tables + CustomAccessibilityAction("Nova mesa") { call.newTable(); true }
}

/** Alguém numa cadeira: a câmera ou a foto no círculo, o nome e o volume. */
@Composable
private fun Seated(
    person: VoiceParticipant, call: Call, self: Boolean, above: Boolean, volume: Double, held: Boolean,
    modifier: Modifier, actions: List<CustomAccessibilityAction>, onOpen: () -> Unit,
) {
    val store = LocalStore.current
    val speaking = person.peerId in call.speaking
    val muted = if (self) call.muted || call.serverMuted else person.muted || person.serverMuted
    val deafened = if (self) call.deafened else person.deafened
    val video = if (self) call.localVideo else call.cameras[person.peerId]
    val old = person.tables == false
    val percent = "${(volume * 100).roundToInt()}%"
    val spoken = listOfNotNull(
        if (self) "Você" else person.user.name, person.seat?.let { "Mesa ${it.table}" },
        if (self) null else if (old) "App antigo" else percent,
        if (speaking) "Falando" else null,
        if (person.serverMuted) "Silenciado pela moderação" else if (muted) "Microfone desligado" else null,
    ).joinToString(", ")
    Box(modifier.size(AVATAR.dp).scale(if (held) 1.12f else 1f), Alignment.Center) {
        val ring = when { speaking -> noxxie.online; self -> noxxie.speaking; else -> Color.Transparent }
        Box(
            Modifier.fillMaxSize().alpha(if (self) 1f else (.45 + .55 * volume).toFloat()).border(if (speaking) 3.dp else 2.dp, ring, CircleShape)
                .padding(3.dp).clip(CircleShape)
                // O próprio avatar só se arrasta.
                .then(if (self) Modifier else Modifier.clickable(onClick = onOpen))
                .clearAndSetSemantics {
                    contentDescription = spoken
                    if (self) customActions = actions else onClick("Abrir") { onOpen(); true }
                },
        ) {
            if (video != null) CircleVideo(video, Modifier.fillMaxSize(), self && store.prefs.run { mirrorPreview && frontCamera })
            else Avatar(person.user, (AVATAR - 6).dp)
        }
        if (muted || deafened) Box(Modifier.align(Alignment.BottomEnd).offset(4.dp, 4.dp).background(MaterialTheme.colorScheme.surface, CircleShape).padding(3.dp)) {
            Icon(if (deafened) Icons.Rounded.HeadsetOff else Icons.Rounded.MicOff, null, Modifier.size(12.dp), noxxie.dangerText)
        }
        call.reactions[person.peerId]?.let { Text(it, Modifier.wrapContentSize(unbounded = true).offset(24.dp, (-20).dp), fontSize = 24.sp) }
        // Na mão, o balão já diz para onde vai.
        if (!held) Row(
            Modifier.wrapContentSize(unbounded = true).offset(y = if (above) (-36).dp else 36.dp).clearAndSetSemantics { },
            Arrangement.spacedBy(4.dp), Alignment.CenterVertically,
        ) {
            Text(if (self) "Você" else firstName(person.user), Modifier.widthIn(max = 58.dp), fontSize = 11.sp, lineHeight = 14.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (!self) Text(
                if (old) "App antigo" else percent, Modifier.background(MaterialTheme.colorScheme.surface, CircleShape).padding(horizontal = 5.dp),
                if (volume >= .7 && !old) noxxie.successText else MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp, lineHeight = 14.sp, fontWeight = FontWeight.Bold, maxLines = 1,
            )
        }
    }
}

@Composable
private fun Tip(sharing: Boolean) {
    val store = LocalStore.current
    Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(18.dp)).padding(14.dp, 6.dp, 6.dp, 4.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Icon(Icons.Rounded.Info, null, Modifier.padding(top = 8.dp).size(20.dp), noxxie.brandText)
            Column(Modifier.weight(1f).padding(top = 8.dp), Arrangement.spacedBy(6.dp)) {
                val muted = MaterialTheme.colorScheme.onSurfaceVariant
                listOfNotNull(HOW_LOUD, "Segure seu avatar para trocar de mesa ou criar uma.", if (sharing) "O som da tela não muda com a distância." else null)
                    .forEach { Text(it, color = muted, style = MaterialTheme.typography.bodySmall) }
                Text(NOT_PRIVATE, style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Bold)
            }
            IconButton({ tipClosed = true }) { Icon(Icons.Rounded.Close, "Fechar", Modifier.size(20.dp)) }
        }
        TextButton({
            tipClosed = true
            store.act { store.profileChanged(store.api.updateProfile(tableTipHidden = true)) }
        }, Modifier.padding(start = 18.dp)) { Text("Não mostrar novamente") }
    }
}

/** A câmera ou a tela de alguém em tela cheia. */
@Composable
private fun Zoomed(person: VoiceParticipant, track: VideoTrack, screen: Boolean, onDismiss: () -> Unit, onOptions: () -> Unit) =
    Dialog(onDismiss, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Box(Modifier.fillMaxSize().background(Color.Black)) {
            FittedVideo(track)
            Row(Modifier.fillMaxWidth().safeDrawingPadding().padding(8.dp), Arrangement.spacedBy(4.dp), Alignment.CenterVertically) {
                val colors = IconButtonDefaults.iconButtonColors(Color(0x99000000), Color.White)
                IconButton(onDismiss, colors = colors) { Icon(Icons.Rounded.Close, "Fechar") }
                Text(if (screen) "Tela de ${person.user.name}" else person.user.name, Modifier.weight(1f).padding(horizontal = 8.dp), Color.White, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (!screen) IconButton(onOptions, colors = colors) { Icon(Icons.Rounded.MoreVert, "Opções de ${person.user.name}") }
            }
        }
    }

/** O vídeo inteiro, centralizado: o renderizador só respeita a proporção se puder escolher o tamanho. */
@Composable
private fun FittedVideo(track: VideoTrack) = VideoView(track, Modifier.fillMaxSize().wrapContentSize(), fit = true)

/** Vídeo que recorta e rola junto com a tela, o que o `SurfaceViewRenderer` não faz. */
@Composable
private fun CircleVideo(track: VideoTrack, modifier: Modifier, mirror: Boolean) = key(track) {
    AndroidView(
        { context -> TextureVideo(context).also(track::addSink) }, modifier, update = { it.mirror(mirror) },
        // A faixa pode já ter acabado do outro lado.
        onRelease = { runCatching { track.removeSink(it) }; it.release() },
    )
}

private class TextureVideo(context: Context) : TextureView(context), TextureView.SurfaceTextureListener, VideoSink {
    private val renderer = EglRenderer("noxxie-mesa").apply { init(Call.eglBase.eglBaseContext, EglBase.CONFIG_PLAIN, GlRectDrawer()) }

    init { surfaceTextureListener = this }

    fun mirror(on: Boolean) = renderer.setMirror(on)
    fun release() = renderer.release()

    override fun onFrame(frame: VideoFrame) = renderer.onFrame(frame)
    override fun onSurfaceTextureAvailable(surface: SurfaceTexture, width: Int, height: Int) {
        renderer.setLayoutAspectRatio(width / height.toFloat())
        renderer.createEglSurface(surface)
    }
    override fun onSurfaceTextureSizeChanged(surface: SurfaceTexture, width: Int, height: Int) = renderer.setLayoutAspectRatio(width / height.toFloat())
    override fun onSurfaceTextureDestroyed(surface: SurfaceTexture): Boolean {
        val released = CountDownLatch(1)
        renderer.releaseEglSurface(released::countDown)
        ThreadUtils.awaitUninterruptibly(released)
        return true
    }
    override fun onSurfaceTextureUpdated(surface: SurfaceTexture) = Unit
}
