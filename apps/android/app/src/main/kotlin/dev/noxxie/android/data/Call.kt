package dev.noxxie.android.data

import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import dev.noxxie.api.*
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.math.abs
import kotlin.math.sign
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.channels.Channel as Queue
import org.webrtc.*
import org.webrtc.audio.JavaAudioDeviceModule
import org.webrtc.IceCandidate as RtcCandidate
import org.webrtc.SessionDescription as RtcDescription

enum class CallStatus { CONNECTING, CONNECTED, RECONNECTING }

/**
 * A chamada em que a pessoa está: WebRTC direto entre os aparelhos, com a negociação do
 * `voice.ts` do desktop. Quem tem o menor `peerId` oferece primeiro.
 */
class Call(private val context: Context, private val store: Store, private val scope: CoroutineScope) {
    var room by mutableStateOf<Channel?>(null); private set
    var status by mutableStateOf(CallStatus.CONNECTING); private set
    var since by mutableStateOf(0L); private set
    var participants by mutableStateOf<List<VoiceParticipant>>(emptyList()); private set
    var peerId by mutableStateOf(""); private set
    /** A sala está em modo mesa, e quem ligou. */
    var table by mutableStateOf<TableRoom?>(null); private set
    var muted by mutableStateOf(false); private set
    var deafened by mutableStateOf(false); private set
    var camera by mutableStateOf(false); private set
    var speaker by mutableStateOf(true); private set
    var speaking by mutableStateOf<Set<String>>(emptySet()); private set
    var localVideo by mutableStateOf<VideoTrack?>(null); private set
    val cameras = mutableStateMapOf<String, VideoTrack>()
    val screens = mutableStateMapOf<String, VideoTrack>()
    val reactions = mutableStateMapOf<String, String>()
    val serverMuted get() = participants.any { it.peerId == peerId && it.serverMuted }

    private val peers = mutableMapOf<String, Peer>()
    private var media: Media? = null
    private var ice = emptyList<PeerConnection.IceServer>()
    private var jobs = mutableListOf<Job>()
    private var waitingJoin = false
    /** Onde escolhemos sentar, até o servidor responder. */
    private var choice = SeatChoice()
    private var choiceJob: Job? = null
    private var choiceSentAt = 0L
    private var confirmedSeat: TableSeat? = null
    private var fade: Job? = null
    private val audio = context.getSystemService(AudioManager::class.java)

    /** Compartilhado com as telas que mostram vídeo. */
    val egl: EglBase.Context get() = eglBase.eglBaseContext

    /** Peça antes a permissão de microfone. */
    fun join(channel: Channel) {
        if (room?.id == channel.id) return
        if (room != null) closePeers() else muted = false
        room = channel
        status = CallStatus.CONNECTING
        participants = emptyList()
        leaveTables()
        since = System.currentTimeMillis()
        if (store.demo) return joinDemo(channel)
        scope.launch {
            try {
                ice = store.api.voiceConfig().iceServers.map {
                    PeerConnection.IceServer.builder(it.urls)
                        .setUsername(it.username.orEmpty()).setPassword(it.credential.orEmpty()).createIceServer()
                }
                if (room?.id != channel.id) return@launch
                if (media == null) media = Media().also { it.mic.setEnabled(!muted) }
                CallService.start(context, camera)
                route(store.prefs.speakerphone)
                waitingJoin = true
                if (!store.command(RealtimeCommand.JoinVoice(channel.id, muted, deafened))) {
                    throw java.io.IOException("Não foi possível conectar. Confira sua internet.")
                }
                if (jobs.isEmpty()) jobs += scope.launch { watchVoices() }
                delay(JOIN_TIMEOUT_MS)
                if (room?.id == channel.id && waitingJoin) throw java.io.IOException("A sala não respondeu. Tente de novo.")
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                if (room?.id == channel.id) { store.notify(describe(error)); end() }
            }
        }
    }

    fun leave() {
        store.command(RealtimeCommand.LeaveVoice)
        end()
    }

