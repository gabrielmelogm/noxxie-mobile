import Foundation

/// De onde veio uma mensagem encaminhada, até onde quem lê pode saber.
public struct ForwardOrigin: Codable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        case channel
        /// Canal privado que a pessoa não vê: vem sem nome nem ids.
        case privateChannel = "private"
        /// Servidor de que a pessoa não participa.
        case server
        /// Conversa direta. Os ids só chegam para os dois participantes.
        case direct
        /// O canal não existe mais.
        case unknown
    }

    public var type: String
    public var channelId: String?
    public var channelName: String?
    public var channelType: ChannelKind?
    public var serverId: String?
    public var serverName: String?
    /// Some quando a original é apagada.
    public var messageId: String?

    public var kind: Kind { Kind(rawValue: type) ?? .unknown }

    /// O canal ou a conversa que dá para abrir pela origem.
    public var channel: Channel? {
        guard let channelId, messageId != nil else { return nil }
        switch kind {
        case .channel where channelType == .text:
            return Channel(id: channelId, serverId: serverId, name: channelName ?? "", type: .text)
        case .direct:
            return Channel(id: channelId, serverId: nil, name: "", type: .dm)
        default:
            return nil
        }
    }

    /// "Encaminhada de #geral · Clube". `translate` recebe o texto em português.
    public func label(translate: (String) -> String = { $0 }) -> String {
        switch kind {
        case .channel:
            let place = ["#\(channelName ?? "")", serverName].compactMap { $0 }.joined(separator: " · ")
            return translate("Encaminhada de %@").replacingOccurrences(of: "%@", with: place)
        case .privateChannel: return translate("Encaminhada de um canal privado")
        case .server: return translate("Encaminhada de outro servidor")
        case .direct: return translate("Encaminhada de uma conversa direta")
        case .unknown: return translate("Mensagem encaminhada")
        }
    }
}

/// A cópia da mensagem, como estava quando foi encaminhada.
public struct ForwardedMessage: Codable, Hashable, Sendable {
    /// O que escreveu quem encaminhou. Editar a mensagem muda só isto.
    public var comment: String
    public var content: String
    public var mentions: [User]?
    public var attachments: [Attachment]?
    /// `nil` quando veio de uma conversa direta de que a pessoa não participa.
    public var author: User?
    public var sentAt: Date
    /// Removida pela moderação: `content` é só o aviso.
    public var moderated: String?
    public var origin: ForwardOrigin

    public var displayContent: String { Mentions.render(content, mentions: mentions ?? []) }
}

extension Message {
    /// O texto de quem mandou: numa encaminhada, só o comentário.
    public var ownContent: String { forwarded?.comment ?? content }
    public var displayOwnContent: String { Mentions.render(ownContent, mentions: mentions ?? []) }

    /// O que "Copiar texto" leva: o comentário e o texto encaminhado, sem o aviso para apps antigos.
    public var copyableText: String {
        guard let forwarded else { return displayContent }
        return [displayOwnContent, forwarded.displayContent].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

/// O que aconteceu com um dos destinos: cada um dá certo ou falha sozinho.
public struct ForwardResult: Decodable, Sendable {
    public var channelId: String
    public var message: Message?
    public var error: String?
    public var status: Int?
}

/// Um destino e o id do envio, que se repete na nova tentativa para não duplicar.
public struct ForwardTarget: Codable, Equatable, Sendable {
    public var channelId: String
    public var clientId: String
}

/// Os destinos escolhidos, até 5.
public struct ForwardSelection: Equatable, Sendable {
    public static let limit = 5
    public static let maxComment = 500

    public private(set) var ids: [String] = []
    private var clientIds: [String: String] = [:]

    public init() {}

    public var isFull: Bool { ids.count >= Self.limit }
    public func contains(_ id: String) -> Bool { ids.contains(id) }

    /// Escolhe ou tira; o sexto não entra.
    public mutating func toggle(_ id: String) {
        if let index = ids.firstIndex(of: id) {
            ids.remove(at: index)
        } else if !isFull {
            ids.append(id)
        }
    }

    /// Os destinos do envio. O mesmo destino com o mesmo comentário repete o id.
    public mutating func targets(comment: String) -> [ForwardTarget] {
        ids.map { id in
            let key = "\(id)\n\(comment)"
            let clientId = clientIds[key] ?? UUID().uuidString.lowercased()
            clientIds[key] = clientId
            return ForwardTarget(channelId: id, clientId: clientId)
        }
    }

    /// Depois do envio ficam só os que falharam. Devolve quantos foram.
    public mutating func settle(_ results: [ForwardResult]) -> Int {
        let failed = Set(results.filter { $0.error != nil }.map(\.channelId))
        ids.removeAll { !failed.contains($0) }
        return results.count - failed.count
    }

    /// O comentário sem espaços nas pontas e no limite da API, que conta pontos de código.
    public static func comment(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.unicodeScalars.count > maxComment else { return trimmed }
        return String(String.UnicodeScalarView(trimmed.unicodeScalars.prefix(maxComment)))
    }
}
