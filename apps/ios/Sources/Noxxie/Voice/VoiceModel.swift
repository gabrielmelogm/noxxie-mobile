import AVFoundation
import Foundation
import NoxxieKit
import Observation
@preconcurrency import WebRTC

/// A chamada de voz: entra e sai das salas, negocia uma conexão WebRTC com
/// cada pessoa (malha P2P, como o desktop) e recebe as telas e câmeras dos
/// outros. O iPhone envia o microfone e a câmera quando ela está ligada.
///
/// O protocolo é o de `apps/desktop/src/lib/voice.ts`: a API só repassa a
/// sinalização (`voice.signal`) e diz quem está na sala (`voice.participants`).
@MainActor
@Observable
final class VoiceModel {
    enum Status: Equatable {
        case idle, connecting, connected, reconnecting
    }

    struct RemoteVideo: Identifiable {
        var peerId: String
        var source: VideoSource
        var track: RTCVideoTrack
        var receiverId: String
        var id: String { "\(peerId):\(source.rawValue)" }
    }

    private(set) var status: Status = .idle
    private(set) var channel: Channel?
    /// Quando entramos na chamada, para o tempo decorrido.
    private(set) var since: Date?
    private(set) var participants: [VoiceParticipant] = []
    /// A sala está em modo mesa, e quem ligou.
    private(set) var table: TableRoom?
    /// Quem está falando agora, por peerId.
    private(set) var speaking: Set<String> = []
    /// Reação de cada pessoa (por `peerId`), visível por alguns segundos.
    private(set) var reactions: [String: String] = [:]
    private(set) var muted = false
    private(set) var deafened = false
    /// A moderação silenciou nosso microfone neste servidor.
    private(set) var serverMuted = false
    private(set) var speakerOn = UserDefaults.standard.object(forKey: "voice.speaker") as? Bool ?? true
    private(set) var microphones: [AVAudioSessionPortDescription] = []
    private(set) var microphoneName = "iPhone"
    private(set) var outputName = "Alto-falante"
    private(set) var audioPreferences = VoiceAudioPreferences.load()
    private(set) var localCamera: CallCamera?
    private(set) var startingCamera = false
    private(set) var cameraPreferences = CameraPreferences.current
    /// Nosso id na chamada.
    private(set) var peerId: String?
    /// Quem está em cada sala de voz, por canal (para a lista de canais).
    private(set) var rooms: [String: [VoiceParticipant]] = [:]
    /// Vídeos recebidos, por `RemoteVideo.id`.
    private var received: [String: RemoteVideo] = [:]
    /// O vídeo aberto em tela cheia; o som da tela segue o foco.
    var focusedVideo: String? { didSet { applyRemoteAudio() } }
    var showingCall = false
    /// Algo que aconteceu com a chamada (mostrado num alerta).
    var notice: String?
    /// Alguém nos chamando para uma sala.
    private(set) var ring: VoiceRing?

    var inCall: Bool { channel != nil }

    /// Telas e câmeras que as pessoas dizem estar mandando agora.
    var videos: [RemoteVideo] {
        received.values
            .filter { video in
                guard let p = participant(video.peerId) else { return false }
                return video.source == .screen ? p.screen : p.camera == true
            }
            .sorted { ($0.source == .screen ? 0 : 1, name(of: $0.peerId)) < ($1.source == .screen ? 0 : 1, name(of: $1.peerId)) }
    }

    func participant(_ peerId: String) -> VoiceParticipant? {
        participants.first { $0.peerId == peerId }
    }

    func name(of peerId: String) -> String { participant(peerId)?.user.name ?? "alguém" }

    /// Salas de voz de um servidor com alguém dentro, a mais cheia primeiro.
    func liveRooms(serverId: String) -> [(channelId: String, people: [VoiceParticipant])] {
        rooms
            .filter { roomServers[$0.key] == serverId && !$0.value.isEmpty }
            .map { (channelId: $0.key, people: $0.value) }
            .sorted { ($0.people.count, $1.channelId) > ($1.people.count, $0.channelId) }
    }

    /// Chama alguém para a sala em que você está (`voice.ring`). A pessoa
    /// precisa ser do servidor da sala; se não puder, a API avisa.
    func ring(_ user: User) {
        guard inCall else { return }
        send(.voiceRing(userId: user.id))
        notice = "Chamando \(user.name) para a sala…"
    }

    /// Reage na chamada; todos na sala veem por alguns segundos.
    func react(_ id: String) {
        guard inCall else { return }
        send(.voiceReact(reaction: id))
    }

