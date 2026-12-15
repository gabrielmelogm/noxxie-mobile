import NoxxieKit
import SwiftUI
@preconcurrency import WebRTC

/// A chamada aberta: vídeos recebidos, quem está na sala e os controles.
struct CallView: View {
    @Environment(VoiceModel.self) private var voice
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ForEach(voice.videos) { video in
                        VideoTile(video: video, name: voice.name(of: video.peerId))
                            .onTapGesture { voice.focusedVideo = video.id }
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12)], spacing: 16) {
                        ForEach(voice.participants) { participant in
                            ParticipantTile(participant: participant, speaking: voice.speaking.contains(participant.peerId))
                        }
                    }
                    if voice.participants.isEmpty {
                        ProgressView().padding(.top, 40)
                    }
                }
                .padding()
            }
            .safeAreaInset(edge: .bottom) { CallControls().padding(.bottom, 8) }
            .overlay(alignment: .top) { NoticeBanner() }
            .background(Theme.background)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "chevron.down") }
                        .accessibilityLabel("Minimizar")
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(voice.channel?.name ?? "Chamada").font(.headline)
                        CallStatusText().font(.caption).foregroundStyle(Theme.muted)
                    }
                }
            }
            .fullScreenCover(isPresented: Binding(
                get: { voice.focusedVideo != nil },
                set: { if !$0 { voice.focusedVideo = nil } }
            )) {
                FullscreenVideo()
            }
        }
    }
}

/// "Conectando…", "Reconectando…" ou o tempo de chamada.
struct CallStatusText: View {
    @Environment(VoiceModel.self) private var voice

    var body: some View {
        switch voice.status {
        case .idle: Text("")
        case .connecting: Text("Conectando…")
        case .reconnecting: Text("Reconectando…")
        case .connected:
            if let since = voice.since {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(Self.elapsed(context.date.timeIntervalSince(since)))
                        .monospacedDigit()
                }
            } else {
                Text("Conectado")
            }
        }
    }

    static func elapsed(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

struct ParticipantTile: View {
    let participant: VoiceParticipant
    let speaking: Bool

    var body: some View {
        VStack(spacing: 6) {
            AvatarView(user: participant.user, size: 64)
                .overlay(Circle().stroke(Theme.status(.online), lineWidth: speaking ? 3 : 0).padding(-3))
                .animation(.easeOut(duration: 0.15), value: speaking)
            Text(participant.user.name)
                .font(.footnote)
                .lineLimit(1)
            HStack(spacing: 4) {
                if participant.serverMuted == true {
                    Image(systemName: "mic.slash.fill").foregroundStyle(Theme.status(.dnd))
                } else if participant.muted {
                    Image(systemName: "mic.slash.fill")
                }
                if participant.deafened { Image(systemName: "speaker.slash.fill") }
                if participant.screen { Image(systemName: "display") }
                if participant.camera == true { Image(systemName: "video.fill") }
            }
            .font(.caption2)
            .foregroundStyle(Theme.muted)
            .frame(height: 12)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
    }

    private var label: String {
        var parts = [participant.user.name]
        if speaking { parts.append("falando") }
        if participant.muted { parts.append("microfone desligado") }
        if participant.deafened { parts.append("som desligado") }
        if participant.screen { parts.append("compartilhando a tela") }
        if participant.camera == true { parts.append("câmera ligada") }
        return parts.joined(separator: ", ")
    }
}

struct CallControls: View {
    @Environment(VoiceModel.self) private var voice

    var body: some View {
        HStack(spacing: 18) {
            CallButton(
                title: "Microfone",
                symbol: voice.muted || voice.deafened || voice.serverMuted ? "mic.slash.fill" : "mic.fill",
                active: voice.muted || voice.deafened || voice.serverMuted
            ) { voice.toggleMute() }
            CallButton(title: "Som", symbol: voice.deafened ? "speaker.slash.fill" : "headphones", active: voice.deafened) {
                voice.toggleDeafen()
            }
            CallButton(title: "Alto-falante", symbol: voice.speakerOn ? "speaker.wave.3.fill" : "iphone", active: false) {
                voice.toggleSpeaker()
            }
            CallButton(title: "Sair", symbol: "phone.down.fill", active: true, tint: Theme.status(.dnd)) {
                voice.leave()
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: Capsule())
    }
}

struct CallButton: View {
    let title: String
    let symbol: String
    let active: Bool
    var tint: Color = .white
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.title3)
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(active ? tint.opacity(tint == .white ? 0.9 : 1) : Theme.raised))
                    .foregroundStyle(active ? (tint == .white ? Theme.background : .white) : .white)
                Text(title).font(.caption2).foregroundStyle(Theme.muted)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

struct VideoTile: View {
    let video: VoiceModel.RemoteVideo
    let name: String

    var body: some View {
        VideoView(track: video.track)
            .aspectRatio(16 / 9, contentMode: .fit)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                Label(video.source == .screen ? "Tela de \(name)" : name,
                      systemImage: video.source == .screen ? "display" : "video.fill")
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(8)
            }
            .overlay(alignment: .topTrailing) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.caption)
                    .padding(6)
                    .background(.black.opacity(0.6), in: Circle())
                    .padding(8)
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(video.source == .screen ? "Tela de \(name), toque para ampliar" : "Câmera de \(name), toque para ampliar")
    }
}

/// Um vídeo em tela cheia. O app fica em retrato; "Girar" deita o vídeo.
struct FullscreenVideo: View {
    @Environment(VoiceModel.self) private var voice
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
                    Text("O vídeo terminou.").foregroundStyle(Theme.muted)
                }
            }
        }
        .overlay(alignment: .topLeading) {
            HStack {
                Button { voice.focusedVideo = nil } label: {
                    Image(systemName: "xmark").padding(12).background(.black.opacity(0.6), in: Circle())
                }
                .accessibilityLabel("Fechar")
                Spacer()
                Button { withAnimation { rotated.toggle() } } label: {
                    Image(systemName: "rotate.right").padding(12).background(.black.opacity(0.6), in: Circle())
                }
                .accessibilityLabel("Girar")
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

    final class Coordinator {
        var track: RTCVideoTrack?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView(frame: .zero)
        view.videoContentMode = .scaleAspectFit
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

/// Barra fixa acima das abas enquanto há uma chamada.
struct CallBar: View {
    @Environment(VoiceModel.self) private var voice

    var body: some View {
        if let channel = voice.channel {
            HStack(spacing: 12) {
                Image(systemName: "waveform")
                    .foregroundStyle(voice.status == .connected ? Theme.status(.online) : Theme.muted)
                VStack(alignment: .leading, spacing: 1) {
                    Text(channel.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    CallStatusText().font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button { voice.toggleMute() } label: {
                    Image(systemName: voice.muted || voice.deafened || voice.serverMuted ? "mic.slash.fill" : "mic.fill")
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel(voice.muted ? "Ligar microfone" : "Desligar microfone")
                Button { voice.leave() } label: {
                    Image(systemName: "phone.down.fill")
                        .foregroundStyle(Theme.status(.dnd))
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("Sair da chamada")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Theme.raised)
            .contentShape(Rectangle())
            .onTapGesture { voice.showingCall = true }
        }
    }
}
