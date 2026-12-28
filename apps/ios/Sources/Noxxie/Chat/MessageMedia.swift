import AVFoundation
import AVKit
import NoxxieKit
import SwiftUI

/// Os anexos de uma mensagem: fotos e vídeos em grade, documentos em cartões.
struct MessageAttachments: View {
    let attachments: [Attachment]
    @State private var viewing: Attachment?

    var body: some View {
        let media = attachments.filter(\.isGridMedia)
        if !media.isEmpty {
            MediaGrid(count: media.count, single: media.count == 1 && media[0].isVideo ? 16 / 9 : 4 / 3) { index in
                Button { viewing = media[index] } label: { MediaTile(attachment: media[index], single: media.count == 1) }
                    .buttonStyle(.plain)
            }
            .fullScreenCover(item: $viewing) { MediaViewer(media: media, selection: $0.id) }
        }
        ForEach(attachments.filter { !$0.isGridMedia }) { attachment in
            AttachmentView(attachment: attachment)
        }
    }
}

/// Um item em 4:3 (vídeo, 16:9), ou duas colunas de quadrados: os 4 primeiros, com "+N" no último.
struct MediaGrid<Cell: View>: View {
    let count: Int
    let single: CGFloat
    @ViewBuilder let cell: (Int) -> Cell

    private static var width: CGFloat { 248 }
    private static var gap: CGFloat { 3 }

    var body: some View {
        Group {
            if count == 1 {
                cell(0).frame(width: Self.width, height: Self.width / single)
            } else {
                let side = (Self.width - Self.gap) / 2
                let shown = min(count, 4)
                VStack(alignment: .leading, spacing: Self.gap) {
                    ForEach(0..<((shown + 1) / 2), id: \.self) { row in
                        HStack(spacing: Self.gap) {
                            ForEach(row * 2..<min(row * 2 + 2, shown), id: \.self) { index in
                                cell(index)
                                    .frame(width: side, height: side)
                                    .overlay {
                                        if index == 3, count > 4 {
                                            Color.black.opacity(0.6)
                                                .overlay {
                                                    Text(verbatim: "+\(count - 3)").font(.title2.bold()).foregroundStyle(.white)
                                                }
                                                .allowsHitTesting(false)
                                        }
                                    }
                            }
                        }
                    }
                }
            }
        }
        .clipShape(.rect(cornerRadius: 14))
    }
}

private struct MediaTile: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    let attachment: Attachment
    let single: Bool

    var body: some View {
        Theme.raised
            .overlay {
                if let url = app.api.mediaURL(attachment.url) {
                    if attachment.isVideo {
                        VideoFrame(url: url)
                    } else {
                        AsyncImage(url: url) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFill()
                            } else if phase.error != nil {
                                Image(systemName: "photo.badge.exclamationmark").foregroundStyle(Theme.muted)
                            } else {
                                ProgressView()
                            }
                        }
                    }
                }
            }
            .overlay { if attachment.isVideo { PlayBadge(size: single ? 52 : 40) } }
            .clipped()
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: "\(settingsString(attachment.isVideo ? "Vídeo" : "Foto", locale: locale)), \(attachment.filename)"))
            .accessibilityAddTraits(.isButton)
    }
}

struct PlayBadge: View {
    let size: CGFloat

    var body: some View {
        Image(systemName: "play.fill")
            .font(.system(size: size * 0.4))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(.black.opacity(0.6), in: Circle())
            .accessibilityHidden(true)
    }
}

/// O primeiro quadro do vídeo: a API não manda miniatura.
private struct VideoFrame: View {
    let url: URL
    @State private var image: CGImage?

    /// Rolar a conversa não baixa o quadro de novo.
    @MainActor private static let cache: NSCache<NSURL, CGImage> = {
        let cache = NSCache<NSURL, CGImage>()
        cache.countLimit = 60
        return cache
    }()

    var body: some View {
        Color.black
            .overlay {
                if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
            }
            .task(id: url) {
                if let cached = Self.cache.object(forKey: url as NSURL) {
                    image = cached
                    return
                }
                image = await Self.load(url)?.image
                if let image { Self.cache.setObject(image, forKey: url as NSURL) }
            }
    }

    /// Um CGImage não muda depois de criado.
    private struct Loaded: @unchecked Sendable { let image: CGImage }

