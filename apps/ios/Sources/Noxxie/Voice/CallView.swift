import NoxxieKit
import SwiftUI
@preconcurrency import WebRTC

/// A chamada aberta: o palco com vídeos e avatares, quem está na sala e os
/// controles numa cápsula de vidro.
struct CallView: View {
    @Environment(VoiceModel.self) private var voice
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var inviting = false
    @State private var reacting = false

    var body: some View {
        ScrollViewReader { scroll in
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                TableModeSwitch()
                if voice.table != nil {
                    TableModeView { id in withAnimation(.easeInOut(duration: 0.3)) { scroll.scrollTo(id, anchor: .center) } }
                } else {
                    CallStage()
                }
                if !voice.participants.isEmpty {
                    GroupHeader(String(format: settingsString("Na sala · %lld", locale: locale), locale: locale,
                                       voice.participants.count))
                    CardList(data: voice.participants, separatorInset: 64) { participant in
                        ParticipantRow(participant: participant)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            GlassNavBar {
                GlassIconButton(symbol: "chevron.down", label: "Minimizar") { dismiss() }
            } center: {
                title
            } trailing: {
                if let server = app.servers.first(where: { $0.id == voice.channel?.serverId }) {
                    GlassIconButton(symbol: "person.badge.plus", label: "Convidar") { inviting = true }
                        .sheet(isPresented: $inviting) { InviteSheet(server: server) }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                if reacting {
                    HStack(spacing: 0) {
                        ForEach(VoiceReactions.all, id: \.id) { reaction in
                            Button {
                                voice.react(reaction.id)
                                reacting = false
                            } label: {
                                Text(reaction.emoji).font(.title2).frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 6)
                    .glass(in: Capsule(), interactive: false)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                CallControls(reacting: $reacting)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .animation(.easeOut(duration: 0.2), value: reacting)
        }
        .overlay(alignment: .top) { NoticeBanner() }
        .background(Theme.sunken.ignoresSafeArea())
        .foregroundStyle(.white)
        .fullScreenCover(isPresented: Binding(
            get: { voice.focusedVideo != nil },
            set: { if !$0 { voice.focusedVideo = nil } }
        )) {
            FullscreenVideo()
        }
    }

    private var title: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(voice.status == .connected ? Theme.brand : Theme.inkSubtle)
                .frame(width: 10, height: 10)
                .padding(.leading, 6)
            VStack(alignment: .leading, spacing: 0) {
                Text(voice.channel?.name ?? settingsString("Chamada", locale: locale))
                    .font(.subheadline.bold())
                    .lineLimit(1)
                HStack(spacing: 0) {
                    if let server = app.servers.first(where: { $0.id == voice.channel?.serverId }) {
                        Text(server.name + " · ").lineLimit(1)
                    }
                    CallStatusText()
                }
                .font(.caption)
                .foregroundStyle(Theme.inkSubtle)
            }
            Spacer(minLength: 4)
            if voice.participants.contains(where: \.screen) { LiveBadge() }
        }
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .frame(height: 44)
        .glass(in: Capsule(), interactive: false)
        .accessibilityElement(children: .combine)
    }
}

/// "Conectando…", "Reconectando…" ou o tempo de chamada.
struct CallStatusText: View {
    @Environment(VoiceModel.self) private var voice

    var body: some View {
        switch voice.status {
        case .idle: Text("")
        case .connecting: SettingsText("Conectando…")
        case .reconnecting: SettingsText("Reconectando…")
        case .connected:
            if let since = voice.since {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(Self.elapsed(context.date.timeIntervalSince(since)))
                        .monospacedDigit()
                }
            } else {
                SettingsText("Conectado")
            }
        }
    }

    static func elapsed(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}


/// O palco da chamada: um bloco grande (quem compartilha ou quem fala) e os
/// outros numa grade de três.
struct CallStage: View {
    @Environment(VoiceModel.self) private var voice

    enum Tile: Identifiable {
        case video(VoiceModel.RemoteVideo)
        case local(RTCVideoTrack)
        case person(VoiceParticipant)

        var id: String {
            switch self {
            case .video(let video): "video:\(video.id)"
            case .local: "local"
            case .person(let participant): "person:\(participant.peerId)"
            }
        }
    }

    var body: some View {
        let tiles = self.tiles
        if let featured = featured(in: tiles) {
            VStack(spacing: 8) {
                StageTile(tile: featured, compact: false)
                    .aspectRatio(16 / 10, contentMode: .fit)
                let rest = tiles.filter { $0.id != featured.id }
                if !rest.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(rest) { tile in
                            StageTile(tile: tile, compact: true)
                                .aspectRatio(4 / 3, contentMode: .fit)
                        }
                    }
                }
            }
        }
    }

    /// Vídeos primeiro (telas, depois câmeras), a sua câmera e então quem
    /// está só no áudio.
    private var tiles: [Tile] {
        let videos = voice.videos
        var tiles = videos.map(Tile.video)
        if let camera = voice.localCamera { tiles.append(.local(camera.track)) }
        for participant in voice.participants {
            let isMe = participant.peerId == voice.peerId
            if isMe, voice.localCamera != nil { continue }
            if videos.contains(where: { $0.peerId == participant.peerId && $0.source == .camera }) { continue }
            tiles.append(.person(participant))
        }
        return tiles
    }

    /// Uma tela compartilhada, senão quem está falando, senão outra pessoa.
    private func featured(in tiles: [Tile]) -> Tile? {
        if let screen = tiles.first(where: { if case .video(let v) = $0 { v.source == .screen } else { false } }) {
            return screen
        }
        let others = tiles.filter {
            switch $0 {
            case .video(let video): video.peerId != voice.peerId
            case .person(let participant): participant.peerId != voice.peerId
            case .local: false
            }
        }
        let speaking = others.first {
            switch $0 {
            case .video(let video): voice.speaking.contains(video.peerId)
            case .person(let participant): voice.speaking.contains(participant.peerId)
            case .local: false
            }
        }
        return speaking ?? others.first ?? tiles.first
    }
}

private struct StageTile: View {
    @Environment(VoiceModel.self) private var voice
    @Environment(\.locale) private var locale
    let tile: CallStage.Tile
    let compact: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 14 : 22, style: .continuous)
        ZStack {
            Theme.card
            switch tile {
            case .video(let video):
                VideoView(track: video.track, contentMode: video.source == .screen ? .scaleAspectFit : .scaleAspectFill)
                    .background(Color.black)
            case .local(let track):
                VideoView(track: track, contentMode: .scaleAspectFill)
                    .scaleEffect(x: voice.cameraPreferences.mirrored ? -1 : 1, y: 1)
            case .person(let participant):
                AvatarView(user: participant.user, size: compact ? 34 : 76)
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(Theme.brand, lineWidth: speaking ? (compact ? 2 : 3) : 0)
                .animation(.easeOut(duration: 0.15), value: speaking)
        }
        .overlay(alignment: .bottomLeading) {
            HStack(spacing: 4) {
                if case .video(let video) = tile, video.source == .screen {
                    Image(systemName: "display")
                }
                Text(label).lineLimit(1)
            }
            .font(.system(size: compact ? 10 : 12, weight: .semibold))
            .padding(.horizontal, compact ? 6 : 8)
            .padding(.vertical, 3)
            .background(.black.opacity(0.6), in: Capsule())
            .padding(compact ? 5 : 8)
        }
        .overlay(alignment: .topTrailing) {
            if muted {
                Image(systemName: "mic.slash.fill")
                    .font(.system(size: compact ? 10 : 12, weight: .bold))
                    .foregroundStyle(Theme.dangerText)
                    .padding(compact ? 5 : 6)
                    .background(.black.opacity(0.6), in: Circle())
                    .padding(compact ? 5 : 8)
            }
        }
        .overlay(alignment: .top) {
            if !isScreen, let peerId, let emoji = voice.reactions[peerId] {
                Text(emoji)
                    .font(.system(size: compact ? 24 : 40))
                    .padding(compact ? 4 : 8)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.3), value: peerId.flatMap { voice.reactions[$0] })
        .contentShape(shape)
        .onTapGesture {
            if case .video(let video) = tile { voice.focusedVideo = video.id }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
        .accessibilityAddTraits(isVideo ? .isButton : [])
    }

    private var peerId: String? {
        switch tile {
        case .video(let video): video.peerId
        case .local: voice.peerId
        case .person(let participant): participant.peerId
        }
    }

    private var isScreen: Bool {
        if case .video(let video) = tile { video.source == .screen } else { false }
    }
    private var isVideo: Bool {
        if case .video = tile { true } else { false }
    }

    private var speaking: Bool { peerId.map { voice.speaking.contains($0) } ?? false }

    private var muted: Bool { peerId.flatMap { voice.participant($0) }?.muted ?? false }

    private var label: String {
        switch tile {
        case .video(let video):
            let name = voice.name(of: video.peerId)
            return video.source == .screen ? String(format: settingsString("Tela de %@", locale: locale), name) : name
        case .local: return settingsString("Você", locale: locale)
        case .person(let participant):
            return participant.peerId == voice.peerId ? settingsString("Você", locale: locale) : participant.user.name
        }
    }

    private var accessibilityText: String {
        switch tile {
        case .video(let video):
            let name = voice.name(of: video.peerId)
            return String(format: settingsString(video.source == .screen
                ? "Tela de %@, toque para ampliar" : "Câmera de %@, toque para ampliar", locale: locale), name)
        case .local: return settingsString("Sua câmera", locale: locale)
        case .person: return label
        }
    }
}

/// Uma pessoa na lista "Na sala".
private struct ParticipantRow: View {
    @Environment(VoiceModel.self) private var voice
    @Environment(\.locale) private var locale
    let participant: VoiceParticipant

    var body: some View {
        let speaking = voice.speaking.contains(participant.peerId)
        HStack(spacing: 12) {
            AvatarView(user: participant.user, size: 36)
                .overlay(Circle().stroke(Theme.brand, lineWidth: speaking ? 2 : 0).padding(-3))
                .animation(.easeOut(duration: 0.15), value: speaking)
            VStack(alignment: .leading, spacing: 1) {
                Text(participant.user.name).font(.system(size: 17)).lineLimit(1)
                Text(detail(speaking: speaking))
                    .font(.footnote.weight(speaking ? .semibold : .regular))
                    .foregroundStyle(speaking ? Theme.brand : Theme.inkSubtle)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                if participant.screen { Image(systemName: "display").foregroundStyle(Theme.inkSubtle) }
                if participant.deafened { Image(systemName: "speaker.slash.fill").foregroundStyle(Theme.dangerText) }
                if participant.muted { Image(systemName: "mic.slash.fill").foregroundStyle(Theme.dangerText) }
            }
            .font(.system(size: 15, weight: .semibold))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 60)
        .accessibilityElement(children: .combine)
    }

    private func detail(speaking: Bool) -> String {
        let me = participant.peerId == voice.peerId
        var parts: [String] = []
        if me { parts.append(settingsString("Você", locale: locale)) }
        if participant.serverMuted == true {
            parts.append(settingsString("Silenciado pela moderação", locale: locale))
        } else if speaking {
            parts.append(settingsString("Falando", locale: locale))
        } else if participant.screen {
            parts.append(settingsString("Compartilhando a tela", locale: locale))
        } else if participant.camera == true {
            parts.append(settingsString("Câmera ligada", locale: locale))
        } else if participant.deafened {
            parts.append(settingsString("Som desligado", locale: locale))
        } else if participant.muted {
            parts.append(settingsString("Microfone desligado", locale: locale))
        } else if !me {
            parts.append(settingsString("Ouvindo", locale: locale))
        }
        return parts.joined(separator: " · ")
    }
}

/// Microfone, câmera, alto-falante, reagir e sair, numa cápsula de vidro.
struct CallControls: View {
    @Environment(VoiceModel.self) private var voice
    @Binding var reacting: Bool

    var body: some View {
        let micOff = voice.muted || voice.deafened || voice.serverMuted
        HStack {
            CallButton(label: micOff ? "Ligar microfone" : "Desligar microfone",
                       symbol: micOff ? "mic.slash.fill" : "mic.fill", on: micOff) { voice.toggleMute() }
            Spacer(minLength: 4)
            CallButton(label: voice.localCamera != nil ? "Desligar câmera" : "Ligar câmera",
                       symbol: voice.localCamera != nil ? "video.fill" : "video.slash",
                       on: voice.localCamera != nil || voice.startingCamera) { voice.toggleCamera() }
                .disabled(voice.status == .connecting)
            Spacer(minLength: 4)
            CallButton(label: "Alto-falante", symbol: voice.speakerOn ? "speaker.wave.3.fill" : "speaker.wave.1",
                       on: voice.speakerOn) { voice.toggleSpeaker() }
            Spacer(minLength: 4)
            CallButton(label: "Reagir", symbol: "face.smiling", on: reacting) { reacting.toggle() }
                .disabled(voice.status != .connected)
            Spacer(minLength: 4)
            CallButton(label: "Sair da chamada", symbol: "phone.down.fill", on: false, leave: true) { voice.leave() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .glass(in: Capsule(), interactive: false)
    }
}

/// Botão redondo da chamada: vidro quando desligado, branco quando ligado,
/// vermelho para sair.
struct CallButton: View {
    @Environment(\.locale) private var locale
    let label: String
    let symbol: String
    let on: Bool
    var leave = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 21, weight: .semibold))
                .frame(width: 54, height: 54)
                .foregroundStyle(on ? Theme.onBrand : .white)
                .background {
                    if leave {
                        Circle().fill(Theme.danger)
                    } else if on {
                        Circle().fill(.white)
                    } else {
                        Circle().fill(.white.opacity(0.1))
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(settingsString(label, locale: locale)))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Um vídeo em tela cheia. O app fica em retrato; "Girar" deita o vídeo.
struct FullscreenVideo: View {
    @Environment(VoiceModel.self) private var voice
    @Environment(\.locale) private var locale
    @State private var rotated = false

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()
                if let video = voice.videos.first(where: { $0.id == voice.focusedVideo }) {
                    let size = rotated
                        ? CGSize(width: geometry.size.height, height: geometry.size.width)
                        : geometry.size
                    VideoView(track: video.track)
                        .frame(width: size.width, height: size.height)
                        .rotationEffect(.degrees(rotated ? 90 : 0))
                        .frame(width: geometry.size.width, height: geometry.size.height)
                } else {
                    SettingsText("O vídeo terminou.").foregroundStyle(Theme.muted)
                }
            }
        }
        .overlay(alignment: .topLeading) {
            HStack {
                Button { voice.focusedVideo = nil } label: {
                    Image(systemName: "xmark").padding(12).background(.black.opacity(0.6), in: Circle())
                }
                .accessibilityLabel(Text(settingsString("Fechar", locale: locale)))
                Spacer()
                Button { withAnimation { rotated.toggle() } } label: {
                    Image(systemName: "rotate.right").padding(12).background(.black.opacity(0.6), in: Circle())
                }
                .accessibilityLabel(Text(settingsString("Girar", locale: locale)))
            }
            .foregroundStyle(.white)
            .padding()
        }
        .statusBarHidden()
    }
}

/// Desenha uma track de vídeo do WebRTC.
struct VideoView: UIViewRepresentable {
    let track: RTCVideoTrack
    var contentMode: UIView.ContentMode = .scaleAspectFit

    final class Coordinator {
        var track: RTCVideoTrack?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView(frame: .zero)
        view.videoContentMode = contentMode
        view.backgroundColor = .black
        track.add(view)
        context.coordinator.track = track
        return view
    }

    func updateUIView(_ view: RTCMTLVideoView, context: Context) {
        guard context.coordinator.track !== track else { return }
        context.coordinator.track?.remove(view)
        track.add(view)
        context.coordinator.track = track
    }

    static func dismantleUIView(_ view: RTCMTLVideoView, coordinator: Coordinator) {
        coordinator.track?.remove(view)
        coordinator.track = nil
    }
}

/// Aviso da chamada (moderação, queda, ser movido), que some sozinho.
struct NoticeBanner: View {
    @Environment(VoiceModel.self) private var voice

    var body: some View {
        if let notice = voice.notice {
            Text(notice)
                .font(.footnote)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal)
                .padding(.top, 4)
                .onTapGesture { voice.notice = nil }
                .task(id: notice) {
                    try? await Task.sleep(for: .seconds(6))
                    if voice.notice == notice { voice.notice = nil }
                }
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}


/// A chamada em andamento, numa cápsula de vidro acima das abas.
struct CallBar: View {
    @Environment(VoiceModel.self) private var voice
    @Environment(\.locale) private var locale

    var body: some View {
        if let channel = voice.channel {
            let micOff = voice.muted || voice.deafened || voice.serverMuted
            HStack(spacing: 10) {
                Circle()
                    .fill(voice.status == .connected ? Theme.brand : Theme.inkSubtle)
                    .frame(width: 10, height: 10)
                    .padding(.leading, 8)
                VStack(alignment: .leading, spacing: 0) {
                    Text(channel.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    CallStatusText().font(.caption).foregroundStyle(Theme.inkSubtle)
                }
                Spacer()
                CallButton(label: micOff ? "Ligar microfone" : "Desligar microfone",
                           symbol: micOff ? "mic.slash.fill" : "mic.fill", on: micOff) { voice.toggleMute() }
                    .scaleEffect(0.78)
                    .frame(width: 44, height: 44)
                CallButton(label: "Sair da chamada", symbol: "phone.down.fill", on: false, leave: true) { voice.leave() }
                    .scaleEffect(0.78)
                    .frame(width: 44, height: 44)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .foregroundStyle(.white)
            .contentShape(Capsule())
            .onTapGesture { voice.showingCall = true }
            .glass(in: Capsule())
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
            .accessibilityAction(named: Text(settingsString("Abrir a chamada", locale: locale))) { voice.showingCall = true }
        }
    }
}