    /// A sala de voz em que alguém está agora, se o app sabe.
    func room(of userId: String) -> String? {
        rooms.first { $0.value.contains { $0.user.id == userId } }?.key
    }

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var roomServers: [String: String] = [:]
    @ObservationIgnored private var peers: [String: Peer] = [:]
    @ObservationIgnored private var iceServers: [RTCIceServer] = []
    @ObservationIgnored private var localTrack: RTCAudioTrack?
    @ObservationIgnored private var localStreamId = ""
    @ObservationIgnored private var preferredMicrophone = UserDefaults.standard.string(forKey: "voice.preferredMicrophone")
    @ObservationIgnored private var routeChanges: Task<Void, Never>?
    @ObservationIgnored private var interruptions: Task<Void, Never>?
    @ObservationIgnored private var cameraTask: Task<Void, Never>?
    private static let cameraStreamId = "noxxie-camera"
    /// Entramos na sala (`voice.joined`) com este `peerId`.
    @ObservationIgnored private var joined = false
    /// Quando o realtime caiu no meio da chamada.
    @ObservationIgnored private var droppedAt: Date?
    /// Depois de voltar, quem ainda está conectado conosco mas não aparece
    /// na lista da API (o app dela também está reconectando) fica até aqui.
    @ObservationIgnored private var graceUntil = Date.distantPast
    @ObservationIgnored private var deadline: Task<Void, Never>?
    /// Onde escolhemos sentar, até o servidor responder.
    @ObservationIgnored private var choice = SeatChoice()
    @ObservationIgnored private var choiceTask: Task<Void, Never>?
    @ObservationIgnored private var choiceSentAt = Date.distantPast
    /// A lista como o servidor mandou, sem a nossa escolha pendente.
    @ObservationIgnored private var confirmedSeat: TableSeat?
    @ObservationIgnored private var fade: Task<Void, Never>?
    @ObservationIgnored private var meter: Task<Void, Never>?
    @ObservationIgnored private var ringTimer: Task<Void, Never>?
    /// Muda a cada entrada e saída, para ignorar respostas atrasadas.
    @ObservationIgnored private var generation = 0
    /// Comandos para o realtime, mandados um de cada vez e em ordem.
    @ObservationIgnored private let outbox: AsyncStream<RealtimeCommand>.Continuation
    @ObservationIgnored private var sender: Task<Void, Never>?

