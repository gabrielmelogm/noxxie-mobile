public struct Gif: Decodable, Identifiable, Sendable {
    public let id: String
    public let slug: String
    public let title: String
    public let url: String
    public let thumbnail: String
    public let still: String?
    public let width: Int
    public let height: Int

    public var choice: GifChoice {
        GifChoice(slug: slug, title: title, url: url, still: still, width: width, height: height)
    }
}

public struct GifPage: Decodable, Sendable {
    public let results: [Gif]
    public let page: Int
    public let hasNext: Bool
}

/// Campos do GIF que a API guarda no anexo da mensagem.
public struct GifChoice: Codable, Equatable, Sendable {
    public let slug: String
    public let title: String
    public let url: String
    public let still: String?
    public let width: Int
    public let height: Int
}
