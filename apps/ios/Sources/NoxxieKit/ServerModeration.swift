import Foundation

// Moderação do servidor: cargos e permissões, filtro de palavras e castigos.
// Espelho de `apps/api/src/moderation` e de `PERMISSIONS` em packages/shared.

/// Bits de `Role.permissions`.
public struct ServerPermissions: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let manageServer = Self(rawValue: 1)
    public static let manageChannels = Self(rawValue: 2)
    public static let manageRoles = Self(rawValue: 4)
    public static let createInvite = Self(rawValue: 8)
    public static let manageMessages = Self(rawValue: 16)
    public static let mentionEveryone = Self(rawValue: 32)
    public static let banMembers = Self(rawValue: 64)
    public static let pinMessages = Self(rawValue: 128)
    public static let callMembers = Self(rawValue: 256)
    public static let muteMembers = Self(rawValue: 512)
    public static let moveMembers = Self(rawValue: 1024)
    /// Dar castigo: impedir alguém de falar por um tempo.
    public static let timeoutMembers = Self(rawValue: 2048)
    /// Ver e mudar o filtro de palavras.
    public static let manageFilter = Self(rawValue: 4096)
    public static let all = Self(rawValue: 8191)

    public init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(Int.self) }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Um cargo (`GET /servers/{id}/roles`). `everyone` é o @everyone, que todo mundo tem.
public struct Role: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// `0xRRGGBB`, ou `nil` na cor padrão.
    public var color: UInt32?
    /// Quanto maior, mais alto; o @everyone é 0.
    public var position: Int
    public var permissions: ServerPermissions
    public var everyone: Bool

    public init(id: String, name: String, color: UInt32? = nil, position: Int, permissions: ServerPermissions = [], everyone: Bool = false) {
        self.id = id
        self.name = name
        self.color = color
        self.position = position
        self.permissions = permissions
        self.everyone = everyone
    }
}

/// O que alguém pode fazer num servidor.
public struct ServerAccess: Equatable, Sendable {
    public var owner: Bool
    public var permissions: ServerPermissions
    /// Posição do cargo mais alto (0: só o @everyone).
    public var top: Int
    /// O cargo mais alto, para explicar a hierarquia.
    public var topRole: String?

    public init(owner: Bool, held roles: [Role]) {
        self.owner = owner
        permissions = owner ? .all : roles.reduce(into: []) { $0.formUnion($1.permissions) }
        let highest = roles.filter { !$0.everyone }.max { $0.position < $1.position }
        top = highest?.position ?? 0
        topRole = highest?.name
    }

    public init(member: ServerMember, roles: [Role]) {
        self.init(owner: member.owner, held: roles.filter { $0.everyone || member.roles?.contains($0.id) == true })
    }

    public func can(_ permission: ServerPermissions) -> Bool { owner || permissions.contains(permission) }
    public func outranks(_ role: Role) -> Bool { owner || role.position < top }
    /// Ninguém está acima do dono.
    public func outranks(_ other: ServerAccess) -> Bool { !other.owner && (owner || other.top < top) }

    /// Pode ligar ou desligar "Dar castigo" neste cargo: só quem gerencia cargos,
    /// está acima dele e tem a permissão.
    public func canToggleTimeouts(of role: Role) -> Bool {
        !role.everyone && can(.manageRoles) && outranks(role) && can(.timeoutMembers)
    }
}

// MARK: - Filtro de palavras

/// O que o servidor não quer nas mensagens, além do filtro geral do Noxxie.
public struct ServerFilter: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var words: [String]
    /// Sites, como `site.com`.
    public var links: [String]
    /// Cargos e canais que ficam de fora.
    public var roles: [String]
    public var channels: [String]

    public init(enabled: Bool = true, words: [String] = [], links: [String] = [], roles: [String] = [], channels: [String] = []) {
        self.enabled = enabled
        self.words = words
        self.links = links
        self.roles = roles
        self.channels = channels
    }

    /// Igual a menos da ordem das listas.
    public func matches(_ other: ServerFilter) -> Bool {
        enabled == other.enabled && Set(words) == Set(other.words) && Set(links) == Set(other.links)
            && Set(roles) == Set(other.roles) && Set(channels) == Set(other.channels)
    }
}

public struct FilterMatch: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case word, link }
    public var kind: Kind
    /// A palavra ou o site da lista.
    public var term: String
    public init(kind: Kind, term: String) {
        self.kind = kind
        self.term = term
    }
}

/// O que a pessoa digita, do jeito que vai para as listas.
public enum FilterInput {
    /// O máximo de cada lista e de cada palavra, como na API.
    public static let listMax = 200
    public static let wordMax = 50

    /// `nil` com menos de 2 letras ou números.
    public static func word(_ text: String) -> String? {
        let word = text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        guard word.filter({ $0.isLetter || $0.isNumber }).count >= 2, word.count <= wordMax else { return nil }
        return word
    }

