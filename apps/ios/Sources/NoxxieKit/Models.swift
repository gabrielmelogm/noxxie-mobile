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
    /// `google`, `discord`, `gif` ou `upload` (foto enviada, em `/api/files/…`).
    public var avatarSource: String?
    public var avatarStill: String?
    public var bannerGif: String?
    public var bannerStill: String?
    /// Nome de usuário no Discord de quem só existe em mensagens importadas.
    public var discord: String?
    /// Conta apagada: o id vira o UUID nulo.
    public var removed: Bool?
    /// Só na própria conta (`/me`, login).
    public var email: String?
    public var language: String?

    // Plano Pro. Tudo opcional: servidores antigos não mandam.
    /// Selo visível: a pessoa é Pro e escolheu mostrar (omitido nos outros casos).
    public var pro: Bool?
    /// Lugares do selo (`profile`, `messages`, `members`), só com `pro` ou na própria conta.
    public var proBadgeIn: [String]?
    /// Só na própria conta: plano em vigor (Pro vencido volta a ser grátis).
    public var plan: PlanName?
    /// Só na própria conta: fim do Pro, ou `nil` sem data para acabar.
    public var proUntil: Date?
    /// Só na própria conta: quando o Pro foi concedido.
    public var proSince: Date?
    /// Só na própria conta, com Pro ativo: `beta` (grátis durante o beta) ou `admin`.
    public var proSource: String?
    /// Só na própria conta: mostrar o selo Pro.
    public var showProBadge: Bool?
    /// Só na própria conta: a explicação do modo mesa não aparece mais.
    public var tableTipHidden: Bool?
    /// Só na própria conta: limites do plano em vigor.
    public var limits: PlanLimits?
    /// Só na própria conta: quanto a foto enviada ocupa na nuvem.
    public var avatarBytes: Int64?
    /// Só na própria conta.
    public var admin: Bool?
    /// Só na própria conta: falta aceitar os termos da versão `termsVersion`.
    public var termsPending: Bool?
    public var termsVersion: String?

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
    /// A categoria, na lista de canais e no `channel.created`. Nos outros eventos não vem: continua a mesma.
    public var categoryId: String?
    /// Sala de voz em modo mesa. Falta nos servidores antigos.
    public var tableMode: Bool?

    enum CodingKeys: String, CodingKey {
        case id, serverId, name, type, source, readOnly, mute, categoryId, tableMode
        case isPrivate = "private"
    }

    public init(id: String, serverId: String?, name: String, type: ChannelKind) {
        self.id = id
        self.serverId = serverId
        self.name = name
        self.type = type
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
    /// Prévia do primeiro link. Muda por `message.updated` quando fica pronta.
    public var linkPreview: LinkPreview?
    /// A mensagem que esta encaminha. `content` e `attachments` só repetem o texto para apps antigos.
    public var forwarded: ForwardedMessage?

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
    public var gif: GifChoice?
    /// `false` envia o link sem a prévia; sem o campo, a API decide.
    public var linkPreview: Bool?

    public init(clientId: String = UUID().uuidString.lowercased(), content: String, replyTo: String? = nil, files: [String]? = nil,
                gif: GifChoice? = nil, linkPreview: Bool? = nil) {
        self.clientId = clientId
        self.content = content
        self.replyTo = replyTo
        self.files = files
        self.gif = gif
        self.linkPreview = linkPreview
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
    /// A primeira não lida: diz onde abrir uma conversa que nunca foi lida.
    public var firstUnreadId: String?

    public init(channelId: String, serverId: String?, lastReadId: String, unread: Int, firstUnreadId: String? = nil) {
        self.channelId = channelId
        self.serverId = serverId
        self.lastReadId = lastReadId
        self.unread = unread
        self.firstUnreadId = firstUnreadId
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

// MARK: - Chamadas de voz

/// Quem está numa sala de voz (`VoiceParticipant` em packages/shared).
public struct VoiceParticipant: Codable, Hashable, Identifiable, Sendable {
    public var peerId: String
    public var user: User
    /// Microfone desligado, pela pessoa ou pela moderação (`serverMuted`).
    public var muted: Bool
    /// Silenciado pela moderação: o app descarta a voz dessa pessoa.
    public var serverMuted: Bool?
    public var deafened: Bool
    public var screen: Bool
    public var camera: Bool?
    public var screenAudio: Bool?
    /// O app da pessoa conhece o modo mesa. `false` nas versões antigas.
    public var tables: Bool?
    /// Onde a pessoa está sentada, com a sala em modo mesa.
    public var seat: TableSeat?

    public var id: String { peerId }

    public init(peerId: String, user: User, muted: Bool = false, serverMuted: Bool? = nil, deafened: Bool = false,
                screen: Bool = false, camera: Bool? = nil, screenAudio: Bool? = nil, tables: Bool? = nil, seat: TableSeat? = nil) {
        self.peerId = peerId
        self.user = user
        self.muted = muted
        self.serverMuted = serverMuted
        self.deafened = deafened
        self.screen = screen
        self.camera = camera
        self.screenAudio = screenAudio
        self.tables = tables
        self.seat = seat
    }
}

/// Servidor STUN/TURN de `GET /voice/config`. `urls` vem como texto ou lista.
public struct IceServer: Codable, Hashable, Sendable {
    public var urls: [String]
    public var username: String?
    public var credential: String?

    public init(urls: [String], username: String? = nil, credential: String? = nil) {
        self.urls = urls
        self.username = username
        self.credential = credential
    }

    enum CodingKeys: String, CodingKey { case urls, username, credential }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let list = try? c.decode([String].self, forKey: .urls) {
            urls = list
        } else {
            urls = [try c.decode(String.self, forKey: .urls)]
        }
        username = try c.decodeIfPresent(String.self, forKey: .username)
        credential = try c.decodeIfPresent(String.self, forKey: .credential)
    }
}

public struct IceConfig: Codable, Sendable {
    public var iceServers: [IceServer]
}

/// O que um stream de vídeo de outra pessoa carrega.
public enum VideoSource: String, Codable, Hashable, Sendable {
    case screen, camera
}

/// Sinalização WebRTC entre duas pessoas da chamada, repassada pela API
/// (`SignalPayload` em packages/shared).
public struct SignalPayload: Codable, Hashable, Sendable {
    public struct Description: Codable, Hashable, Sendable {
        /// `offer`, `answer`, `pranswer` ou `rollback`.
        public var type: String
        public var sdp: String?
        public init(type: String, sdp: String?) {
            self.type = type
            self.sdp = sdp
        }
    }

    public struct Candidate: Codable, Hashable, Sendable {
        public var candidate: String
        public var sdpMid: String?
        public var sdpMLineIndex: Int?
        public var usernameFragment: String?
        public init(candidate: String, sdpMid: String?, sdpMLineIndex: Int?, usernameFragment: String? = nil) {
            self.candidate = candidate
            self.sdpMid = sdpMid
            self.sdpMLineIndex = sdpMLineIndex
            self.usernameFragment = usernameFragment
        }
    }

    public var description: Description?
    public var candidate: Candidate?
    /// Nome dos streams de vídeo de quem manda a descrição.
    public var streams: [String: VideoSource]?
    /// De quem recebe para quem compartilha a tela: parar (`true`) ou voltar a mandar.
    public var screenPaused: Bool?
    /// Idem, só o áudio da tela.
    public var screenAudioPaused: Bool?

    public init(description: Description? = nil, candidate: Candidate? = nil, streams: [String: VideoSource]? = nil,
                screenPaused: Bool? = nil, screenAudioPaused: Bool? = nil) {
        self.description = description
        self.candidate = candidate
        self.streams = streams
        self.screenPaused = screenPaused
        self.screenAudioPaused = screenAudioPaused
    }
}
