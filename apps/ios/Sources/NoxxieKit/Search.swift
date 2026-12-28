import Foundation

/// Uma mensagem de servidor achada na busca.
public struct MessageHit: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var channelId: String
    public var channelName: String
    public var serverId: String
    public var serverName: String
    public var author: User
    public var content: String
    public var createdAt: Date
    public var mentions: [User]?
}

/// Uma mensagem achada numa conversa direta. `user` é a outra pessoa da
/// conversa, tenha ela escrito ou não.
public struct DirectMessageHit: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var channelId: String
    public var user: User
    public var author: User
    public var content: String
    public var createdAt: Date
    public var mentions: [User]?
}

/// `GET /search`. Cada grupo tem o seu cursor.
public struct SearchResults: Decodable, Sendable {
    public var messages: [MessageHit]
    public var nextCursor: String?
    /// Vazio em servidores antigos, que não buscam em conversas diretas.
    public var directMessages: [DirectMessageHit]
    public var nextDirectCursor: String?

    private enum CodingKeys: String, CodingKey { case messages, nextCursor, directMessages, nextDirectCursor }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        messages = try values.decode([MessageHit].self, forKey: .messages)
        nextCursor = try values.decodeIfPresent(String.self, forKey: .nextCursor)
        directMessages = try values.decodeIfPresent([DirectMessageHit].self, forKey: .directMessages) ?? []
        nextDirectCursor = try values.decodeIfPresent(String.self, forKey: .nextDirectCursor)
    }
}

/// O trecho de uma mensagem achada, com os termos da busca separados do resto.
public enum SearchExcerpt {
    public struct Piece: Hashable, Sendable {
        public var text: String
        public var match: Bool
    }

    /// Texto antes do primeiro termo, para ele caber na linha.
    private static let lead = 24

    public static func pieces(_ content: String, query: String) -> [Piece] {
        var text = content.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let words = query.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        func next(_ from: String.Index) -> Range<String.Index>? {
            words.compactMap { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive], range: from..<text.endIndex) }
                .filter { !$0.isEmpty }
                .min { ($0.lowerBound, $1.upperBound) < ($1.lowerBound, $0.upperBound) }
        }
        if let first = next(text.startIndex), text.distance(from: text.startIndex, to: first.lowerBound) > lead {
            text = "…" + text[text.index(first.lowerBound, offsetBy: -lead)...].drop { $0 == " " }
        }
        var pieces: [Piece] = []
        var position = text.startIndex
        while let range = next(position) {
            if range.lowerBound > position { pieces.append(Piece(text: String(text[position..<range.lowerBound]), match: false)) }
            pieces.append(Piece(text: String(text[range]), match: true))
            position = range.upperBound
        }
        if position < text.endIndex { pieces.append(Piece(text: String(text[position...]), match: false)) }
        return pieces
    }
}
