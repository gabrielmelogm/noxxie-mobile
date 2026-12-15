import Foundation

/// Eventos que o app trata do WebSocket `/api/realtime`. Todo frame é um
/// objeto com `type`; os outros campos ficam ao lado, em camelCase.
/// Veja `RealtimeEvent` em packages/shared/src/index.ts.
public enum RealtimeEvent: Sendable {
    case ready(peerId: String, resume: String)
    case sessionExpired
    case pong
    case error(operation: String?, message: String)

    /// `serverId` é `nil` nas DMs.
    case messageCreated(Message, serverId: String?)
    case messageUpdated(Message)
    case messageDeleted(channelId: String, messageId: String)
    case messageReactions(channelId: String, messageId: String, reactions: [Reaction])
    case typing(channelId: String, user: User)

    case presenceUpdated(userId: String, status: PresenceStatus)
    case readUpdated(channelId: String, lastReadId: String)
    case dmCreated(Conversation)
    case friendsChanged
    case userUpdated(User)

    case channelCreated(Channel)
    case channelUpdated(Channel)
    case channelDeleted(serverId: String?, channelId: String)
    case channelsChanged(serverId: String)
    case serverUpdated(Server)
    /// `server.deleted`, `server.banned` e `server.left`.
    case serverGone(serverId: String)

    /// Tipo que o app ainda não trata.
    case other(type: String)

    public static func decode(_ data: Data, decoder: JSONDecoder = NoxxieJSON.decoder()) throws -> RealtimeEvent {
        let envelope = try decoder.decode(Envelope.self, from: data)
        func payload<T: Decodable>(_: T.Type) throws -> T { try decoder.decode(T.self, from: data) }

        switch envelope.type {
        case "ready":
            let p = try payload(Ready.self)
            return .ready(peerId: p.peerId, resume: p.resume)
        case "session.expired": return .sessionExpired
        case "pong": return .pong
        case "error":
            let p = try payload(ErrorPayload.self)
            return .error(operation: p.operation, message: p.message)
        case "message.created":
            let p = try payload(MessageCreated.self)
            return .messageCreated(p.message, serverId: p.serverId)
        case "message.updated": return .messageUpdated(try payload(MessagePayload.self).message)
        case "message.deleted":
            let p = try payload(MessageDeleted.self)
            return .messageDeleted(channelId: p.channelId, messageId: p.messageId)
        case "message.reactions":
            let p = try payload(MessageReactions.self)
            return .messageReactions(channelId: p.channelId, messageId: p.messageId, reactions: p.reactions)
        case "typing":
            let p = try payload(Typing.self)
            return .typing(channelId: p.channelId, user: p.user)
        case "presence.updated":
            let p = try payload(Presence.self)
            return .presenceUpdated(userId: p.userId, status: p.status)
        case "read.updated":
            let p = try payload(ReadUpdated.self)
            return .readUpdated(channelId: p.channelId, lastReadId: p.lastReadId)
        case "dm.created": return .dmCreated(try payload(DMCreated.self).conversation)
        case "friends.changed": return .friendsChanged
        case "user.updated": return .userUpdated(try payload(UserPayload.self).user)
        case "channel.created": return .channelCreated(try payload(ChannelPayload.self).channel)
        case "channel.updated": return .channelUpdated(try payload(ChannelPayload.self).channel)
        case "channel.deleted":
            let p = try payload(ChannelDeleted.self)
            return .channelDeleted(serverId: p.serverId, channelId: p.channelId)
        case "channels.changed": return .channelsChanged(serverId: try payload(ServerRef.self).serverId)
        case "server.updated": return .serverUpdated(try payload(ServerPayload.self).server)
        case "server.deleted", "server.banned", "server.left":
            return .serverGone(serverId: try payload(ServerRef.self).serverId)
        default:
            return .other(type: envelope.type)
        }
    }

    private struct Envelope: Decodable { let type: String }
    private struct Ready: Decodable { let peerId: String; let resume: String }
    private struct ErrorPayload: Decodable { let operation: String?; let message: String }
    private struct MessagePayload: Decodable { let message: Message }
    private struct MessageCreated: Decodable { let message: Message; let serverId: String? }
    private struct MessageDeleted: Decodable { let channelId: String; let messageId: String }
    private struct MessageReactions: Decodable { let channelId: String; let messageId: String; let reactions: [Reaction] }
    private struct Typing: Decodable { let channelId: String; let user: User }
    private struct Presence: Decodable { let userId: String; let status: PresenceStatus }
    private struct ReadUpdated: Decodable { let channelId: String; let lastReadId: String }
    private struct DMCreated: Decodable { let conversation: Conversation }
    private struct UserPayload: Decodable { let user: User }
    private struct ChannelPayload: Decodable { let channel: Channel }
    private struct ChannelDeleted: Decodable { let serverId: String?; let channelId: String }
    private struct ServerRef: Decodable { let serverId: String }
    private struct ServerPayload: Decodable { let server: Server }
}

/// Comandos que o app manda pelo WebSocket.
public enum RealtimeCommand: Sendable, Equatable {
    case authenticate(token: String, resume: ResumeToken?)
    case ping
    /// Assina os eventos do servidor na tela (`nil` para nenhum).
    case watchServer(String?)
    case typingStart(channelId: String)
    case setPresence(PresenceStatus)

    public struct ResumeToken: Codable, Sendable, Equatable {
        public var peerId: String
        public var proof: String
        public init(peerId: String, proof: String) {
            self.peerId = peerId
            self.proof = proof
        }
    }

    public func encoded() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data: Data
        switch self {
        case let .authenticate(token, resume):
            struct Frame: Encodable { let type = "authenticate"; let token: String; let resume: ResumeToken? }
            data = try encoder.encode(Frame(token: token, resume: resume))
        case .ping:
            struct Frame: Encodable { let type = "ping" }
            data = try encoder.encode(Frame())
        case let .watchServer(serverId):
            struct Frame: Encodable {
                let type = "server.watch"
                let serverId: String?
                // `serverId: null` explícito: a API espera o campo.
                func encode(to encoder: Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(type, forKey: .type)
                    try c.encode(serverId, forKey: .serverId)
                }
                enum CodingKeys: String, CodingKey { case type, serverId }
            }
            data = try encoder.encode(Frame(serverId: serverId))
        case let .typingStart(channelId):
            struct Frame: Encodable { let type = "typing.start"; let channelId: String }
            data = try encoder.encode(Frame(channelId: channelId))
        case let .setPresence(status):
            struct Frame: Encodable { let type = "presence.set"; let status: PresenceStatus }
            data = try encoder.encode(Frame(status: status))
        }
        return String(decoding: data, as: UTF8.self)
    }
}