    private nonisolated static func load(_ url: URL) async -> Loaded? {
        await AttachmentPreparation.frame(of: AVURLAsset(url: url)).map { Loaded(image: $0) }
    }
}

/// Documento de uma mensagem: etiqueta, nome, tamanho e o botão de baixar.
struct DocumentCard: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.locale) private var locale
    let attachment: Attachment
    let url: URL

    var body: some View {
        HStack(spacing: 4) {
            DocumentLabel(name: attachment.filename, bytes: attachment.size)
            Button { openURL(url) } label: {
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(String(format: settingsString("Baixar %@", locale: locale), attachment.filename)))
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(width: 268)
        .frame(minHeight: 60)
        .background(Theme.raised, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false) }
    }
}

/// Fotos e vídeos de uma mensagem em tela cheia, deslizando de um para o outro.
private struct MediaViewer: View {
    @Environment(AppModel.self) private var app
    @Environment(VoiceModel.self) private var voice
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    let media: [Attachment]
    @State var selection: String

    var body: some View {
        TabView(selection: $selection) {
            ForEach(media) { item in
                page(item).tag(item.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: media.count > 1 ? .automatic : .never))
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            GlassIconButton(symbol: "xmark", label: "Fechar") { dismiss() }
                .padding(.horizontal, 16)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            // Toca mesmo com o iPhone no silencioso; numa chamada, o áudio é dela.
            if !voice.inCall { try? AVAudioSession.sharedInstance().setCategory(.playback) }
        }
    }

    @ViewBuilder
    private func page(_ item: Attachment) -> some View {
        if let url = app.api.mediaURL(item.url) {
            if item.isVideo {
                // Espaço para o botão de fechar não cobrir os controles do player.
                VideoPage(url: url, active: selection == item.id).padding(.top, 52)
            } else {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFit()
                    } else if phase.error != nil {
                        Label(settingsString("Anexo indisponível", locale: locale), systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Theme.muted)
                    } else {
                        ProgressView().tint(.white)
                    }
                }
                .accessibilityLabel(Text(verbatim: item.filename))
            }
        }
    }
}

private struct VideoPage: View {
    let url: URL
    /// A página vizinha já existe antes de aparecer: só a da vez toca.
    let active: Bool
    @State private var player: AVPlayer?

    var body: some View {
        VideoPlayer(player: player)
            .onChange(of: active, initial: true) { _, active in
                if active {
                    let current = player ?? AVPlayer(url: url)
                    player = current
                    current.play()
                } else {
                    player?.pause()
                }
            }
            .onDisappear { player?.pause() }
    }
}

/// Os arquivos de uma mensagem que ainda está subindo, com o anel do progresso.
struct PendingAttachments: View {
    let item: ChatModel.Pending

    var body: some View {
        let media = item.files.filter { $0.kind != .document }
        VStack(alignment: .leading, spacing: 4) {
            if !media.isEmpty {
                MediaGrid(count: media.count, single: media.count == 1 && media[0].kind == .video ? 16 / 9 : 4 / 3) { index in
                    OutgoingThumbnail(file: media[index])
                }
                .overlay {
                    if !item.failed {
                        Color.black.opacity(0.35)
                            .overlay { UploadRing(progress: item.uploads.progress) }
                            .clipShape(.rect(cornerRadius: 14))
                    }
                }
            }
            ForEach(item.files.filter { $0.kind == .document }) { file in
                HStack(spacing: 4) {
                    DocumentLabel(name: file.name, bytes: file.size)
                    if !item.failed, media.isEmpty { UploadRing(progress: item.uploads.progress, size: 40) }
                }
                .padding(.horizontal, 10)
                .frame(width: 268)
                .frame(minHeight: 60)
                .background(Theme.raised, in: .rect(cornerRadius: 14))
            }
        }
        .opacity(item.failed ? 0.5 : 1)
    }
}

private struct UploadRing: View {
    @Environment(\.locale) private var locale
    let progress: Double
    var size: CGFloat = 56

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.25), lineWidth: 4)
            Circle().trim(from: 0, to: progress)
                .stroke(Theme.brand, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(verbatim: percent)
                .font(.system(size: size * 0.23, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .animation(.linear(duration: 0.2), value: progress)
        .accessibilityElement()
        .accessibilityLabel(Text(settingsString("Enviando", locale: locale)))
        .accessibilityValue(Text(verbatim: percent))
    }

    private var percent: String { "\(Int((progress * 100).rounded(.down)))%" }
}
