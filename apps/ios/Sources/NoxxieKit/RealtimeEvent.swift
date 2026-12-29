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
    /// `unread`: o que ainda falta ler; servidores antigos não mandam.
    case readUpdated(channelId: String, lastReadId: String, unread: Int?)
    case dmCreated(Conversation)
    case friendsChanged
    /// A própria pessoa bloqueou ou desbloqueou alguém, neste ou em outro aparelho.
    case blocksChanged
    case userUpdated(User)
    /// Um admin mudou a configuração remota (limites ou preço): recarregar `/me` e `/config`.
    case configUpdated
    /// O plano da pessoa mudou (Pro concedido ou retirado): recarregar `/me`.
    case planUpdated

    case channelCreated(Channel)
    case channelUpdated(Channel)
    case channelDeleted(serverId: String?, channelId: String)
    case channelsChanged(serverId: String)
    /// As categorias ou a ordem dos canais mudaram: recarregar as duas listas.
    case categoriesChanged(serverId: String)
    /// A pessoa recolheu ou abriu uma categoria, talvez em outro aparelho.
    case categoryCollapsed(serverId: String, categoryId: String, collapsed: Bool)
    case serverUpdated(Server)
    /// `server.deleted`, `server.banned` e `server.left`.
    case serverGone(serverId: String)

    /// A pessoa ficou de castigo num servidor, ou ele foi encerrado antes do prazo (`nil`).
    case timeoutUpdated(serverId: String, serverName: String, timeout: OwnTimeout?)
    /// Os castigos do servidor mudaram: só chega a quem pode dar.
    case timeoutsChanged(serverId: String)
    /// Os cargos ou as pessoas do servidor assinado mudaram.
    case membershipChanged(serverId: String)

    /// Quem está em cada sala de voz do servidor assinado.
    case serverSnapshot(serverId: String?, channels: [String: [VoiceParticipant]])
    /// `table`: a sala está em modo mesa.
    case voiceParticipants(serverId: String, channelId: String, participants: [VoiceParticipant], table: TableRoom?)
    /// Entramos na sala: `peerId` é o nosso nesta chamada.
    case voiceJoined(channelId: String, peerId: String, participants: [VoiceParticipant], table: TableRoom?)
    /// Alguém da sala (a própria pessoa também) sentou numa cadeira.
    case voiceSeat(channelId: String, peerId: String, seat: TableSeat)
    /// Saímos da sala. `reason`: left, replaced, removed, access, moved
    /// (com `by` e `to`) ou disconnected (com `by`).
    case voiceLeft(channelId: String, reason: String, by: User?, to: Channel?)
    case voiceSignal(channelId: String, peerId: String, data: SignalPayload)
    /// Alguém na sala está chamando a pessoa.
    case voiceRing(VoiceRing)
    case voiceRingEnded(callerId: String, userId: String, channelId: String)
    /// Alguém reagiu na chamada (`thumbsUp`, `heart`…), visível por alguns segundos.
    case voiceReaction(channelId: String, peerId: String, reaction: String)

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
            return .readUpdated(channelId: p.channelId, lastReadId: p.lastReadId, unread: p.unread)
        case "dm.created": return .dmCreated(try payload(DMCreated.self).conversation)
        case "friends.changed": return .friendsChanged
        case "blocks.changed": return .blocksChanged
        case "user.updated": return .userUpdated(try payload(UserPayload.self).user)
        case "config.updated": return .configUpdated
        case "plan.updated": return .planUpdated
        case "channel.created": return .channelCreated(try payload(ChannelPayload.self).channel)
        case "channel.updated": return .channelUpdated(try payload(ChannelPayload.self).channel)
        case "channel.deleted":
            let p = try payload(ChannelDeleted.self)
            return .channelDeleted(serverId: p.serverId, channelId: p.channelId)
        case "channels.changed": return .channelsChanged(serverId: try payload(ServerRef.self).serverId)
        case "categories.changed": return .categoriesChanged(serverId: try payload(ServerRef.self).serverId)
        case "category.collapsed":
            let p = try payload(CategoryCollapsed.self)
            return .categoryCollapsed(serverId: p.serverId, categoryId: p.categoryId, collapsed: p.collapsed)
        case "server.updated": return .serverUpdated(try payload(ServerPayload.self).server)
        case "server.deleted", "server.banned", "server.left":
            return .serverGone(serverId: try payload(ServerRef.self).serverId)
        case "timeout.updated":
            let p = try payload(TimeoutUpdated.self)
            return .timeoutUpdated(serverId: p.serverId, serverName: p.serverName, timeout: p.timeout)
        case "timeouts.changed": return .timeoutsChanged(serverId: try payload(ServerRef.self).serverId)
        case "roles.updated", "member.joined", "member.updated", "member.left":
            return .membershipChanged(serverId: try payload(ServerRef.self).serverId)
        case "server.snapshot":
            let p = try payload(ServerSnapshot.self)
            return .serverSnapshot(serverId: p.serverId, channels: p.channels)
        case "voice.participants":
            let p = try payload(VoiceParticipants.self)
            return .voiceParticipants(serverId: p.serverId, channelId: p.channelId, participants: p.participants, table: p.table)
        case "voice.joined":
            let p = try payload(VoiceJoined.self)
            return .voiceJoined(channelId: p.channelId, peerId: p.peerId, participants: p.participants, table: p.table)
        case "voice.seat":
            let p = try payload(VoiceSeat.self)
            return .voiceSeat(channelId: p.channelId, peerId: p.peerId, seat: p.seat)
        case "voice.left":
            let p = try payload(VoiceLeft.self)
            return .voiceLeft(channelId: p.channelId, reason: p.reason, by: p.by, to: p.to)
        case "voice.signal":
            let p = try payload(VoiceSignal.self)
            return .voiceSignal(channelId: p.channelId, peerId: p.peerId, data: p.data)
        case "voice.ring":
            return .voiceRing(try payload(VoiceRing.self))
        case "voice.ring.ended":
            let p = try payload(VoiceRingEnded.self)
            return .voiceRingEnded(callerId: p.caller.id, userId: p.user.id, channelId: p.channelId)
        case "voice.reaction":
            let p = try payload(VoiceReaction.self)
            return .voiceReaction(channelId: p.channelId, peerId: p.peerId, reaction: p.reaction)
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
    private struct ReadUpdated: Decodable { let channelId: String; let lastReadId: String; let unread: Int? }
    private struct DMCreated: Decodable { let conversation: Conversation }
    private struct UserPayload: Decodable { let user: User }
    private struct ChannelPayload: Decodable { let channel: Channel }
    private struct ChannelDeleted: Decodable { let serverId: String?; let channelId: String }
    private struct CategoryCollapsed: Decodable { let serverId: String; let categoryId: String; let collapsed: Bool }
    private struct ServerRef: Decodable { let serverId: String }
    private struct TimeoutUpdated: Decodable { let serverId: String; let serverName: String; let timeout: OwnTimeout? }
    private struct ServerPayload: Decodable { let server: Server }
    private struct ServerSnapshot: Decodable { let serverId: String?; let channels: [String: [VoiceParticipant]] }
    private struct VoiceParticipants: Decodable { let serverId: String; let channelId: String; let participants: [VoiceParticipant]; let table: TableRoom? }
    private struct VoiceJoined: Decodable { let channelId: String; let peerId: String; let participants: [VoiceParticipant]; let table: TableRoom? }
    private struct VoiceSeat: Decodable { let channelId: String; let peerId: String; let seat: TableSeat }
    private struct VoiceLeft: Decodable { let channelId: String; let reason: String; let by: User?; let to: Channel? }
    private struct VoiceSignal: Decodable { let channelId: String; let peerId: String; let data: SignalPayload }
    private struct VoiceRingEnded: Decodable { let caller: User; let user: User; let channelId: String }
    private struct VoiceReaction: Decodable { let channelId: String; let peerId: String; let reaction: String }
}