    /** Encerra deste lado, sem avisar a API. */
    fun end() {
        if (room == null) return
        room = null
        waitingJoin = false
        jobs.forEach { it.cancel() }; jobs.clear()
        closePeers()
        stopCamera()
        media?.close(); media = null
        participants = emptyList(); speaking = emptySet(); reactions.clear()
        leaveTables()
        deafened = false
        audio.mode = AudioManager.MODE_NORMAL
        if (Build.VERSION.SDK_INT >= 31) audio.clearCommunicationDevice()
        CallService.stop()
    }

    fun toggleMute() {
        if (serverMuted) return store.notify("A moderação silenciou você nesta sala.")
        muted = !muted
        if (!muted && deafened) deafened = false
        applyAudio()
    }

    fun toggleDeafen() {
        deafened = !deafened
        applyAudio()
    }

    fun toggleSpeaker() = route(!speaker)

    /** Peça antes a permissão de câmera. */
    fun toggleCamera() {
        if (camera) stopCamera()
        else {
            val source = media
            if (source == null) { if (store.demo) store.notify("A câmera não funciona na demonstração."); return }
            val track = source.startCamera() ?: return store.notify("Nenhuma câmera encontrada.")
            localVideo = track
            camera = true
            peers.values.forEach { it.video = it.pc.addTrack(track, listOf(CAMERA_STREAM)) }
            CallService.start(context, true)
        }
        sendState()
    }

    fun flipCamera() {
        store.prefs.frontCamera = !store.prefs.frontCamera
        media?.flip()
    }

    fun react(id: String) { store.command(RealtimeCommand.React(id)) }
    fun ring(userId: String) { store.command(RealtimeCommand.Ring(userId)) }

    private fun stopCamera() {
        if (!camera) return
        camera = false
        localVideo = null
        peers.values.forEach { peer -> peer.video?.let { runCatching { peer.pc.removeTrack(it) } }; peer.video = null }
        media?.stopCamera()
    }

    private fun route(loud: Boolean) {
        speaker = loud
        store.prefs.speakerphone = loud
        audio.mode = AudioManager.MODE_IN_COMMUNICATION
        if (Build.VERSION.SDK_INT >= 31) {
            val devices = audio.availableCommunicationDevices
            // Fone conectado vem antes do auricular, como numa ligação.
            val order = if (loud) listOf(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER) else listOf(
                AudioDeviceInfo.TYPE_BLUETOOTH_SCO, AudioDeviceInfo.TYPE_BLE_HEADSET, AudioDeviceInfo.TYPE_USB_HEADSET,
                AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_BUILTIN_EARPIECE,
            )
            order.firstNotNullOfOrNull { type -> devices.firstOrNull { it.type == type } }?.let(audio::setCommunicationDevice)
        } else {
            @Suppress("DEPRECATION")
            audio.isSpeakerphoneOn = loud
        }
    }

    private fun applyAudio() {
        media?.mic?.setEnabled(!muted && !deafened && !serverMuted)
        peers.forEach { (id, peer) -> peer.applyVolume(id) }
        sendState()
    }

    private fun sendState() {
        store.command(RealtimeCommand.VoiceState(muted || deafened, deafened, camera = camera))
    }

    private fun Peer.applyVolume(id: String) {
        val silenced = participants.any { it.peerId == id && it.serverMuted }
        (voices + screenAudio).forEach { it.setEnabled(!deafened && !silenced) }
    }

    // ---- Modo mesa ----

    /**
     * Leva a voz de cada um ao volume da mesa dela, aos poucos. O som das telas fica de fora.
     * Devolve se ainda falta caminho.
     */
    private fun moveVolumes(step: Double): Boolean {
        val targets = if (table == null) emptyMap() else TableMode.volumes(participants, peerId)
        var moving = false
        peers.forEach { (id, peer) ->
            val target = targets[id] ?: 1.0
            val left = target - (peer.distance ?: target)
            val next = if (abs(left) <= step) target else target - left + step * sign(left)
            peer.distance = next
            peer.voices.forEach { it.setVolume(next) }
            if (next != target) moving = true
        }
        return moving
    }

    private fun applyDistances() {
        if (!moveVolumes(0.0) || fade?.isActive == true) return
        fade = scope.launch { do delay(20) while (moveVolumes(FADE_STEP)) }
    }

    /** Senta numa cadeira; os outros veem quando o servidor confirma. */
    fun sit(seat: TableSeat) = choose(seat, false)

