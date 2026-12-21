package dev.noxxie.android.ui

import android.Manifest
import androidx.compose.animation.AnimatedContent
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Chat
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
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
    var focused by remember { mutableStateOf<String?>(null) }
    val camera = rememberPermission(Manifest.permission.CAMERA, "Permita a câmera nas configurações do Android para ligar o vídeo.", call::toggleCamera)
    val view = LocalView.current
    DisposableEffect(Unit) { view.keepScreenOn = true; onDispose { view.keepScreenOn = false } }
    LaunchedEffect(room == null) { if (room == null) nav.popBackStack(CallRoute, true) }
    if (room == null) return

    val people = call.participants
    val sharing = people.filter { it.peerId in call.screens }
    val focus = sharing.firstOrNull { it.peerId == focused } ?: sharing.firstOrNull()
    val other = people.singleOrNull { it.peerId != call.peerId }?.takeIf { people.size == 2 && focus == null }

    Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface).safeDrawingPadding()) {
        Row(Modifier.padding(4.dp, 4.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton({ nav.popBackStack() }) { Icon(Icons.Rounded.KeyboardArrowDown, "Minimizar chamada", Modifier.size(30.dp)) }
            Column(Modifier.weight(1f).padding(horizontal = 4.dp)) {
                Text(room.name, style = MaterialTheme.typography.titleLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(listOfNotNull(store.server(room.serverId)?.name, callStatus(call)).joinToString(" · "), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
            }
            IconButton({ nav.navigate(Chat(room.id)) }) { Icon(Icons.AutoMirrored.Rounded.Chat, "Abrir conversa da sala") }
        }
        Box(Modifier.weight(1f).fillMaxWidth().padding(12.dp)) {
            when {
                focus != null -> Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Box(Modifier.fillMaxWidth().weight(1f).clip(MaterialTheme.shapes.large).background(Color.Black)) {
                        call.screens[focus.peerId]?.let { VideoView(it, Modifier.fillMaxSize(), fit = true) }
                        Row(Modifier.align(Alignment.BottomStart).padding(10.dp).background(Color(0xB31B1B1B), CircleShape).padding(10.dp, 4.dp)) { Text("Tela de ${focus.user.name}", color = Color.White, style = MaterialTheme.typography.labelMedium) }
                    }
                    if (sharing.size > 1) Segments(sharing.map { it.peerId to it.user.name.substringBefore(' ') }, focus.peerId) { focused = it }
                    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(10.dp)) { people.take(5).forEach { person -> Box(Modifier.clickable { chosen = person }) { Avatar(person.user, 56.dp, ring = person.peerId in call.speaking) } } }
                }
                other != null -> OneOnOne(other, call) { chosen = other }
                else -> LazyVerticalGrid(GridCells.Fixed(if (people.size <= 2) 1 else 2), Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    items(people, { it.peerId }) { Tile(it, call, if (people.size <= 2) 1.3f else .95f) { chosen = it } }
                    if (people.size == 1) item { Text("Só você por aqui. Chame alguém pelo perfil da pessoa.", Modifier.padding(16.dp), MaterialTheme.colorScheme.onSurfaceVariant) }
                }
            }
        }
        AnimatedContent(reacting, label = "reações") { open ->
            if (open) Row(Modifier.fillMaxWidth().padding(12.dp, 0.dp, 12.dp, 12.dp).background(MaterialTheme.colorScheme.surfaceContainerHigh, CircleShape).padding(4.dp), Arrangement.SpaceBetween) {
                Call.EMOJI.forEach { (id, emoji) -> Box(Modifier.size(42.dp).clip(CircleShape).clickable { call.react(id); reacting = false }, Alignment.Center) { Text(emoji, style = MaterialTheme.typography.titleLarge) } }
            }
        }
        Row(Modifier.fillMaxWidth().padding(12.dp, 4.dp, 12.dp, 16.dp), Arrangement.SpaceEvenly) {
            val silent = call.muted || call.serverMuted
            Control(if (silent) Icons.Rounded.MicOff else Icons.Rounded.Mic, if (silent) "Ativar microfone" else "Silenciar microfone", silent, call::toggleMute)
            Control(if (call.camera) Icons.Rounded.Videocam else Icons.Rounded.VideocamOff, if (call.camera) "Desligar câmera" else "Ligar câmera", call.camera, camera)
            if (call.camera) Control(Icons.Rounded.Cameraswitch, "Virar câmera", false, call::flipCamera)
            else Control(if (call.speaker) Icons.AutoMirrored.Rounded.VolumeUp else Icons.Rounded.PhoneInTalk, if (call.speaker) "Usar o fone do aparelho" else "Usar o alto-falante", call.speaker, call::toggleSpeaker)
            Control(if (call.deafened) Icons.Rounded.HeadsetOff else Icons.Rounded.Headset, if (call.deafened) "Ativar áudio recebido" else "Desativar áudio recebido", call.deafened, call::toggleDeafen)
            Control(Icons.Rounded.AddReaction, "Reagir", reacting) { reacting = !reacting }
            FilledIconButton(call::leave, Modifier.size(54.dp), colors = IconButtonDefaults.filledIconButtonColors(Color(0xFFD12A37), Color.White)) { Icon(Icons.Rounded.CallEnd, "Sair da chamada") }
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

@Composable
private fun Control(icon: ImageVector, label: String, active: Boolean, onClick: () -> Unit) = FilledIconButton(
    onClick, Modifier.size(54.dp),
    colors = if (active) IconButtonDefaults.filledIconButtonColors(MaterialTheme.colorScheme.onSurface, MaterialTheme.colorScheme.surface)
    else IconButtonDefaults.filledIconButtonColors(MaterialTheme.colorScheme.surfaceContainerHighest, MaterialTheme.colorScheme.onSurface),
) { Icon(icon, label) }

/** Com uma pessoa só do outro lado, ela ocupa a tela e você fica no canto. */
@Composable
private fun OneOnOne(person: VoiceParticipant, call: Call, onOpen: () -> Unit) = Box(Modifier.fillMaxSize().clip(MaterialTheme.shapes.extraLarge).clickable(onClickLabel = "Opções de ${person.user.name}", onClick = onOpen)) {
    val video = call.cameras[person.peerId]
    if (video != null) VideoView(video, Modifier.fillMaxSize())
    else Column(Modifier.align(Alignment.Center), Arrangement.spacedBy(16.dp), Alignment.CenterHorizontally) {
        Avatar(person.user, 148.dp, ring = person.peerId in call.speaking)
        Text(person.user.name, style = MaterialTheme.typography.headlineMedium)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { VoiceFlags(person) }
        if (call.muted) Tag("Você está no mudo", MaterialTheme.colorScheme.errorContainer, MaterialTheme.colorScheme.onErrorContainer)
    }
    call.reactions[person.peerId]?.let { Text(it, Modifier.align(Alignment.TopCenter).padding(24.dp), style = MaterialTheme.typography.displaySmall) }
    call.localVideo?.let { VideoView(it, Modifier.align(Alignment.BottomEnd).padding(16.dp).size(110.dp, 150.dp).clip(MaterialTheme.shapes.large), LocalStore.current.prefs.run { mirrorPreview && frontCamera }, above = true) }
}

@Composable
private fun Tile(person: VoiceParticipant, call: Call, ratio: Float, onOpen: () -> Unit) {
    val store = LocalStore.current
    val self = person.peerId == call.peerId
    val speaking = person.peerId in call.speaking
    Box(
        Modifier.fillMaxWidth().aspectRatio(ratio).clip(MaterialTheme.shapes.extraLarge).background(MaterialTheme.colorScheme.surfaceContainerHigh)
            .then(if (speaking) Modifier.border(3.dp, noxxie.online, MaterialTheme.shapes.extraLarge) else Modifier).clickable(!self, "Opções de ${person.user.name}", onClick = onOpen), Alignment.Center,
    ) {
        val video = if (self) call.localVideo else call.cameras[person.peerId]
        if (video != null) VideoView(video, Modifier.fillMaxSize(), self && store.prefs.mirrorPreview && store.prefs.frontCamera) else Avatar(person.user, 84.dp)
        call.reactions[person.peerId]?.let { Text(it, Modifier.align(Alignment.TopEnd).padding(14.dp), style = MaterialTheme.typography.headlineLarge) }
        Row(Modifier.align(Alignment.BottomStart).padding(10.dp).background(MaterialTheme.colorScheme.surface.copy(alpha = .85f), CircleShape).padding(10.dp, 5.dp), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
            Text(person.user.name + if (self) " (você)" else "", Modifier.weight(1f, false), style = MaterialTheme.typography.labelMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            VoiceFlags(if (self) person.copy(muted = call.muted, deafened = call.deafened) else person)
        }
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