/// `voice.ring`: alguém chama a pessoa para a sala em que está.
public struct VoiceRing: Decodable, Hashable, Sendable {
    public var caller: User
    public var serverId: String
    public var serverName: String
    public var channelId: String
    public var channelName: String
    public var expiresInMs: Int
}

/// Comandos que o app manda pelo WebSocket.
public enum RealtimeCommand: Sendable, Equatable {
    case authenticate(token: String, resume: ResumeToken?)
    case ping
    /// Assina os eventos do servidor na tela (`nil` para nenhum).
    case watchServer(String?)
    case typingStart(channelId: String)
    case setPresence(PresenceStatus)
    /// `resume`: voltando à chamada depois de o realtime cair, com o mesmo id.
    /// `seat`: a cadeira de antes da queda, para sentar nela de novo.
    case voiceJoin(channelId: String, muted: Bool, deafened: Bool, resume: Bool, seat: TableSeat? = nil)
    /// Senta numa cadeira das mesas da sala.
    case voiceSeat(TableSeat)
    /// Senta numa mesa nova; o servidor escolhe o número.
    case voiceNewTable
    case voiceLeave
    case voiceState(muted: Bool, deafened: Bool, camera: Bool = false)
    case voiceSignal(peerId: String, data: SignalPayload)
    case voiceRingDecline(callerId: String)
    /// Chama alguém do servidor para a sala de voz em que a pessoa está.
    case voiceRing(userId: String)
    /// Reage na chamada; `reaction` é um id de `VoiceReactions.all`.
    case voiceReact(reaction: String)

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
        case let .voiceJoin(channelId, muted, deafened, resume, seat):
            // `tables`: este app conhece o modo mesa.
            struct Frame: Encodable { let type = "voice.join"; let channelId: String; let muted: Bool; let deafened: Bool; let resume: Bool; let tables = true; let seat: TableSeat? }
            data = try encoder.encode(Frame(channelId: channelId, muted: muted, deafened: deafened, resume: resume, seat: seat))
        case let .voiceSeat(seat):
            struct Frame: Encodable { let type = "voice.seat"; let table: Int; let chair: Int }
            data = try encoder.encode(Frame(table: seat.table, chair: seat.chair))
        case .voiceNewTable:
            struct Frame: Encodable { let type = "voice.table.new" }
            data = try encoder.encode(Frame())
        case .voiceLeave:
            struct Frame: Encodable { let type = "voice.leave" }
            data = try encoder.encode(Frame())
        case let .voiceState(muted, deafened, camera):
            struct Frame: Encodable {
                let type = "voice.state"; let muted: Bool; let deafened: Bool
                let screen = false; let camera: Bool; let screenAudio = false
            }
            data = try encoder.encode(Frame(muted: muted, deafened: deafened, camera: camera))
        case let .voiceSignal(peerId, payload):
            struct Frame: Encodable { let type = "voice.signal"; let peerId: String; let data: SignalPayload }
            data = try encoder.encode(Frame(peerId: peerId, data: payload))
        case let .voiceRingDecline(callerId):
            struct Frame: Encodable { let type = "voice.ring.decline"; let callerId: String }
            data = try encoder.encode(Frame(callerId: callerId))
        case let .voiceRing(userId):
            struct Frame: Encodable { let type = "voice.ring"; let userId: String }
            data = try encoder.encode(Frame(userId: userId))
        case let .voiceReact(reaction):
            struct Frame: Encodable { let type = "voice.react"; let reaction: String }
            data = try encoder.encode(Frame(reaction: reaction))
        }
        return String(decoding: data, as: UTF8.self)
    }
}

/// As reações da chamada que a API aceita, na ordem do seletor.
public enum VoiceReactions {
    public static let all: [(id: String, emoji: String)] = [
        ("thumbsUp", "👍"), ("heart", "❤️"), ("laugh", "😂"), ("party", "🎉"),
        ("clap", "👏"), ("fire", "🔥"), ("wow", "😮"), ("sad", "😢"),
    ]

    public static func emoji(_ id: String) -> String? { all.first { $0.id == id }?.emoji }
}
