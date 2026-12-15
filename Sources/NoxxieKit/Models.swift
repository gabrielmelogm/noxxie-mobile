import Foundation

// Espelho dos tipos da API (apps/api/src/*.rs, `rename_all = "camelCase"`) e de
// packages/shared/src/index.ts no repositório noxxie. Campos que a API omite
// quando vazios são opcionais aqui.

public struct User: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var pronouns: String?
    public var bio: String?
    public var banner: String?
    public var avatar: String?
    public var avatarSource: String?
    public var avatarStill: String?
    /// Nome de usuário no Discord de quem só existe em mensagens importadas.
    public var discord: String?
    /// Conta apagada: o id vira o UUID nulo.
    public var removed: Bool?
    /// Só na própria conta (`/me`, login).
    public var email: String?
    public var language: String?

    public init(id: String, name: String, avatar: String? = nil, email: String? = nil) {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.email = email
    }

    /// Até duas iniciais, para quando não há foto.
    public var initials: String {
        let words = name.split(whereSeparator: { $0.isWhitespace }).prefix(2)
        let letters = words.compactMap(\.first).map { String($0).uppercased() }
        return letters.isEmpty ? "?" : letters.joined()
    }
}

public struct AuthSession: Codable, Sendable {
    public var user: User
    public var token: String
    public var discordConsent: Bool?
}

public struct GoogleConfig: Codable, Sendable {
    public var desktopClientId: String?
    public var webClientId: String?
}

public struct Server: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var ownerId: String
    public var icon: String?
    public var description: String?
    public var memberCount: Int?
    public var onlineCount: Int?
}

public enum ChannelKind: String, Codable, Sendable {
    case text, voice, dm
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ChannelKind(rawValue: raw) ?? .unknown
    }
}

public struct ChannelMute: Codable, Hashable, Sendable {
    /// `nil` silencia até a pessoa desfazer.
    public var until: Date?
}

public struct Channel: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var serverId: String?
    public var name: String
    public var type: ChannelKind
    public var source: String?
    public var readOnly: Bool?
    public var isPrivate: Bool?
    public var mute: ChannelMute?

    enum CodingKeys: String, CodingKey {
        case id, serverId, name, type, source, readOnly, mute
        case isPrivate = "private"
    }
}

public struct Attachment: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var filename: String
    public var url: String
    public var size: Int64
    public var contentType: String?
    public var width: Int?
    public var height: Int?
    public var unavailable: Bool?
    public var provider: String?
    public var still: String?
    public var deleted: Bool?

    public var isImage: Bool {
        if provider == "klipy" { return true }
        return contentType?.hasPrefix("image/") ?? false
    }
}

public struct Reaction: Codable, Hashable, Sendable {
    public var emoji: String
    public var count: Int
    public var users: [String]
}

public struct ReplyPreview: Codable, Hashable, Sendable {
    public var id: String
    public var deleted: Bool?
    public var author: User?
    public var content: String?
    public var mentions: [User]?
    public var attachments: Bool?
}

public struct Message: Codable, Hashable, Identifiable, Sendable {
    /// Inteiro de 64 bits enviado como texto.
    public var id: String
    public var channelId: String
    public var clientId: String
    public var author: User
    public var content: String
    public var createdAt: Date
    public var editedAt: Date?
    public var discordId: String?
    public var attachments: [Attachment]?
    public var mentions: [User]?
    public var reactions: [Reaction]?
    public var replyTo: ReplyPreview?
    public var pinnedAt: Date?
    /// Aviso do sistema, como `member_left`.
    public var kind: String?

    /// Ordem numérica do id (ids são crescentes).
    public var sequence: Int64 { Int64(id) ?? 0 }

    /// Conteúdo com `<@uuid>` trocado por `@nome`.
    public var displayContent: String {
        Mentions.render(content, mentions: mentions ?? [])
    }
}

public struct MessagePage: Codable, Sendable {
    public var messages: [Message]
    public var hasMore: Bool
}

public struct SendMessageBody: Codable, Sendable {
    public var clientId: String
    public var content: String
    public var replyTo: String?
    public var files: [String]?

    public init(clientId: String = UUID().uuidString.lowercased(), content: String, replyTo: String? = nil, files: [String]? = nil) {
        self.clientId = clientId
        self.content = content
        self.replyTo = replyTo
        self.files = files
    }
}

public struct LastMessage: Codable, Hashable, Sendable {
    public var id: String
    public var authorId: String?
    public var content: String
    public var createdAt: Date

    public init(id: String, authorId: String?, content: String, createdAt: Date) {
        self.id = id
        self.authorId = authorId
        self.content = content
        self.createdAt = createdAt
    }
}

public struct Conversation: Codable, Hashable, Identifiable, Sendable {
    public var channel: Channel
    /// A outra pessoa da conversa.
    public var user: User
    public var lastMessageId: String?
    public var lastMessage: LastMessage?
    public var startedAt: Date?

    public var id: String { channel.id }
}

public enum PresenceStatus: String, Codable, Sendable {
    case online, idle, dnd, offline

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PresenceStatus(rawValue: raw) ?? .offline
    }
}

public struct Friend: Codable, Hashable, Identifiable, Sendable {
    public var user: User
    public var status: PresenceStatus
    public var since: Date?
    public var id: String { user.id }
}

public struct FriendRequest: Codable, Hashable, Identifiable, Sendable {
    public var user: User
    public var createdAt: Date?
    public var id: String { user.id }
}

public struct FriendList: Codable, Sendable {
    public var friends: [Friend]
    public var incoming: [FriendRequest]
    public var outgoing: [FriendRequest]

    public init(friends: [Friend] = [], incoming: [FriendRequest] = [], outgoing: [FriendRequest] = []) {
        self.friends = friends
        self.incoming = incoming
        self.outgoing = outgoing
    }
}

public struct ReadState: Codable, Hashable, Sendable {
    public var channelId: String
    public var serverId: String?
    public var lastReadId: String
    /// Limitado a 100 pela API.
    public var unread: Int

    public init(channelId: String, serverId: String?, lastReadId: String, unread: Int) {
        self.channelId = channelId
        self.serverId = serverId
        self.lastReadId = lastReadId
        self.unread = unread
    }
}

public struct APIErrorBody: Codable, Sendable {
    public var error: String
}

public enum Mentions {
    /// Troca `<@uuid>` por `@nome` (ou `@alguém`) e `<@everyone>` por `@everyone`.
    public static func render(_ content: String, mentions: [User]) -> String {
        guard content.contains("<@") else { return content }
        let names = Dictionary(mentions.map { ($0.id.lowercased(), $0.name) }, uniquingKeysWith: { a, _ in a })
        var out = ""
        var rest = Substring(content)
        while let start = rest.range(of: "<@") {
            out += rest[..<start.lowerBound]
            let after = rest[start.upperBound...]
            guard let end = after.firstIndex(of: ">") else {
                out += rest[start.lowerBound...]
                return out
            }
            let id = after[..<end].lowercased()
            if id == "everyone" {
                out += "@everyone"
            } else if let name = names[id] {
                out += "@\(name)"
            } else if UUID(uuidString: id) != nil {
                out += "@alguém"
            } else {
                out += rest[start.lowerBound...end]
            }
            rest = after[after.index(after: end)...]
        }
        out += rest
        return out
    }
}
