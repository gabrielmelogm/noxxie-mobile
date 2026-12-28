import Foundation

/// Um convite de servidor (`GET /invites/{code}`, `GET /servers/{id}/invite`,
/// `POST /servers/{id}/invites` e `POST /servers`).
public struct Invite: Codable, Hashable, Sendable {
    public var code: String
    /// O link para compartilhar, como `https://app.noxxie.io/?invite=…`.
    public var url: String
    /// `nil` quando não expira.
    public var expiresAt: Date?
    /// `nil` quando não tem limite de usos.
    public var maxUses: Int?
    public var uses: Int
    /// Só vem na prévia e no link para compartilhar.
    public var server: Server?

    public init(code: String, url: String, expiresAt: Date? = nil, maxUses: Int? = nil, uses: Int = 0, server: Server? = nil) {
        self.code = code
        self.url = url
        self.expiresAt = expiresAt
        self.maxUses = maxUses
        self.uses = uses
        self.server = server
    }

    /// Quantas pessoas ainda podem entrar com ele; `nil` sem limite.
    public var usesLeft: Int? { maxUses.map { max(0, $0 - uses) } }
}

/// Por quanto tempo um convite novo vale.
public enum InviteLifetime: String, Codable, CaseIterable, Sendable {
    case hour = "1h", day = "1d", week = "7d", month = "30d", never
}

public enum InviteCode {
    /// O código de um convite colado pela pessoa: o link do app
    /// (`https://app.noxxie.io/?invite=<uuid>`) ou só o código. `nil` se não
    /// parece um convite.
    public static func parse(_ text: String) -> String? {
        var code = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if code.range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) != nil
            || code.contains("?invite=") || code.contains("&invite=") {
            let withScheme = code.lowercased().hasPrefix("http") ? code : "https://" + code
            code = URLComponents(string: withScheme)?.queryItems?.first { $0.name == "invite" }?.value ?? ""
        }
        guard UUID(uuidString: code) != nil else { return nil }
        return code.lowercased()
    }
}

/// Alguém do servidor (`GET /servers/{id}/members`).
public struct ServerMember: Codable, Hashable, Identifiable, Sendable {
    public var user: User
    public var owner: Bool
    public var status: PresenceStatus?
    /// Os cargos da pessoa, sem o @everyone.
    public var roles: [String]?
    public var id: String { user.id }
}

/// O que `POST /friends/requests` responde.
public enum FriendRelation: String, Codable, Sendable {
    /// Pedido enviado, esperando a outra pessoa.
    case outgoing
    /// Ela já tinha pedido: agora são amigos.
    case friends
}
