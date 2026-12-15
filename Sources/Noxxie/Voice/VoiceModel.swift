import AVFoundation
import Foundation
import NoxxieKit
import Observation
@preconcurrency import WebRTC

/// A chamada de voz: entra e sai das salas, negocia uma conexão WebRTC com
/// cada pessoa (malha P2P, como o desktop) e recebe as telas e câmeras dos
/// outros. O iPhone manda só o microfone.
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
    /// Quem está falando agora, por peerId.
    private(set) var speaking: Set<String> = []
    private(set) var muted = false
    private(set) var deafened = false
    /// A moderação silenciou nosso microfone neste servidor.
    private(set) var serverMuted = false
    private(set) var speakerOn = true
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

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var roomServers: [String: String] = [:]
    @ObservationIgnored private var peers: [String: Peer] = [:]
    @ObservationIgnored private var iceServers: [RTCIceServer] = []
    @ObservationIgnored private var localTrack: RTCAudioTrack?
    @ObservationIgnored private var localStreamId = ""
    /// Entramos na sala (`voice.joined`) com este `peerId`.
    @ObservationIgnored private var joined = false
    /// Quando o realtime caiu no meio da chamada.
    @ObservationIgnored private var droppedAt: Date?
    /// Depois de voltar, quem ainda está conectado conosco mas não aparece
    /// na lista da API (o app dela também está reconectando) fica até aqui.
    @ObservationIgnored private var graceUntil = Date.distantPast
    @ObservationIgnored private var deadline: Task<Void, Never>?
    @ObservationIgnored private var meter: Task<Void, Never>?
    @ObservationIgnored private var ringTimer: Task<Void, Never>?
    /// Muda a cada entrada e saída, para ignorar respostas atrasadas.
    @ObservationIgnored private var generation = 0
    /// Comandos para o realtime, mandados um de cada vez e em ordem.
    @ObservationIgnored private let outbox: AsyncStream<RealtimeCommand>.Continuation
    @ObservationIgnored private var sender: Task<Void, Never>?

    @ObservationIgnored private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(),
            decoderFactory: RTCDefaultVideoDecoderFactory()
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
    }

    func attach(_ app: AppModel) {
        self.app = app
    }

    private func send(_ command: RealtimeCommand) {
        outbox.yield(command)
    }

    // MARK: - Entrar e sair

    func join(_ channel: Channel) async {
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
            notice = "O noxxie precisa do microfone para entrar em chamadas. Permita em Ajustes > Privacidade > Microfone."
            return
        }
        guard generation == self.generation else { return }
        guard let servers = await app.attempt({ try await app.api.voiceConfig() }), generation == self.generation else {
            if generation == self.generation { teardown() }
            return
        }
        iceServers = servers.map { RTCIceServer(urlStrings: $0.urls, username: $0.username, credential: $0.credential) }
        configureAudio()
        let source = Self.factory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
        let track = Self.factory.audioTrack(with: source, trackId: "audio-\(UUID().uuidString.lowercased())")
        localStreamId = "voice-\(UUID().uuidString.lowercased())"
        localTrack = track
        applyMic()
        send(.voiceJoin(channelId: channel.id, muted: muted || deafened, deafened: deafened, resume: false))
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
        for peer in peers.values { peer.close() }
        peers = [:]
        localTrack?.isEnabled = false
        localTrack = nil
        meter?.cancel()
        meter = nil
        deadline?.cancel()
        deadline = nil
        participants = []
        speaking = []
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
        speakerOn.toggle()
        let session = RTCAudioSession.sharedInstance()
        session.lockForConfiguration()
        try? session.overrideOutputAudioPort(speakerOn ? .speaker : .none)
        session.unlockForConfiguration()
    }

    private func sendState() {
        guard joined else { return }
        send(.voiceState(muted: muted || deafened, deafened: deafened))
    }

    private func applyMic() {
        localTrack?.isEnabled = !(muted || deafened || serverMuted)
    }

    /// Voz de cada um (fora quem a moderação silenciou) e o som de uma tela:
    /// a que está em foco, ou a única compartilhada.
    private func applyRemoteAudio() {
        let screens = participants.filter { $0.screen && $0.peerId != peerId }
        let focusedScreen = focusedVideo.flatMap { id in received[id] }.flatMap { $0.source == .screen ? $0.peerId : nil }
        let heardScreen = focusedScreen ?? (screens.count == 1 ? screens[0].peerId : nil)
        for (id, peer) in peers {
            peer.voiceTrack?.isEnabled = !deafened && participant(id)?.serverMuted != true
            peer.screenAudio?.isEnabled = !deafened && heardScreen == id
        }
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
        case let .voiceParticipants(serverId, channelId, list):
            rooms[channelId] = list.isEmpty ? nil : list
            roomServers[channelId] = list.isEmpty ? nil : serverId
            if channelId == channel?.id, joined { participantsChanged(list) }
        case let .voiceJoined(channelId, peerId, list):
            guard channelId == channel?.id else { break }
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
        case let .voiceRingEnded(callerId, _, channelId):
            if ring?.caller.id == callerId, ring?.channelId == channelId { ring = nil }
        default:
            break
        }
    }

    /// O realtime voltou. Dentro da janela, volta à chamada com o mesmo id e
    /// as mesmas conexões; fora dela, entra de novo do zero.
    private func realtimeReady() {
        guard let channel else { return }
        if joined, let droppedAt, Date().timeIntervalSince(droppedAt) <= VoiceProtocol.resumeWindow {
            send(.voiceJoin(channelId: channel.id, muted: muted || deafened, deafened: deafened, resume: true))
            graceUntil = Date().addingTimeInterval(20)
            return
        }
        for peer in peers.values { peer.close() }
        peers = [:]
        received = [:]
        joined = false
        droppedAt = nil
        status = .connecting
        send(.voiceJoin(channelId: channel.id, muted: muted || deafened, deafened: deafened, resume: false))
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
        if resumed { sendState() }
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
        send(.voiceSignal(peerId: peer.id, data: SignalPayload(description: description)))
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

    private func configureAudio() {
        let config = RTCAudioSessionConfiguration.webRTC()
        config.category = AVAudioSession.Category.playAndRecord.rawValue
        config.mode = AVAudioSession.Mode.voiceChat.rawValue
        // 0x4: `.allowBluetooth`, que o SDK novo renomeou para `.allowBluetoothHFP` (iOS 26+).
        config.categoryOptions = [AVAudioSession.CategoryOptions(rawValue: 0x4), .defaultToSpeaker]
        RTCAudioSessionConfiguration.setWebRTC(config)
        let session = RTCAudioSession.sharedInstance()
        session.lockForConfiguration()
        try? session.setConfiguration(config, active: true)
        if !speakerOn { try? session.overrideOutputAudioPort(.none) }
        session.unlockForConfiguration()
    }

    private func deactivateAudio() {
        let session = RTCAudioSession.sharedInstance()
        session.lockForConfiguration()
        try? session.setActive(false)
        session.unlockForConfiguration()
    }
}