    /** Senta numa mesa nova, se ainda cabe uma. */
    fun newTable() {
        val number = TableMode.newTable(participants.filter { it.peerId != peerId }.map { it.seat }) ?: return
        choose(TableSeat(number, 0), true)
    }

    private fun choose(seat: TableSeat, newTable: Boolean) {
        if (table == null || waitingJoin || peerId.isEmpty()) return
        val schedule = choice.choose(seat, newTable)
        show(peerId, seat)
        if (!schedule) return
        choiceJob = scope.launch {
            delay(choiceSentAt + SeatChoice.INTERVAL_MS - SystemClock.elapsedRealtime())
            choiceSentAt = SystemClock.elapsedRealtime()
            choice.take()?.let(store::command)
        }
    }

    private fun forgetChoice() { choiceJob?.cancel(); choiceJob = null; choice = SeatChoice() }

    private fun leaveTables() { forgetChoice(); fade?.cancel(); fade = null; confirmedSeat = null; table = null }

    private fun show(id: String, seat: TableSeat) {
        participants = participants.map { if (it.peerId == id) it.copy(seat = seat) else it }
        applyDistances()
    }

    private fun seated(id: String, seat: TableSeat) {
        if (id != peerId) return show(id, seat)
        confirmedSeat = seat
        choice.answered()
        show(id, choice.seat ?: seat)
    }

    /** Volta para onde o servidor nos tem, a não ser que outra escolha esteja a caminho. */
    private fun seatRefused() {
        choice.answered()
        if (choice.seat == null) confirmedSeat?.let { show(peerId, it) }
    }

    private fun tableChanged(next: TableRoom?) {
        val changed = (table == null) != (next == null)
        if (next == null) forgetChoice()
        table = next
        if (changed) store.notify(if (next == null) "Modo mesa desligado. Todo mundo voltou ao volume normal." else "Modo mesa ligado para todos na sala.")
    }

    // ---- Eventos ----

    fun receive(event: RealtimeEvent) {
        val current = room ?: return
        when (event) {
            is RealtimeEvent.Ready -> if (!store.demo && media != null) {
                status = CallStatus.RECONNECTING
                waitingJoin = true
                val seat = choice.seat ?: participants.firstOrNull { it.peerId == peerId }?.seat
                forgetChoice()
                store.command(RealtimeCommand.JoinVoice(current.id, muted, deafened, resume = true, seat = seat))
            }
            is RealtimeEvent.VoiceJoined -> if (event.channelId == current.id) {
                waitingJoin = false
                // Identidade nova: as conexões antigas não servem mais.
                if (peerId != event.peerId) closePeers()
                peerId = event.peerId
                table = event.table
                sync(event.participants)
                if (camera) sendState()
            }
            is RealtimeEvent.VoiceParticipants -> if (event.channelId == current.id && peerId.isNotEmpty() && !waitingJoin) {
                tableChanged(event.table)
                sync(event.participants)
            }
            is RealtimeEvent.VoiceSeat -> if (event.channelId == current.id && !waitingJoin && table != null) seated(event.peerId, event.seat)
            is RealtimeEvent.VoiceSignal -> if (event.channelId == current.id) peers[event.peerId]?.inbox?.trySend(event.data)
            is RealtimeEvent.VoiceReaction -> if (event.channelId == current.id) {
                reactions[event.peerId] = EMOJI[event.reaction] ?: return
                scope.launch { delay(4_000); reactions.remove(event.peerId) }
            }
            is RealtimeEvent.VoiceLeft -> if (event.channelId == current.id && !waitingJoin) {
                val next = event.to
                if (event.reason == "moved" && next != null) {
                    store.notify("Você foi para ${next.name}.")
                    return join(next)
                }
                when (event.reason) {
                    "replaced" -> store.notify("Você entrou na chamada por outro aparelho.")
                    "removed", "access" -> store.notify("Você não tem mais acesso a ${current.name}.")
                    "disconnected" -> store.notify("${event.by?.name ?: "A moderação"} desconectou você da chamada.")
                }
                end()
            }
            // A mensagem quem mostra é o `Store`.
            is RealtimeEvent.Error -> when (event.operation) {
                "voice.join" -> end()
                "voice.seat", "voice.table.new" -> seatRefused()
            }
            is RealtimeEvent.VoiceRingStarted -> store.notify("Chamando ${event.user.name}…")
            is RealtimeEvent.VoiceRingEnded -> if (event.caller.id == store.me?.id) when (event.reason) {
                "declined" -> store.notify("${event.user.name} recusou a chamada.")
                "timeout" -> store.notify("${event.user.name} não atendeu.")
            }
            else -> Unit
        }
    }

