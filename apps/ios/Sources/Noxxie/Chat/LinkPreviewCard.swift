import NoxxieKit
import SwiftUI
import UIKit
import WebKit

/// A prévia do link de uma mensagem. Vídeos e reels tocam dentro do cartão.
struct LinkPreviewCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @Environment(\.openURL) private var openURL
    let preview: LinkPreview
    let createdAt: Date
    @State private var playing = false
    /// A busca passou do tempo com a conversa aberta.
    @State private var expired = false

    private var kind: LinkPreview.Kind {
        let kind = preview.shownKind(createdAt: createdAt)
        return kind == .loading && expired ? .none : kind
    }

    var body: some View {
        if let link = preview.link {
            card(link)
                .background(Theme.raised, in: .rect(cornerRadius: 14))
                .clipShape(.rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false) }
                .frame(maxWidth: maxWidth, alignment: .leading)
                .onChange(of: preview.player) { playing = false }
                .task(id: preview.kind) {
                    expired = false
                    guard preview.kind == .loading else { return }
                    // O relógio do iPhone pode estar atrasado: nunca espera mais que o limite.
                    let left = createdAt.addingTimeInterval(LinkPreview.patience).timeIntervalSinceNow
                    try? await Task.sleep(for: .seconds(min(max(left, 0), LinkPreview.patience)))
                    if !Task.isCancelled { expired = true }
                }
        }
    }

    private var maxWidth: CGFloat {
        switch kind {
        case .reel: 240
        case .none, .loading: 360
        case .article, .video, .post: 440
        }
    }

    @ViewBuilder
    private func card(_ link: URL) -> some View {
        switch kind {
        case .loading: LoadingBody()
        case .none: plain(link)
        case .video, .reel:
            VStack(alignment: .leading, spacing: 0) {
                media(link, aspect: kind == .reel ? 9 / 16 : 16 / 9)
                opens(link) { information }
            }
        case .article:
            opens(link) {
                VStack(alignment: .leading, spacing: 0) {
                    if preview.image != nil { picture(aspect: imageAspect) }
                    information
                }
            }
        case .post:
            opens(link) { post }
        }
    }

    private func opens<Label: View>(_ link: URL, @ViewBuilder label: () -> Label) -> some View {
        Button { openURL(link) } label: { label().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityHint(Text(settingsString("Abre no navegador", locale: locale)))
    }

    // MARK: - Vídeo

    @ViewBuilder
    private func media(_ link: URL, aspect: CGFloat) -> some View {
        if playing, let player = app.api.mediaURL(preview.playerPath) {
            EmbedPlayer(url: player).aspectRatio(aspect, contentMode: .fit)
        } else {
            Button {
                if preview.playable { playing = true } else { openURL(link) }
            } label: {
                picture(aspect: aspect)
                    .overlay { PlayBadge(size: 60) }
                    .overlay(alignment: .topLeading) {
                        if preview.playable { playsHere.padding(8) }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if let duration = preview.duration, duration > 0 { DurationBadge(seconds: duration).padding(8) }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(String(format: settingsString("Reproduzir %@", locale: locale), preview.title ?? preview.site)))
        }
    }

    private var playsHere: some View {
        HStack(spacing: 5) {
            Circle().fill(Theme.brand).frame(width: 6, height: 6)
            SettingsText("Toca no noxxie").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
        }
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(.black.opacity(0.7), in: Capsule())
    }

    // MARK: - Partes

    private func picture(aspect: CGFloat) -> some View {
        Theme.fill
            .aspectRatio(aspect, contentMode: .fit)
            .overlay { RemoteImage(path: preview.image?.url) }
            .clipped()
            .accessibilityHidden(true)
    }

    /// A proporção da imagem, sem deixar o cartão alto demais.
    private var imageAspect: CGFloat {
        guard let width = preview.image?.width, let height = preview.image?.height, width > 0, height > 0 else { return 1.91 }
        return min(max(CGFloat(width) / CGFloat(height), 1.2), 2.4)
    }

    private var information: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                SiteIcon(preview: preview, size: 16)
                Text(verbatim: preview.site).font(.caption).foregroundStyle(Theme.inkSubtle).lineLimit(1)
            }
            if let title = preview.title {
                Text(verbatim: title).font(.subheadline.bold()).lineLimit(2)
            }
            if let byline = preview.byline {
                Text(verbatim: byline).font(.footnote).foregroundStyle(Theme.inkMuted).lineLimit(2)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var post: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                let name = preview.author?.name ?? preview.title ?? preview.site
                Text(verbatim: name.first.map { String($0).uppercased() } ?? "?")
                    .font(.subheadline.bold())
                    .frame(width: 36, height: 36)
                    .background(Theme.fillHover, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: name).font(.subheadline.bold()).lineLimit(1)
                    if let handle = preview.author?.handle, !handle.isEmpty {
                        Text(verbatim: handle.hasPrefix("@") ? handle : "@" + handle)
                            .font(.caption).foregroundStyle(Theme.inkSubtle).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                SiteIcon(preview: preview, size: 18)
            }
            if let text = preview.description {
                Text(verbatim: text).font(.subheadline).lineLimit(8)
            }
            if preview.image != nil {
                picture(aspect: imageAspect).clipShape(.rect(cornerRadius: 10))
            }
            Text(verbatim: postFooter).font(.caption).foregroundStyle(Theme.inkSubtle)
        }
        .multilineTextAlignment(.leading)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var postFooter: String {
        guard let date = preview.publishedAt else { return preview.site }
        return "\(date.formatted(.dateTime.day().month(.abbreviated).year().locale(locale))) · \(preview.site)"
    }

    private func plain(_ link: URL) -> some View {
        opens(link) {
            HStack(spacing: 12) {
                SiteIcon(preview: preview, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: preview.site).font(.subheadline.bold()).lineLimit(1)
                    SettingsText("Sem prévia · abre no navegador").font(.caption).foregroundStyle(Theme.inkSubtle)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right.square").foregroundStyle(Theme.inkSubtle).accessibilityHidden(true)
            }
            .padding(12)
        }
    }

    private struct LoadingBody: View {
        @Environment(\.locale) private var locale

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                bar(90)
                bar(220)
                bar(160)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement()
            .accessibilityLabel(Text(settingsString("Buscando prévia do link", locale: locale)))
        }

        private func bar(_ width: CGFloat) -> some View {
            Capsule().fill(Theme.fillHover).frame(width: width, height: 10)
        }
    }
}

