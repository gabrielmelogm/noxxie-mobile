import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct GifPlayback: View {
    let url: String
    let still: String?
    let title: String
    let width: Int?
    let height: Int?
    var maxSize: CGFloat = 260

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var playsOnRequest = false

    private var plays: Bool { !reduceMotion || playsOnRequest }

    private var aspect: CGFloat {
        guard let width, let height, width > 0, height > 0 else { return 4 / 3 }
        return CGFloat(width) / CGFloat(height)
    }

    var body: some View {
        GifArtwork(path: plays ? url : (still ?? url), fallback: plays ? still : url, animated: plays)
            .aspectRatio(aspect, contentMode: .fit)
            .frame(maxWidth: min(maxSize, maxSize * aspect))
            .clipShape(.rect(cornerRadius: 10))
            .accessibilityLabel(title.isEmpty ? "GIF" : title)
            .overlay(alignment: .bottomTrailing) {
                if reduceMotion {
                    Button {
                        playsOnRequest.toggle()
                    } label: {
                        Image(systemName: plays ? "pause.fill" : "play.fill")
                            .frame(width: 44, height: 44)
                            .background(.regularMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(plays ? "Pausar GIF" : "Reproduzir GIF")
                    .padding(4)
                }
            }
            .onChange(of: reduceMotion) { playsOnRequest = false }
    }
}

/// As miniaturas só decodificam o primeiro quadro. A prévia e as mensagens
/// decodificam um quadro por vez, tanto de GIF quanto de WebP.
struct GifArtwork: View {
    let path: String
    var fallback: String?
    var animated = false
    var contentMode: ContentMode = .fit

    @State private var image: CGImage?
    @State private var failed = false

    private struct Request: Equatable {
        let path: String
        let fallback: String?
        let animated: Bool
    }

    var body: some View {
        let request = Request(path: path, fallback: fallback, animated: animated)
        Theme.raised
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                } else if failed {
                    Image(systemName: "photo.badge.exclamationmark")
                        .foregroundStyle(Theme.muted)
                } else {
                    ProgressView()
                }
            }
            .clipped()
            .task(id: request) { await load(request) }
    }

    private func load(_ request: Request) async {
        failed = false
        do {
            if try await display(request.path, animated: request.animated) { return }
            if let fallback = request.fallback, fallback != request.path,
               try await display(fallback, animated: false) { return }
            try Task.checkCancellation()
            image = nil
            failed = true
        } catch {
            // A tarefa é cancelada ao sair da tela ou alternar a reprodução.
        }
    }

    private func display(_ path: String, animated: Bool) async throws -> Bool {
        guard let url = Self.mediaURL(path),
              let (data, response) = try? await URLSession.shared.data(from: url),
              let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
              let finalURL = response.url, Self.mediaURL(finalURL.absoluteString) != nil,
              let source = GifFrames(data: data) else {
            try Task.checkCancellation()
            return false
        }
        let count = animated ? source.count : 1
        var index = 0
        repeat {
            guard let frame = await source.frame(at: index) else { return index > 0 }
            try Task.checkCancellation()
            image = frame.image
            if count <= 1 { return true }
            try await Task.sleep(for: .seconds(frame.delay))
            index = (index + 1) % count
        } while true
    }

    private static func mediaURL(_ path: String) -> URL? {
        guard let url = URL(string: path), url.scheme == "https",
              let host = url.host, ["static.klipy.com", "static1.klipy.com", "static2.klipy.com"].contains(host),
              url.user == nil, url.password == nil, url.port == nil else { return nil }
        return url
    }
}

private actor GifFrames {
    private let source: CGImageSource
    private let webP: Bool
    let count: Int

    init?(data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        self.source = source
        webP = CGImageSourceGetType(source) as String? == UTType.webP.identifier
        count = CGImageSourceGetCount(source)
    }

    func frame(at index: Int) -> (image: CGImage, delay: Double)? {
        defer { CGImageSourceRemoveCacheAtIndex(source, index) }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 960,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any]
        let dictionary = webP ? kCGImagePropertyWebPDictionary : kCGImagePropertyGIFDictionary
        let unclamped = webP ? kCGImagePropertyWebPUnclampedDelayTime : kCGImagePropertyGIFUnclampedDelayTime
        let clamped = webP ? kCGImagePropertyWebPDelayTime : kCGImagePropertyGIFDelayTime
        let timing = properties?[dictionary as String] as? [String: Double]
        let delay = timing?[unclamped as String] ?? timing?[clamped as String] ?? 0.1
        return (image, delay.isFinite && delay > 0.01 ? delay : 0.1)
    }
}