    private fun sync(list: List<VoiceParticipant>) {
        val wasSilenced = serverMuted
        confirmedSeat = list.firstOrNull { it.peerId == peerId }?.seat
        participants = choice.seat?.let { seat -> list.map { if (it.peerId == peerId) it.copy(seat = seat) else it } } ?: list
        val others = list.map { it.peerId }.filter { it != peerId }.toSet()
        (peers.keys - others).forEach(::removePeer)
        (others - peers.keys).forEach(::addPeer)
        list.forEach {
            if (!it.camera) cameras.remove(it.peerId)
            if (!it.screen) screens.remove(it.peerId)
        }
        if (wasSilenced != serverMuted) {
            store.notify(if (serverMuted) "A moderação silenciou você nesta sala." else "Você pode falar de novo.")
            media?.mic?.setEnabled(!muted && !deafened && !serverMuted)
        }
        peers.forEach { (id, peer) -> peer.applyVolume(id) }
        applyDistances()
        updateStatus()
    }

    private fun updateStatus() {
        if (room == null || waitingJoin) return
        status = if (peers.values.all { it.connected }) CallStatus.CONNECTED else CallStatus.CONNECTING
    }

    // ---- Conexões ----

    private class Peer(val pc: PeerConnection) {
        val inbox = Queue<SignalPayload>(Queue.UNLIMITED)
        val voices = mutableListOf<AudioTrack>()
        /** O som da tela que a pessoa compartilha: não muda com a distância das mesas. */
        val screenAudio = mutableListOf<AudioTrack>()
        /** A que volume a mesa dela chega agora, a caminho de onde deve ficar. */
        var distance: Double? = null
        val streams = mutableMapOf<String, String>()
        val waiting = mutableListOf<RtcCandidate>()
        var video: RtpSender? = null
        var offering = false
        var ignoring = false
        var connected = false
        var job: Job? = null
    }

    private fun addPeer(id: String) {
        val source = media ?: return
        val config = PeerConnection.RTCConfiguration(ice).apply {
            sdpSemantics = PeerConnection.SdpSemantics.UNIFIED_PLAN
            enableImplicitRollback = true
        }
        lateinit var peer: Peer
        // O WebRTC chama de outra thread; o estado do app só muda na principal.
        fun onMain(block: () -> Unit) { scope.launch { if (peers[id] === peer) block() } }
        val pc = source.factory.createPeerConnection(config, object : PeerConnection.Observer {
            override fun onIceCandidate(candidate: RtcCandidate) = onMain {
                send(id, SignalPayload(candidate = IceCandidate(candidate.sdp, candidate.sdpMid, candidate.sdpMLineIndex)))
            }
            override fun onRenegotiationNeeded() = onMain {
                if (peer.pc.remoteDescription == null && peerId > id) return@onMain
                scope.launch { offer(id, peer) }
            }
            override fun onAddTrack(receiver: RtpReceiver, streams: Array<out MediaStream>) {
                val track = receiver.track()
                val stream = streams.firstOrNull()?.id.orEmpty()
                onMain {
                    when (track) {
                        is AudioTrack -> {
                            (if (peer.streams[stream] == "screen" || stream == SCREEN_STREAM) peer.screenAudio else peer.voices) += track
                            peer.applyVolume(id)
                            applyDistances()
                        }
                        is VideoTrack -> if (peer.streams[stream] == "camera" || stream.endsWith("camera")) cameras[id] = track else screens[id] = track
                    }
                }
            }
            override fun onConnectionChange(state: PeerConnection.PeerConnectionState) = onMain {
                peer.connected = state == PeerConnection.PeerConnectionState.CONNECTED
                if (state == PeerConnection.PeerConnectionState.FAILED) peer.pc.restartIce()
                updateStatus()
            }
            override fun onSignalingChange(state: PeerConnection.SignalingState) = Unit
            override fun onIceConnectionChange(state: PeerConnection.IceConnectionState) = Unit
            override fun onIceConnectionReceivingChange(receiving: Boolean) = Unit
            override fun onIceGatheringChange(state: PeerConnection.IceGatheringState) = Unit
            override fun onIceCandidatesRemoved(candidates: Array<out RtcCandidate>) = Unit
            override fun onAddStream(stream: MediaStream) = Unit
            override fun onRemoveStream(stream: MediaStream) = Unit
            override fun onDataChannel(channel: DataChannel) = Unit
        }) ?: return
        peer = Peer(pc)
        peers[id] = peer
        pc.addTrack(source.mic, listOf(VOICE_STREAM))
        localVideo?.let { peer.video = pc.addTrack(it, listOf(CAMERA_STREAM)) }
        // Um sinal por vez, na ordem em que chegaram.
        peer.job = scope.launch {
            for (signal in peer.inbox) {
                try { accept(id, peer, signal) }
                catch (error: CancellationException) { throw error }
                catch (_: Exception) { if (peers[id] === peer && !peer.ignoring) peer.pc.restartIce() }
            }
        }
    }