    /// O domínio, com ou sem https, www e caminho. `nil` se não parece um endereço.
    public static func site(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        let hasScheme = text.range(of: "^[a-z][a-z0-9+.-]*://", options: [.regularExpression, .caseInsensitive]) != nil
        guard let url = URL(string: hasScheme ? text : "https://" + text),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), var host = url.host()?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        if host.hasSuffix(".") { host.removeLast() }
        // A API confere e guarda em punycode; aqui basta parecer um domínio.
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }), labels.last?.contains(where: \.isLetter) == true else { return nil }
        return host
    }

    /// Se duas palavras são a mesma para o filtro: sem maiúsculas nem acentos.
    public static func same(_ a: String, _ b: String) -> Bool { fold(a) == fold(b) }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}

// MARK: - Castigos

/// Quanto dura um castigo, em segundos.
public enum TimeoutDuration: Int, CaseIterable, Sendable {
    case minute = 60, fiveMinutes = 300, tenMinutes = 600, hour = 3600, day = 86_400, week = 604_800
}

/// O castigo como a própria pessoa vê (`GET /me/timeouts`).
public struct OwnTimeout: Codable, Hashable, Sendable {
    public var serverId: String
    public var serverName: String
    public var reason: String
    public var createdAt: Date
    public var expiresAt: Date

    public init(serverId: String, serverName: String, reason: String, createdAt: Date, expiresAt: Date) {
        self.serverId = serverId
        self.serverName = serverName
        self.reason = reason
        self.createdAt = createdAt
        self.expiresAt = expiresAt
    }
}

/// O castigo como vê quem pode dar.
public struct ServerTimeout: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var user: User
    /// `nil` quando a conta de quem deu não existe mais.
    public var by: User?
    public var reason: String
    public var durationSeconds: Int
    public var createdAt: Date
    public var expiresAt: Date
    /// Só quando foi encerrado antes do prazo.
    public var endedAt: Date?
    public var endedBy: User?
}

public struct ServerTimeouts: Codable, Equatable, Sendable {
    public var active: [ServerTimeout]
    /// Os últimos que terminaram, do mais recente para o mais antigo.
    public var history: [ServerTimeout]

    public init(active: [ServerTimeout] = [], history: [ServerTimeout] = []) {
        self.active = active
        self.history = history
    }
}

public enum TimeoutReason {
    public static let max = 300

    /// O motivo sem espaços sobrando; `nil` com menos de 3 caracteres.
    public static func parse(_ text: String) -> String? {
        let reason = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A API conta pontos de código, como o `chars()` do Rust.
        return (3...max).contains(reason.unicodeScalars.count) ? reason : nil
    }
}

/// Quanto falta, arredondado para cima no minuto (ou na hora, com mais de um dia).
public enum TimeLeft: Equatable, Sendable {
    case minutes(Int)
    case hours(Int, minutes: Int)
    case days(Int, hours: Int)

    public init(until end: Date, now: Date) {
        let total = max(1, Int((end.timeIntervalSince(now) / 60).rounded(.up)))
        if total < 60 {
            self = .minutes(total)
        } else if total < 24 * 60 {
            self = .hours(total / 60, minutes: total % 60)
        } else {
            let hours = (total + 59) / 60
            self = .days(hours / 24, hours: hours % 24)
        }
    }

    /// Quando o texto muda, ou o castigo acaba.
    public static func nextChange(of ends: [Date], now: Date) -> Date? {
        ends.filter { $0 > now }.map { end in
            let left = end.timeIntervalSince(now).truncatingRemainder(dividingBy: 60)
            return now.addingTimeInterval(left > 0 ? left : 60)
        }.min()
    }
}

// MARK: - Recusas

/// A API recusou por causa da moderação do servidor. Vem ao lado de `error`.
public struct ModerationRefusal: Error, Equatable, Sendable {
    public enum Cause: Equatable, Sendable {
        /// Uma palavra ou um site da lista do servidor.
        case filter(FilterMatch)
        /// A pessoa está de castigo.
        case timedOut(expiresAt: Date?)
    }
    /// A mensagem da API, em português.
    public var message: String
    public var cause: Cause

    public init(message: String, cause: Cause) {
        self.message = message
        self.cause = cause
    }

    /// `nil` se a resposta é outro erro.
    public init?(_ data: Data, decoder: JSONDecoder = NoxxieJSON.decoder()) {
        struct Body: Decodable {
            let error: String
            let code: String?
            let kind: FilterMatch.Kind?
            let term: String?
            let expiresAt: Date?
        }
        guard let body = try? decoder.decode(Body.self, from: data) else { return nil }
        switch body.code {
        case "server_filter":
            guard let kind = body.kind, let term = body.term else { return nil }
            self.init(message: body.error, cause: .filter(FilterMatch(kind: kind, term: term)))
        case "timed_out":
            self.init(message: body.error, cause: .timedOut(expiresAt: body.expiresAt))
        default:
            return nil
        }
    }
}