/// A prévia do link que está no campo de mensagem, com o botão de tirar.
struct DraftLinkPreview: View {
    @Environment(\.locale) private var locale
    let preview: LinkPreview
    let removed: Bool
    let setRemoved: (Bool) -> Void

    var body: some View {
        if removed {
            HStack(spacing: 6) {
                SettingsText("O link vai sem prévia.").foregroundStyle(Theme.inkSubtle)
                Button { setRemoved(false) } label: {
                    SettingsText("Mostrar prévia").bold().foregroundStyle(Theme.brand).frame(minHeight: 32)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
            .font(.caption)
            .padding(.horizontal, 16)
        } else {
            HStack(spacing: 10) {
                if preview.kind != .none, preview.image != nil {
                    Theme.fill
                        .frame(width: 72, height: 48)
                        .overlay { RemoteImage(path: preview.image?.url) }
                        .clipShape(.rect(cornerRadius: 8))
                        .accessibilityHidden(true)
                } else {
                    SiteIcon(preview: preview, size: 36)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: site).font(.caption).foregroundStyle(Theme.inkSubtle)
                    Text(verbatim: title).font(.subheadline.bold())
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Button { setRemoved(true) } label: {
                    Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(Theme.inkMuted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(settingsString("Enviar sem a prévia", locale: locale)))
            }
            .padding(.leading, 8)
            .frame(minHeight: 60)
            .background(Theme.raised, in: .rect(cornerRadius: 14))
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
    }

    private var site: String {
        preview.playable ? "\(preview.site) · \(settingsString("toca no noxxie", locale: locale))" : preview.site
    }

    private var title: String {
        let none = settingsString("Sem prévia, vai só o link", locale: locale)
        return preview.kind == .none ? none : preview.title ?? preview.description ?? preview.author?.name ?? preview.site
    }
}

private struct SiteIcon: View {
    @Environment(AppModel.self) private var app
    let preview: LinkPreview
    let size: CGFloat

    var body: some View {
        AsyncImage(url: app.api.mediaURL(preview.icon)) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit()
            } else {
                Text(verbatim: preview.initial)
                    .font(.system(size: size * 0.5, weight: .bold))
                    .frame(width: size, height: size)
                    .background(Theme.fillHover)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size * 0.22))
        .accessibilityHidden(true)
    }
}

private struct RemoteImage: View {
    @Environment(AppModel.self) private var app
    let path: String?

    var body: some View {
        if let url = app.api.mediaURL(path) {
            AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
        }
    }
}

/// A página do player servida pela API. Os controles são os do YouTube ou do Instagram.
private struct EmbedPlayer: UIViewRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        // A pessoa já tocou no botão do cartão.
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.isElementFullscreenEnabled = true
        // Sem guardar cookies do YouTube e do Instagram entre uma prévia e outra.
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.isScrollEnabled = false
        view.navigationDelegate = context.coordinator
        context.coordinator.page = url
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.page != url else { return }
        context.coordinator.page = url
        view.load(URLRequest(url: url))
    }

    /// Fora do cartão, o som não pode continuar.
    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var page: URL?

        /// O cartão só mostra o player; "Assistir no YouTube" abre fora do app.
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            // `nil` é uma janela nova; os quadros de dentro da página são o próprio player.
            if let frame = navigationAction.targetFrame, !frame.isMainFrame { return .allow }
            guard let url = navigationAction.request.url else { return .cancel }
            if navigationAction.targetFrame != nil, url == page || url.absoluteString == "about:blank" { return .allow }
            if navigationAction.navigationType == .linkActivated || navigationAction.targetFrame == nil, url.scheme == "https" {
                await UIApplication.shared.open(url)
            }
            return .cancel
        }
    }
}