    private suspend fun offer(id: String, peer: Peer) {
        try {
            peer.offering = true
            sdp { peer.pc.setLocalDescription(it) }
            if (peers[id] === peer) sendDescription(id, peer)
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
            // O outro lado ofereceu primeiro: a resposta dele resolve.
        } finally {
            peer.offering = false
        }
    }

    private suspend fun accept(id: String, peer: Peer, signal: SignalPayload) {
        val pc = peer.pc
        signal.streams?.let(peer.streams::putAll)
        signal.description?.let { remote ->
            val type = RtcDescription.Type.fromCanonicalForm(remote.type)
            val collision = type == RtcDescription.Type.OFFER &&
                (peer.offering || pc.signalingState() != PeerConnection.SignalingState.STABLE)
            val polite = peerId > id
            peer.ignoring = collision && !polite
            if (peer.ignoring) return
            sdp { pc.setRemoteDescription(it, RtcDescription(type, remote.sdp)) }
            peer.waiting.forEach(pc::addIceCandidate); peer.waiting.clear()
            if (type == RtcDescription.Type.OFFER) {
                sdp { pc.setLocalDescription(it) }
                if (peers[id] === peer) sendDescription(id, peer)
            }
        }
        signal.candidate?.let {
            val candidate = RtcCandidate(it.sdpMid.orEmpty(), it.sdpMLineIndex ?: 0, it.candidate)
            if (pc.remoteDescription != null) pc.addIceCandidate(candidate) else peer.waiting += candidate
        }
    }

    private fun sendDescription(id: String, peer: Peer) {
        val local = peer.pc.localDescription ?: return
        val streams = if (camera) mapOf(CAMERA_STREAM to "camera") else emptyMap()
        send(id, SignalPayload(SessionDescription(local.type.canonicalForm(), local.description), streams = streams))
    }

    private fun send(id: String, data: SignalPayload) { store.command(RealtimeCommand.Signal(id, data)) }

    private fun removePeer(id: String) {
        val peer = peers.remove(id) ?: return
        cameras.remove(id); screens.remove(id)
        peer.job?.cancel()
        peer.pc.dispose()
    }

    private fun closePeers() = peers.keys.toList().forEach(::removePeer)

    private suspend fun sdp(start: (SdpObserver) -> Unit) = suspendCancellableCoroutine { next ->
        start(object : SdpObserver {
            override fun onSetSuccess() { if (next.isActive) next.resume(Unit) }
            override fun onSetFailure(error: String?) { if (next.isActive) next.resumeWithException(IllegalStateException(error)) }
            override fun onCreateSuccess(description: RtcDescription?) = Unit
            override fun onCreateFailure(error: String?) { if (next.isActive) next.resumeWithException(IllegalStateException(error)) }
        })
    }