    private static let audioDevice = VoiceAudioDevice()
    @ObservationIgnored private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(),
            decoderFactory: RTCDefaultVideoDecoderFactory(),
            audioDevice: audioDevice
        )
    }()

    init() {
        let (stream, continuation) = AsyncStream.makeStream(of: RealtimeCommand.self)
        outbox = continuation
        sender = Task { [weak self] in
            for await command in stream {
                guard let realtime = self?.app?.realtime else { continue }
                await realtime.send(command)
            }
        }
        routeChanges = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: AVAudioSession.routeChangeNotification) {
                self?.refreshRoutes()
            }
        }
        interruptions = Task { [weak self] in
            for await (type, options) in NotificationCenter.default.notifications(named: AVAudioSession.interruptionNotification).map({
                ($0.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                 $0.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            }) {
                guard let self, inCall, type == AVAudioSession.InterruptionType.ended.rawValue,
                      AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
                else { continue }
                try? configureAudio()
                Self.audioDevice.resumeAfterInterruption()
            }
        }
    }

    func attach(_ app: AppModel) {
        self.app = app
    }

    private func send(_ command: RealtimeCommand) {
        outbox.yield(command)
    }

    // MARK: - Entrar e sair

    func join(_ channel: Channel) async {
        guard self.channel?.id == channel.id || !refusedByTimeout(channel) else { return }
        showingCall = true
        guard self.channel?.id != channel.id, let app else { return }
        guard app.connected else {
            notice = "Sem conexão com o servidor. Tente de novo em instantes."
            return
        }
        if self.channel != nil { leave() }
        generation += 1
        let generation = generation
        self.channel = channel
        status = .connecting
        notice = nil

        guard await AVAudioApplication.requestRecordPermission() else {
            guard generation == self.generation else { return }
            teardown()
            notice = "O Noxxie precisa do microfone para entrar em chamadas. Permita em Ajustes > Privacidade > Microfone."
            return
        }
        guard generation == self.generation else { return }
        guard let servers = await app.attempt({ try await app.api.voiceConfig() }), generation == self.generation else {
            if generation == self.generation { teardown() }
            return
        }
        iceServers = servers.map { RTCIceServer(urlStrings: $0.urls, username: $0.username, credential: $0.credential) }
        do {
            try configureAudio()
        } catch {
            teardown()
            notice = "Não foi possível preparar o áudio da chamada."
            return
        }
        let source = Self.factory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: [
            "googEchoCancellation": "false", "googAutoGainControl": "false", "googNoiseSuppression": "false",
        ]))
        let track = Self.factory.audioTrack(with: source, trackId: "audio-\(UUID().uuidString.lowercased())")
        localStreamId = "voice-\(UUID().uuidString.lowercased())"
        localTrack = track
        applyMic()
        send(.voiceJoin(channelId: channel.id, muted: microphoneMuted, deafened: deafened, resume: false))
        startDeadline()
    }

    func leave() {
        guard channel != nil else { return }
        send(.voiceLeave)
        teardown()
    }

    /// Esquece a chamada localmente (a API já sabe ou vai saber).
    private func teardown() {
        generation += 1
        stopCamera()
        for peer in peers.values { peer.close() }
        peers = [:]
        localTrack?.isEnabled = false
        localTrack = nil
        meter?.cancel()
        meter = nil
        deadline?.cancel()
        deadline = nil
        participants = []
        table = nil
        confirmedSeat = nil
        forgetChoice()
        fade?.cancel()
        fade = nil
        speaking = []
        reactions = [:]
        received = [:]
        focusedVideo = nil
        channel = nil
        since = nil
        peerId = nil
        joined = false
        droppedAt = nil
        graceUntil = .distantPast
        serverMuted = false
        status = .idle
        deactivateAudio()
    }

    /// Logout: sai da chamada e esquece as salas.
    func reset() {
        leave()
        rooms = [:]
        roomServers = [:]
        ring = nil
        showingCall = false
    }

    // MARK: - Controles

    func toggleMute() {
        if serverMuted {
            notice = "A moderação silenciou seu microfone neste servidor."
            return
        }
        if deafened {
            deafened = false
            muted = false
        } else {
            muted.toggle()
        }
        applyMic()
        applyRemoteAudio()
        sendState()
    }

    func toggleDeafen() {
        deafened.toggle()
        applyMic()
        applyRemoteAudio()
        sendState()
    }

    func toggleSpeaker() {
        selectOutput(speaker: !speakerOn)
    }

    private var microphoneMuted: Bool { muted || deafened }

    func updateAudioPreferences(_ preferences: VoiceAudioPreferences) {
        audioPreferences = preferences
        preferences.save()
        Self.audioDevice.update(preferences)
    }

    private func sendState() {
        guard joined else { return }
        send(.voiceState(muted: microphoneMuted, deafened: deafened, camera: localCamera != nil))
    }

    func makeCamera() -> CallCamera { CallCamera(factory: Self.factory) }

    func toggleCamera() {
        if localCamera != nil || startingCamera {
            stopCamera()
            sendState()
        } else if joined {
            startCamera()
        }
    }

    func suspendCamera() {
        guard localCamera != nil || startingCamera else { return }
        stopCamera()
        sendState()
    }

    func refreshCameraSettings() {
        let oldPosition = cameraPreferences.position
        cameraPreferences = .current
        if localCamera != nil || startingCamera, oldPosition != cameraPreferences.position {
            stopCamera()
            sendState()
            startCamera()
        } else {
            localCamera?.configure(cameraPreferences.useInCalls ? cameraPreferences.effect : .none)
        }
    }

    private func startCamera() {
        guard joined, !startingCamera else { return }
        cameraPreferences = .current
        startingCamera = true
        let camera = makeCamera()
        let position = cameraPreferences.position
        cameraTask = Task { [weak self] in
            do {
                try await camera.start(position: position)
                guard let self, joined, !Task.isCancelled else {
                    camera.stop()
                    return
                }
                camera.configure(cameraPreferences.useInCalls ? cameraPreferences.effect : .none)
                localCamera = camera
                startingCamera = false
                for peer in peers.values { attachCamera(camera, to: peer) }
                sendState()
            } catch {
                camera.stop()
                guard let self, !Task.isCancelled else { return }
                startingCamera = false
                notice = error is CameraError && AVCaptureDevice.authorizationStatus(for: .video) == .denied
                    ? "Permita o acesso à câmera nos Ajustes do iPhone."
                    : "Não foi possível ligar a câmera."
            }
        }
    }

    private func stopCamera() {
        cameraTask?.cancel()
        cameraTask = nil
        startingCamera = false
        localCamera?.stop()
        localCamera = nil
        for peer in peers.values {
            if let sender = peer.cameraSender {
                _ = peer.pc.removeTrack(sender)
                peer.cameraSender = nil
            }
        }
    }

    private func attachCamera(_ camera: CallCamera, to peer: Peer) {
        peer.cameraSender = peer.pc.add(camera.track, streamIds: [Self.cameraStreamId])
    }

    private func applyMic() {
        localTrack?.isEnabled = !(microphoneMuted || serverMuted)
    }

    /// Voz de cada um (fora quem a moderação silenciou) e o som de uma tela:
    /// a que está em foco, ou a única compartilhada.
    private func applyRemoteAudio() {
        let screens = participants.filter { $0.screen && $0.peerId != peerId }
        let focusedScreen = focusedVideo.flatMap { id in received[id] }.flatMap { $0.source == .screen ? $0.peerId : nil }
        let heardScreen = focusedScreen ?? (screens.count == 1 ? screens[0].peerId : nil)
        applyDistances()
        for (id, peer) in peers {
            peer.voiceTrack?.isEnabled = !deafened && participant(id)?.serverMuted != true
            peer.screenAudio?.isEnabled = !deafened && heardScreen == id
        }
    }

    // MARK: - Modo mesa

    /// A que volume cada pessoa chega: 1 fora do modo mesa.
    private func distances() -> [String: Double] {
        guard table != nil, let peerId else { return [:] }
        return TableMode.volumes(participants, me: peerId)
    }

    /// Leva a voz de cada um ao volume da mesa dela, aos poucos. O som das
    /// telas fica de fora.
    private func applyDistances() {
        let targets = distances()
        var moving = false
        for (id, peer) in peers {
            let target = targets[id] ?? 1
            let now = peer.distance ?? target
            let left = target - now
            peer.distance = abs(left) <= Self.fadeStep ? target : now
            if peer.distance != target { moving = true }
            peer.voiceTrack?.source.volume = peer.distance ?? 1
        }
        guard moving, fade == nil else { return }
        fade = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(20))
                guard !Task.isCancelled, let self, self.stepDistances() else { break }
            }
            if !Task.isCancelled { self?.fade = nil }
        }
    }

    /// Quanto muda a cada 20 ms: de 0 a 100% em 250 ms, como no desktop.
    private static let fadeStep = 0.08

    /// Um passo em direção aos volumes; `false` quando todos chegaram.
    private func stepDistances() -> Bool {
        let targets = distances()
        var moving = false
        for (id, peer) in peers {
            let target = targets[id] ?? 1
            let now = peer.distance ?? target
            let left = target - now
            let next = abs(left) <= Self.fadeStep ? target : now + (left > 0 ? Self.fadeStep : -Self.fadeStep)
            peer.distance = next
            peer.voiceTrack?.source.volume = next
            if next != target { moving = true }
        }
        return moving
    }

    /// Senta numa cadeira; os outros veem quando o servidor confirma.
    func sit(_ seat: TableSeat) { choose(seat, newTable: false) }

    /// Senta numa mesa nova, se ainda cabe uma.
    func newTable() {
        let others = participants.filter { $0.peerId != peerId }.map(\.seat)
        guard let number = TableMode.newTable(others: others) else { return }
        choose(TableSeat(table: number, chair: 0), newTable: true)
    }

    private func choose(_ seat: TableSeat, newTable: Bool) {
        guard joined, droppedAt == nil, table != nil, let me = peerId else { return }
        let schedule = choice.choose(seat, newTable: newTable)
        show(seat, for: me)
        guard schedule else { return }
        let wait = choiceSentAt.addingTimeInterval(SeatChoice.interval).timeIntervalSinceNow
        choiceTask = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled, let self, let command = self.choice.take() else { return }
            self.choiceSentAt = Date()
            self.send(command)
        }
    }

    private func forgetChoice() {
        choiceTask?.cancel()
        choiceTask = nil
        choice = SeatChoice()
    }

    private func show(_ seat: TableSeat, for id: String) {
        guard let index = participants.firstIndex(where: { $0.peerId == id }) else { return }
        participants[index].seat = seat
        applyDistances()
    }

    private func seated(_ id: String, at seat: TableSeat) {
        guard table != nil else { return }
        guard id == peerId else { return show(seat, for: id) }
        confirmedSeat = seat
        choice.answered()
        show(choice.seat ?? seat, for: id)
    }

    /// Volta para onde o servidor nos tem, a não ser que outra escolha esteja a caminho.
    private func seatRefused(_ message: String) {
        choice.answered()
        if choice.seat == nil, let confirmedSeat, let peerId { show(confirmedSeat, for: peerId) }
        notice = message
    }

    private func tableChanged(_ next: TableRoom?) {
        if next == nil { forgetChoice() }
        let changed = (table == nil) != (next == nil)
        table = next
        guard changed, joined, let app else { return }
        notice = settingsString(next == nil ? "Modo mesa desligado. Todo mundo voltou ao volume normal." : "Modo mesa ligado para todos na sala.",
                                locale: app.language.locale)
    }

    // MARK: - Chamado para uma sala

    func acceptRing() {
        guard let ring else { return }
        self.ring = nil
        let channel = Channel(id: ring.channelId, serverId: ring.serverId, name: ring.channelName, type: .voice)
        Task { await join(channel) }
    }

    func declineRing() {
        guard let ring else { return }
        self.ring = nil
        send(.voiceRingDecline(callerId: ring.caller.id))
    }

    // MARK: - Realtime

    func connectionChanged(_ connected: Bool) {
        guard !connected, channel != nil else { return }
        if joined {
            if droppedAt == nil { droppedAt = Date() }
            status = .reconnecting
        }
    }

    func handle(_ event: RealtimeEvent) {
        switch event {
        case .ready:
            realtimeReady()
        case let .serverSnapshot(serverId, channels):
            guard let serverId else { break }
            for (channel, server) in roomServers where server == serverId {
                rooms[channel] = nil
                roomServers[channel] = nil
            }
            for (channel, list) in channels where !list.isEmpty {
                rooms[channel] = list
                roomServers[channel] = serverId
            }
        case let .voiceParticipants(serverId, channelId, list, table):
            rooms[channelId] = list.isEmpty ? nil : list
            roomServers[channelId] = list.isEmpty ? nil : serverId
            if channelId == channel?.id, joined {
                tableChanged(table)
                participantsChanged(list)
            }
        case let .voiceSeat(channelId, peerId, seat):
            guard channelId == channel?.id, joined else { break }
            seated(peerId, at: seat)
        case let .voiceJoined(channelId, peerId, list, table):
            guard channelId == channel?.id else { break }
            self.table = table
            joinedRoom(peerId: peerId, participants: list)
        case let .voiceLeft(channelId, reason, by, to):
            guard channelId == channel?.id else { break }
            left(reason: reason, by: by, to: to)
        case let .voiceSignal(channelId, peerId, data):
            guard channelId == channel?.id, joined, let peer = peers[peerId] else { break }
            let previous = peer.queue
            peer.queue = Task { [weak self] in
                await previous?.value
                guard let self, self.peers[peerId] === peer else { return }
                do {
                    try await self.signal(peer, data)
                } catch {
                    if self.peers[peerId] === peer {
                        self.fail("Não foi possível negociar a chamada com \(self.name(of: peerId)).")
                    }
                }
            }
        case let .voiceRing(ring):
            guard ring.channelId != channel?.id else { break }
            self.ring = ring
            ringTimer?.cancel()
            ringTimer = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(ring.expiresInMs))
                guard !Task.isCancelled, self?.ring == ring else { return }
                self?.ring = nil
            }
        case let .voiceReaction(channelId, peerId, reaction):
            guard channelId == channel?.id, let emoji = VoiceReactions.emoji(reaction) else { break }
            reactions[peerId] = emoji
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                if self?.reactions[peerId] == emoji { self?.reactions[peerId] = nil }
            }
        case let .voiceRingEnded(callerId, _, channelId):
            if ring?.caller.id == callerId, ring?.channelId == channelId { ring = nil }
        case let .error(operation, message) where operation == "voice.ring":
            // Sem permissão, a pessoa não está no servidor, já foi chamada há pouco…
            notice = message
        case let .error(operation, message) where operation == "voice.seat" || operation == "voice.table.new":
            seatRefused(message)
        case let .error(operation, message) where operation == "voice.join":
            // De castigo, sem acesso, sala cheia…
            if channel != nil, !joined || droppedAt != nil { fail(message) }
        default:
            break
        }
    }

    /// O realtime voltou. Dentro da janela, volta à chamada com o mesmo id e
    /// as mesmas conexões; fora dela, entra de novo do zero.
    private func realtimeReady() {
        guard let channel else { return }
        let seat = choice.seat ?? participant(peerId ?? "")?.seat
        forgetChoice()
        if joined, let droppedAt, Date().timeIntervalSince(droppedAt) <= VoiceProtocol.resumeWindow {
            send(.voiceJoin(channelId: channel.id, muted: microphoneMuted, deafened: deafened, resume: true, seat: seat))
            graceUntil = Date().addingTimeInterval(20)
            return
        }
        for peer in peers.values { peer.close() }
        peers = [:]
        received = [:]
        joined = false
        droppedAt = nil
        status = .connecting
        send(.voiceJoin(channelId: channel.id, muted: microphoneMuted, deafened: deafened, resume: false, seat: seat))
    }

    private func joinedRoom(peerId: String, participants list: [VoiceParticipant]) {
        let resumed = droppedAt != nil && joined && peerId == self.peerId
        if self.peerId != nil, self.peerId != peerId {
            // Voltamos com outro id: os outros vão criar conexões novas conosco.
            for peer in peers.values { peer.close() }
            peers = [:]
            received = [:]
        }
        droppedAt = nil
        self.peerId = peerId
        joined = true
        if since == nil { since = Date() }
        if let channel { rooms[channel.id] = list }
        participantsChanged(list)
        // A API nova só sabe que entramos: repassa microfone e som.
        if resumed || localCamera != nil { sendState() }
        startMeter()
    }

    private func left(reason: String, by: User?, to: Channel?) {
        let room = channel?.name ?? ""
        teardown()
        switch reason {
        case "moved":
            if let to {
                notice = "\(by?.name ?? "Alguém") moveu você para \(to.name)."
                Task { await join(to) }
            }
        case "replaced":
            notice = "Você entrou nesta chamada em outro aparelho."
        case "access":
            notice = "Você perdeu o acesso a \(room)."
        case "removed":
            notice = "A sala \(room) não está mais disponível para você."
        case "disconnected":
            notice = "\(by?.name ?? "Alguém") desconectou você da chamada."
        default:
            break
        }
    }

    /// De castigo no servidor da sala: nem tenta entrar.
    private func refusedByTimeout(_ channel: Channel) -> Bool {
        guard let app, let timeout = app.moderation.ownTimeout(serverId: channel.serverId) else { return false }
        let locale = app.language.locale
        app.alert = String(format: settingsString("Você está de castigo em %@ até %@. Motivo: %@", locale: locale),
                           timeout.serverName, TimeoutText.when(timeout.expiresAt, locale: locale), timeout.reason)
        return true
    }

    private func fail(_ message: String) {
        notice = message
        leave()
    }

    // MARK: - Pessoas da sala

    private func participantsChanged(_ listed: [VoiceParticipant]) {
        var list = listed
        if Date() < graceUntil {
            let pending = participants.filter { p in
                p.peerId != peerId && !listed.contains { $0.peerId == p.peerId } && alive(p.peerId)
            }
            list += pending
        }
        if let index = list.firstIndex(where: { $0.peerId == peerId }) {
            confirmedSeat = list[index].seat
            if let seat = choice.seat { list[index].seat = seat }
        }
        participants = list
        let silenced = participant(peerId ?? "")?.serverMuted == true
        if silenced != serverMuted {
            serverMuted = silenced
            applyMic()
            notice = silenced ? "A moderação silenciou seu microfone." : "A moderação liberou seu microfone."
        }
        let ids = Set(list.map(\.peerId)).subtracting([peerId ?? ""])
        for id in peers.keys where !ids.contains(id) { removePeer(id) }
        for id in ids.sorted() where peers[id] == nil { addPeer(id) }
        if let focusedVideo, !videos.contains(where: { $0.id == focusedVideo }) { self.focusedVideo = nil }
        applyRemoteAudio()
        updateStatus()
    }

    private func alive(_ id: String) -> Bool {
        guard let state = peers[id]?.pc.connectionState else { return false }
        return state != .failed && state != .closed
    }

    private func addPeer(_ id: String) {
        guard let localTrack else { return }
        let config = RTCConfiguration()
        config.iceServers = iceServers
        config.sdpSemantics = .unifiedPlan
        // O lado educado desfaz a própria oferta numa colisão (perfect negotiation).
        config.enableImplicitRollback = true
        config.continualGatheringPolicy = .gatherContinually
        let delegate = PeerDelegate(model: self, peerId: id)
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let pc = Self.factory.peerConnection(with: config, constraints: constraints, delegate: delegate) else { return }
        let peer = Peer(id: id, pc: pc, delegate: delegate)
        peers[id] = peer
        peer.sender = pc.add(localTrack, streamIds: [localStreamId])
        if let localCamera { attachCamera(localCamera, to: peer) }
    }

    private func removePeer(_ id: String) {
        guard let peer = peers.removeValue(forKey: id) else { return }
        peer.close()
        for (key, video) in received where video.peerId == id { received[key] = nil }
        speaking.remove(id)
    }

    // MARK: - Negociação (perfect negotiation, como o desktop)

    func negotiationNeeded(peerId id: String) {
        guard let peer = peers[id], let me = peerId else { return }
        let pc = peer.pc
        guard pc.signalingState == .stable, !peer.makingOffer else { return }
        // Uma oferta inicial por par: quem tem o id menor.
        if pc.remoteDescription == nil && !VoiceProtocol.makesInitialOffer(me: me, peer: id) { return }
        // Já marcado aqui: uma oferta que chegue antes da nossa sair vê a colisão.
        peer.makingOffer = true
        Task { [weak self] in
            defer { peer.makingOffer = false }
            guard let self else { return }
            do {
                try await pc.setLocalDescription()
                guard self.peers[id] === peer else { return }
                self.sendDescription(peer)
            } catch {
                if self.peers[id] === peer, pc.signalingState != .closed {
                    self.fail("Não foi possível negociar a chamada com \(self.name(of: id)).")
                }
            }
        }
    }

    private func sendDescription(_ peer: Peer) {
        guard let local = peer.pc.localDescription else { return }
        let description = SignalPayload.Description(type: RTCSessionDescription.string(for: local.type), sdp: local.sdp)
        let streams: [String: VideoSource]? = peer.cameraSender == nil ? nil : [Self.cameraStreamId: .camera]
        send(.voiceSignal(peerId: peer.id, data: SignalPayload(description: description, streams: streams)))
    }

    func localCandidate(_ candidate: SignalPayload.Candidate, peerId id: String) {
        guard peers[id] != nil else { return }
        send(.voiceSignal(peerId: id, data: SignalPayload(candidate: candidate)))
    }

    private func signal(_ peer: Peer, _ data: SignalPayload) async throws {
        let pc = peer.pc
        // Pedidos para pausar a nossa tela: o iPhone não compartilha.
        if data.screenPaused != nil || data.screenAudioPaused != nil { return }
        // Antes da descrição: as tracks chegam enquanto ela é aplicada.
        if let streams = data.streams { peer.streams.merge(streams) { $1 } }
        if let description = data.description {
            let offer = description.type == "offer"
            let readyForOffer = !peer.makingOffer && (pc.signalingState == .stable || peer.settingAnswer)
            let collision = offer && !readyForOffer
            peer.ignoreOffer = !VoiceProtocol.isPolite(me: peerId ?? "", peer: peer.id) && collision
            if peer.ignoreOffer { return }
            peer.settingAnswer = description.type == "answer"
            let remote = RTCSessionDescription(
                type: RTCSessionDescription.type(for: description.type),
                sdp: VoiceProtocol.opusStereo(description.sdp ?? "")
            )
            defer { peer.settingAnswer = false }
            try await pc.setRemoteDescription(remote)
            peer.settingAnswer = false
            let pending = peer.candidates
            peer.candidates = []
            for candidate in pending where VoiceProtocol.candidate(candidate, matches: pc.remoteDescription?.sdp) {
                try await pc.add(Self.iceCandidate(candidate))
            }
            if offer {
                try await pc.setLocalDescription()
                if peers[peer.id] === peer { sendDescription(peer) }
            }
        } else if let candidate = data.candidate {
            if pc.remoteDescription != nil {
                do {
                    try await pc.add(Self.iceCandidate(candidate))
                } catch {
                    if !peer.ignoreOffer { throw error }
                }
            } else {
                peer.candidates.append(candidate)
            }
        }
    }

    private static func iceCandidate(_ c: SignalPayload.Candidate) -> RTCIceCandidate {
        RTCIceCandidate(sdp: c.candidate, sdpMLineIndex: Int32(c.sdpMLineIndex ?? 0), sdpMid: c.sdpMid)
    }

    // MARK: - Conexões e mídia recebida

    func connectionChanged(_ state: RTCPeerConnectionState, peerId id: String) {
        guard let peer = peers[id] else { return }
        if state == .connected {
            peer.restore?.cancel()
            peer.restore = nil
        }
        if (state == .failed || state == .disconnected) && peer.restore == nil {
            peer.pc.restartIce()
            peer.restore = Task { [weak self] in
                try? await Task.sleep(for: .seconds(VoiceProtocol.peerRestoreTimeout))
                guard !Task.isCancelled, let self, self.peers[id] === peer else { return }
                self.fail("A conexão com \(self.name(of: id)) caiu e não voltou.")
            }
        }
        updateStatus()
    }

    func receiverAdded(_ receiver: RTCRtpReceiver, streamId: String, peerId id: String) {
        guard let peer = peers[id], let track = receiver.track else { return }
        if let video = track as? RTCVideoTrack {
            let source = VoiceProtocol.videoSource(streamId: streamId, named: peer.streams)
            let entry = RemoteVideo(peerId: id, source: source, track: video, receiverId: receiver.receiverId)
            // O mesmo receiver pode voltar com outro stream (tela virou câmera).
            for (key, old) in received where old.receiverId == receiver.receiverId && old.peerId == id { received[key] = nil }
            received[entry.id] = entry
        } else if let audio = track as? RTCAudioTrack {
            if VoiceProtocol.isScreenAudio(streamId: streamId, named: peer.streams) {
                peer.screenAudio = audio
            } else {
                peer.voiceReceiver = receiver
                peer.voiceTrack = audio
            }
            applyRemoteAudio()
        }
    }

    func receiverRemoved(_ receiverId: String, peerId id: String) {
        for (key, video) in received where video.peerId == id && video.receiverId == receiverId { received[key] = nil }
        if let peer = peers[id], peer.voiceReceiver?.receiverId == receiverId {
            peer.voiceReceiver = nil
            peer.voiceTrack = nil
        }
    }

    private func updateStatus() {
        guard joined, droppedAt == nil, channel != nil else { return }
        if peers.values.allSatisfy({ $0.pc.connectionState == .connected }) {
            deadline?.cancel()
            deadline = nil
            status = .connected
        } else {
            status = .connecting
            startDeadline()
        }
    }

    private func startDeadline() {
        guard deadline == nil else { return }
        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(VoiceProtocol.connectTimeout))
            guard !Task.isCancelled, let self, self.status == .connecting else { return }
            self.deadline = nil
            self.fail("Não foi possível conectar à chamada. Verifique a sua conexão.")
        }
    }

    // MARK: - Quem está falando

    private func startMeter() {
        guard meter == nil else { return }
        meter = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                guard let self else { return }
                await self.measure()
            }
        }
    }

    private func measure() async {
        var now = Set<String>()
        for (id, peer) in peers {
            guard let receiver = peer.voiceReceiver, peer.voiceTrack?.isEnabled == true else { continue }
            let report = await peer.pc.statistics(for: receiver)
            if Self.level(report, type: "inbound-rtp") > 0.03 { now.insert(id) }
        }
        if let me = peerId, localTrack?.isEnabled == true,
           let peer = peers.values.first, let sender = peer.sender {
            let report = await peer.pc.statistics(for: sender)
            if Self.level(report, type: "media-source") > 0.03 { now.insert(me) }
        }
        guard joined else { return }
        if now != speaking { speaking = now }
    }

    private static func level(_ report: RTCStatisticsReport, type: String) -> Double {
        report.statistics.values
            .filter { $0.type == type && ($0.values["kind"] as? String ?? "audio") == "audio" }
            .compactMap { ($0.values["audioLevel"] as? NSNumber)?.doubleValue }
            .max() ?? 0
    }

    // MARK: - Áudio do aparelho

    func refreshRoutes() {
        let session = AVAudioSession.sharedInstance()
        microphones = session.availableInputs ?? []
        microphoneName = session.currentRoute.inputs.first?.portName ?? "iPhone"
        let output = session.currentRoute.outputs.first
        switch output?.portType {
        case .builtInReceiver: outputName = "Receptor do iPhone"
        case .builtInSpeaker, nil: outputName = speakerOn ? "Alto-falante" : "Receptor do iPhone"
        default: outputName = output?.portName ?? "Alto-falante"
        }
    }

    func prepareRoutePicker() {
        if !inCall {
            try? setAudioCategory()
        }
        refreshRoutes()
    }

    func selectMicrophone(_ port: AVAudioSessionPortDescription?) {
        let session = AVAudioSession.sharedInstance()
        do {
            if port?.portType != .builtInMic {
                try session.overrideOutputAudioPort(.none)
            }
            try session.setPreferredInput(port)
            preferredMicrophone = port?.uid
            UserDefaults.standard.set(preferredMicrophone, forKey: "voice.preferredMicrophone")
            refreshRoutes()
        } catch {
            notice = "Não foi possível selecionar esse dispositivo de áudio."
        }
    }

    func selectOutput(speaker: Bool) {
        let previous = speakerOn
        speakerOn = speaker
        let session = AVAudioSession.sharedInstance()
        do {
            try setAudioCategory()
            try session.overrideOutputAudioPort(speaker ? .speaker : .none)
            if let builtIn = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
                try session.setPreferredInput(builtIn)
                preferredMicrophone = builtIn.uid
                UserDefaults.standard.set(builtIn.uid, forKey: "voice.preferredMicrophone")
            }
            UserDefaults.standard.set(speaker, forKey: "voice.speaker")
            refreshRoutes()
        } catch {
            speakerOn = previous
            notice = "Não foi possível selecionar esse dispositivo de áudio."
        }
    }

    private func configureAudio(mode: AVAudioSession.Mode = .voiceChat) throws {
        let session = AVAudioSession.sharedInstance()
        try setAudioCategory(mode: mode)
        try session.setActive(true)
        if let preferred = session.availableInputs?.first(where: { $0.uid == preferredMicrophone }) {
            try? session.setPreferredInput(preferred)
        }
        refreshRoutes()
    }

    func configureMicrophoneTest() throws {
        try configureAudio(mode: .default)
    }

    private func setAudioCategory(mode: AVAudioSession.Mode = .voiceChat) throws {
        // 0x4: `.allowBluetooth`, que o SDK novo renomeou para `.allowBluetoothHFP` (iOS 26+).
        var options = AVAudioSession.CategoryOptions(rawValue: 0x4)
        if speakerOn { options.insert(.defaultToSpeaker) }
        try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: mode, options: options)
    }

    func deactivateAudio() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
