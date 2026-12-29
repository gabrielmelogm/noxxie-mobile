package dev.noxxie.android.ui

import android.Manifest
import androidx.compose.animation.AnimatedContent
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import dev.noxxie.android.data.Call
import dev.noxxie.android.data.CallStatus
import dev.noxxie.api.*
import kotlinx.coroutines.delay
import org.webrtc.RendererCommon
import org.webrtc.SurfaceViewRenderer
import org.webrtc.VideoTrack

@Composable
fun VideoView(track: VideoTrack, modifier: Modifier = Modifier, mirror: Boolean = false, fit: Boolean = false, above: Boolean = false) = key(track) {
    AndroidView(
        { context ->
            SurfaceViewRenderer(context).apply {
                init(Call.eglBase.eglBaseContext, null)
                setEnableHardwareScaler(true)
                setZOrderMediaOverlay(above)
                track.addSink(this)
            }
        }, modifier,
        update = { it.setMirror(mirror); it.setScalingType(if (fit) RendererCommon.ScalingType.SCALE_ASPECT_FIT else RendererCommon.ScalingType.SCALE_ASPECT_FILL) },
        // A faixa pode já ter acabado do outro lado.
        onRelease = { runCatching { track.removeSink(it) }; it.release() },
    )
}

@Composable
fun CallScreen() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val call = store.call
    val room = call.room
    var chosen by remember { mutableStateOf<VoiceParticipant?>(null) }
    var reacting by remember { mutableStateOf(false) }
    val camera = rememberPermission(Manifest.permission.CAMERA, "Permita a câmera nas configurações do Android para ligar o vídeo.", call::toggleCamera)
    val view = LocalView.current
    DisposableEffect(Unit) { view.keepScreenOn = true; onDispose { view.keepScreenOn = false } }
    LaunchedEffect(room == null) { if (room == null) nav.popBackStack(CallRoute, true) }
    if (room == null) return

    val people = call.participants
    Scaffold(
        topBar = {
            TopBar({ nav.popBackStack() }, "Minimizar chamada", title = {
                Row(Modifier.weight(1f).padding(start = 4.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                    Box(Modifier.size(10.dp).background(if (call.status == CallStatus.CONNECTED) noxxie.speaking else noxxie.subtle, CircleShape))
                    Column(Modifier.weight(1f)) {
                        Text(room.name, fontSize = 20.sp, lineHeight = 26.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(listOfNotNull(store.server(room.serverId)?.name, callStatus(call)).joinToString(" · "), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
                    }
                    if (people.any { it.screen }) Tag("AO VIVO", noxxie.danger, Color.White)
                }
            }) {
                room.serverId?.let { server -> BarButton(Icons.Rounded.PersonAddAlt, "Convidar para a sala") { nav.navigate(InvitePeople(server)) } }
            }
        },
        bottomBar = {
            Column(Modifier.navigationBarsPadding()) {
                AnimatedContent(reacting, label = "reações") { open ->
                    if (open) Row(Modifier.fillMaxWidth().padding(12.dp, 0.dp, 12.dp, 4.dp).background(MaterialTheme.colorScheme.surfaceContainerHigh, CircleShape).padding(4.dp), Arrangement.SpaceBetween) {
                        Call.EMOJI.forEach { (id, emoji) -> Box(Modifier.size(42.dp).clip(CircleShape).clickable { call.react(id); reacting = false }, Alignment.Center) { Text(emoji, style = MaterialTheme.typography.titleLarge) } }
                    }
                }
                Row(Modifier.fillMaxWidth().padding(12.dp, 10.dp, 12.dp, 16.dp), Arrangement.SpaceBetween, Alignment.CenterVertically) {
                    val silent = call.muted || call.serverMuted || call.deafened
                    Control(if (silent) Icons.Rounded.MicOff else Icons.Rounded.Mic, if (silent) "Ligar microfone" else "Desligar microfone", silent, call::toggleMute)
                    Control(Icons.Rounded.Videocam, if (call.camera) "Desligar câmera" else "Ligar câmera", call.camera, camera)
                    if (call.camera) Control(Icons.Rounded.Cameraswitch, "Virar câmera", false, call::flipCamera)
                    else Control(Icons.AutoMirrored.Rounded.VolumeUp, if (call.speaker) "Usar o fone do aparelho" else "Usar o alto-falante", call.speaker, call::toggleSpeaker)
                    Control(Icons.Rounded.SentimentSatisfied, "Reagir", reacting) { reacting = !reacting }
                    FilledIconButton(call::leave, Modifier.size(96.dp, 56.dp), shape = RoundedCornerShape(16.dp), colors = IconButtonDefaults.filledIconButtonColors(noxxie.danger, Color.White)) { Icon(Icons.Rounded.CallEnd, "Sair da chamada", Modifier.size(26.dp)) }
                }
            }
        },
        contentWindowInsets = WindowInsets.statusBars,
    ) { padding ->
        val scroll = rememberScrollState()
        var area by remember { mutableStateOf(Rect.Zero) }
        Column(Modifier.padding(padding).fillMaxSize().onGloballyPositioned { area = it.boundsInRoot() }.verticalScroll(scroll).padding(16.dp, 8.dp, 16.dp, 16.dp)) {
            TableModeSwitch(call, room)
            if (call.table != null) TableHall(call, scroll, { area }) { chosen = it } else Stage(call) { chosen = it }
            if (people.size == 1) Text("Só você por aqui. Chame alguém pelo perfil da pessoa.", Modifier.padding(top = 12.dp), noxxie.subtle, style = MaterialTheme.typography.bodyMedium)
            Text("Na sala · ${people.size}", Modifier.padding(12.dp, 18.dp, 12.dp, 2.dp).semantics { heading() }, MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.titleSmall)
            Column(Modifier.padding(top = 4.dp).layout { measurable, constraints ->
                // A lista ocupa a largura toda, como os grupos do Android.
                val wide = constraints.copy(maxWidth = constraints.maxWidth + 32.dp.roundToPx(), minWidth = constraints.maxWidth + 32.dp.roundToPx())
                val placeable = measurable.measure(wide)
                layout(constraints.maxWidth, placeable.height) { placeable.place(-16.dp.roundToPx(), 0) }
            }.background(MaterialTheme.colorScheme.surfaceContainerHigh).padding(vertical = 4.dp)) {
                people.forEach { person -> Participant(person, call) { chosen = person } }
            }
        }
    }
    chosen?.let { PersonSheet(it, room) { chosen = null } }
}

@Composable
private fun callStatus(call: Call): String {
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(call.since) { while (true) { now = System.currentTimeMillis(); delay(1_000) } }
    return when (call.status) {
        CallStatus.CONNECTING -> "Conectando áudio…"
        CallStatus.RECONNECTING -> "Reconectando…"
        CallStatus.CONNECTED -> ((now - call.since) / 1000).coerceAtLeast(0).let { s -> if (s >= 3600) "%d:%02d:%02d".format(s / 3600, s / 60 % 60, s % 60) else "%d:%02d".format(s / 60, s % 60) }
    }
}

/** Botão da chamada (`.cbtn`): tonal, quadrado arredondado; branco quando ligado. */
@Composable
private fun Control(icon: ImageVector, label: String, active: Boolean, onClick: () -> Unit) = FilledIconButton(
    onClick, Modifier.size(64.dp, 56.dp).semantics { selected = active }, shape = RoundedCornerShape(16.dp),
    colors = if (active) IconButtonDefaults.filledIconButtonColors(MaterialTheme.colorScheme.onSurface, MaterialTheme.colorScheme.surface)
    else IconButtonDefaults.filledIconButtonColors(MaterialTheme.colorScheme.surfaceContainerHighest, MaterialTheme.colorScheme.onSurface),
) { Icon(icon, label) }

/** Um bloco do palco: tela, câmera ou o avatar de quem está só no áudio. */
private class StageTile(val key: String, val person: VoiceParticipant, val video: VideoTrack?, val screen: Boolean = false, val local: Boolean = false)

/** O palco: um bloco grande (tela compartilhada ou quem fala) e os outros numa grade de três. */
@Composable
private fun Stage(call: Call, onOpen: (VoiceParticipant) -> Unit) {
    val store = LocalStore.current
    val tiles = buildList {
        call.participants.forEach { p -> call.screens[p.peerId]?.let { add(StageTile("s" + p.peerId, p, it, screen = true)) } }
        call.participants.forEach { p ->
            val self = p.peerId == call.peerId
            val video = if (self) call.localVideo else call.cameras[p.peerId]
            add(StageTile("c" + p.peerId, p, video, local = self))
        }
    }
    if (tiles.isEmpty()) return
    val others = tiles.filter { !it.local }
    val featured = tiles.firstOrNull { it.screen } ?: others.firstOrNull { it.person.peerId in call.speaking } ?: others.firstOrNull() ?: tiles.first()
    val rest = tiles.filter { it !== featured }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        StageBox(featured, call, false, Modifier.fillMaxWidth().aspectRatio(16f / 10f), store.prefs.run { mirrorPreview && frontCamera }) { onOpen(featured.person) }
        rest.chunked(3).forEach { line ->
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                line.forEach { tile -> StageBox(tile, call, true, Modifier.weight(1f).aspectRatio(4f / 3f), store.prefs.run { mirrorPreview && frontCamera }) { onOpen(tile.person) } }
                repeat(3 - line.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

@Composable
private fun StageBox(tile: StageTile, call: Call, compact: Boolean, modifier: Modifier, mirror: Boolean, onOpen: () -> Unit) {
    val shape = RoundedCornerShape(if (compact) 14.dp else 22.dp)
    val speaking = tile.person.peerId in call.speaking && !tile.screen
    val muted = if (tile.local) call.muted else tile.person.muted || tile.person.serverMuted
    Box(
        modifier.clip(shape).background(MaterialTheme.colorScheme.surfaceContainerHigh)
            .then(if (speaking) Modifier.border(if (compact) 2.dp else 3.dp, noxxie.speaking, shape) else Modifier)
            .clickable(!tile.local, "Opções de ${tile.person.user.name}", onClick = onOpen), Alignment.Center,
    ) {
        if (tile.video != null) VideoView(tile.video, Modifier.fillMaxSize().then(if (tile.screen) Modifier.background(Color.Black) else Modifier), tile.local && mirror, fit = tile.screen)
        else Avatar(tile.person.user, if (compact) 34.dp else 76.dp)
        call.reactions[tile.person.peerId]?.takeIf { !tile.screen }?.let { Text(it, Modifier.align(Alignment.TopCenter).padding(8.dp), style = if (compact) MaterialTheme.typography.titleLarge else MaterialTheme.typography.displaySmall) }
        Row(Modifier.align(Alignment.BottomStart).padding(if (compact) 5.dp else 8.dp).background(Color(0x99000000), CircleShape).padding(if (compact) 6.dp else 8.dp, 3.dp), Arrangement.spacedBy(4.dp), Alignment.CenterVertically) {
            if (tile.screen) Icon(Icons.Rounded.DesktopWindows, null, Modifier.size(12.dp), Color.White)
            Text(if (tile.screen) "Tela de ${tile.person.user.name}" else if (tile.local) "Você" else tile.person.user.name, color = Color.White, fontSize = if (compact) 10.sp else 12.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (muted && !tile.screen) Box(Modifier.align(Alignment.TopEnd).padding(if (compact) 5.dp else 8.dp).background(Color(0x99000000), CircleShape).padding(if (compact) 5.dp else 6.dp)) {
            Icon(Icons.Rounded.MicOff, "Microfone desligado", Modifier.size(if (compact) 10.dp else 12.dp), noxxie.dangerText)
        }
    }
}

/** Uma pessoa na lista "Na sala". */
@Composable
private fun Participant(person: VoiceParticipant, call: Call, onOpen: () -> Unit) {
    val self = person.peerId == call.peerId
    val speaking = person.peerId in call.speaking
    val muted = if (self) call.muted else person.muted
    val deafened = if (self) call.deafened else person.deafened
    val detail = listOfNotNull(
        if (self) "Você" else null,
        when {
            person.serverMuted -> "Silenciado pela moderação"
            speaking -> "Falando"
            person.screen -> "Compartilhando a tela"
            person.camera -> "Câmera ligada"
            deafened -> "Som desligado"
            muted -> "Microfone desligado"
            !self -> "Ouvindo"
            else -> null
        },
    ).joinToString(" · ")
    ListRow(minHeight = 60.dp, onClick = if (self) null else onOpen) {
        Avatar(person.user, 32.dp, ring = speaking)
        RowText(person.user.name, detail, subtitleColor = if (speaking) noxxie.speaking else MaterialTheme.colorScheme.onSurfaceVariant)
        if (person.screen) Icon(Icons.Rounded.DesktopWindows, "Compartilhando a tela", Modifier.size(18.dp), noxxie.subtle)
        if (deafened) Icon(Icons.Rounded.HeadsetOff, "Som desligado", Modifier.size(18.dp), noxxie.dangerText)
        if (muted || person.serverMuted) Icon(Icons.Rounded.MicOff, "Microfone desligado", Modifier.size(18.dp), noxxie.dangerText)
    }
}

@Composable
private fun PersonSheet(person: VoiceParticipant, room: Channel, onDismiss: () -> Unit) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val server = room.serverId ?: return
    var moving by remember { mutableStateOf(false) }
    fun act(block: suspend () -> Unit) { store.act(block); onDismiss() }
    ModalBottomSheet(onDismiss) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            Item(person.user.name, store.members[server]?.firstOrNull { it.user.id == person.user.id }?.status?.label, leading = { Avatar(person.user, 48.dp) })
            if (moving) store.channels[server].orEmpty().filter { it.type == ChannelType.VOICE && it.id != room.id }.forEach { Item(it.name, icon = channelIcon(it)) { act { store.api.voiceMove(room.id, person.user.id, it.id) } } }
            else {
                Item("Ver perfil", icon = Icons.Rounded.Person) { onDismiss(); nav.navigate(Profile(person.user.id, server)) }
                if (person.user.id != store.me?.id) {
                    if (store.can(server, Permission.MUTE_MEMBERS)) Item(if (person.serverMuted) "Devolver a voz" else "Silenciar para todos", icon = if (person.serverMuted) Icons.Rounded.Mic else Icons.Rounded.MicOff) { act { store.api.voiceMute(room.id, person.user.id, !person.serverMuted) } }
                    if (store.can(server, Permission.MOVE_MEMBERS)) {
                        Item("Mover para outra sala", icon = Icons.Rounded.SwapHoriz, chevron = true) { moving = true }
                        Item("Desconectar da chamada", icon = Icons.Rounded.CallEnd, danger = true) { act { store.api.voiceDisconnect(room.id, person.user.id) } }
                    }
                }
            }
        }
    }
}