    /** Quem está falando, pelo volume que o próprio WebRTC mede. */
    private suspend fun watchVoices() {
        val levels = mutableMapOf<String, Boolean>()
        while (currentCoroutineActive()) {
            delay(300)
            levels.keys.retainAll(peers.keys + peerId)
            peers.forEach { (id, peer) ->
                peer.pc.getStats { report ->
                    val stats = report.statsMap.values.filter { it.members["kind"] == "audio" }
                    fun loud(type: String) = stats.any { it.type == type && ((it.members["audioLevel"] as? Double) ?: 0.0) > SPEAKING_LEVEL }
                    val theirs = loud("inbound-rtp"); val mine = loud("media-source")
                    scope.launch { levels[id] = theirs; levels[peerId] = mine }
                }
            }
            speaking = levels.filterValues { it }.keys.filterTo(mutableSetOf()) { it != peerId || !(muted || deafened) }
        }
    }

    private suspend fun currentCoroutineActive() = kotlin.coroutines.coroutineContext.isActive

    /** Liga ou desliga o modo mesa para a sala; o resultado chega pelo tempo real. */
    suspend fun setTableMode(channelId: String, on: Boolean) {
        store.api.setTableMode(channelId, on)
        if (!store.demo) return
        participants = participants.mapIndexed { index, person -> person.copy(seat = if (on) TableSeat(1 + index % 2, index) else null) }
        tableChanged(if (on) TableRoom(store.me) else null)
    }

    private fun joinDemo(channel: Channel) {
        peerId = "p0"
        participants = store.voice[channel.id].orEmpty() + VoiceParticipant("p0", store.me ?: return, muted = false, deafened = false)
        speaking = setOf("p1")
        status = CallStatus.CONNECTED
    }

    /** Microfone, câmera e fábrica do WebRTC, vivos durante a chamada. */
    private inner class Media {
        private val device = JavaAudioDeviceModule.builder(context)
            .setUseHardwareAcousticEchoCanceler(store.prefs.echoCancellation)
            .setUseHardwareNoiseSuppressor(store.prefs.noiseSuppression)
            .createAudioDeviceModule()
        val factory: PeerConnectionFactory = run {
            ready
            PeerConnectionFactory.builder().setAudioDeviceModule(device)
                .setVideoEncoderFactory(DefaultVideoEncoderFactory(egl, true, true))
                .setVideoDecoderFactory(DefaultVideoDecoderFactory(egl))
                .createPeerConnectionFactory()
        }
        private val micSource = factory.createAudioSource(MediaConstraints().apply {
            mandatory += MediaConstraints.KeyValuePair("googEchoCancellation", "${store.prefs.echoCancellation}")
            mandatory += MediaConstraints.KeyValuePair("googNoiseSuppression", "${store.prefs.noiseSuppression}")
            mandatory += MediaConstraints.KeyValuePair("googAutoGainControl", "${store.prefs.autoGain}")
        })
        val mic: AudioTrack = factory.createAudioTrack("noxxie-mic", micSource)
        private var lens: Lens? = null

        fun startCamera(): VideoTrack? {
            stopCamera()
            return Lens.open(context, store.prefs, factory)?.also { lens = it }?.track
        }
        fun flip() { lens?.flip() }
        fun stopCamera() { lens?.close(); lens = null }
        fun close() {
            stopCamera()
            mic.dispose(); micSource.dispose(); factory.dispose(); device.release()
        }
    }

    private val ready by lazy { initialize(context) }

    companion object {
        private const val VOICE_STREAM = "noxxie-voice"
        private const val CAMERA_STREAM = "noxxie-camera"
        /** O nome que o app do computador dá à tela. */
        private const val SCREEN_STREAM = "disc-call-screen"
        /** Quanto o volume anda a cada 20 ms: de 0 a 100% em 250 ms, como no computador. */
        private const val FADE_STEP = 0.08
        private const val SPEAKING_LEVEL = 0.02
        private const val JOIN_TIMEOUT_MS = 15_000L
        val EMOJI = linkedMapOf(
            "thumbsUp" to "👍", "heart" to "❤️", "laugh" to "😂", "party" to "🎉",
            "clap" to "👏", "fire" to "🔥", "wow" to "😮", "sad" to "😢",
        )
        val eglBase: EglBase by lazy { EglBase.create() }
        private var initialized = false

        fun initialize(context: Context) {
            if (initialized) return
            initialized = true
            PeerConnectionFactory.initialize(
                PeerConnectionFactory.InitializationOptions.builder(context.applicationContext).createInitializationOptions(),
            )
        }
    }
}
