import Foundation

/// Prévia do primeiro link de uma mensagem, montada pela API. Nenhum campo
/// inesperado impede a mensagem de aparecer: a decodificação nunca falha.
public struct LinkPreview: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case loading, none, article, video, reel, post
    }

    public struct Image: Codable, Hashable, Sendable {
        public var url: String
        public var width: Int?
        public var height: Int?
    }

    public struct Author: Codable, Hashable, Sendable {
        public var name: String
        public var handle: String?
    }

    public var url: String
    /// Domínio sem "www".
    public var site: String
    public var kind: Kind
    public var title: String?
    /// Também o texto de um post do X.
    public var description: String?
    public var image: Image?
    public var icon: String?
    public var author: Author?
    public var publishedAt: Date?
    /// Em segundos.
    public var duration: Double?
    public var player: String?

    public init(from decoder: Decoder) throws {
        let fields = try? decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
            (try? fields?.decodeIfPresent(type, forKey: key)) ?? nil
        }
        func text(_ key: CodingKeys) -> String? {
            read(String.self, key).flatMap { $0.isEmpty ? nil : $0 }
        }
        let link = text(.url) ?? ""
        url = link
        site = text(.site) ?? URL(string: link)?.host ?? link
        // Um tipo que esta versão não conhece vira o cartão sem prévia.
        kind = read(String.self, .kind).flatMap(Kind.init(rawValue:)) ?? .none
        title = text(.title)
        description = text(.description)
        image = read(Image.self, .image)
        icon = text(.icon)
        author = read(Author.self, .author)
        publishedAt = read(Date.self, .publishedAt)
        duration = read(Double.self, .duration)
        player = text(.player)
    }

    /// Quanto a API pode demorar para buscar a prévia.
    public static let patience: TimeInterval = 15

    /// O tipo a mostrar: uma busca que passou de 15 s não vem mais.
    public func shownKind(createdAt: Date, now: Date = Date()) -> Kind {
        kind == .loading && now.timeIntervalSince(createdAt) > Self.patience ? .none : kind
    }

    /// A resposta do envio pode chegar depois do evento com a prévia pronta: não volta a "buscando".
    public func keepingFinished(_ known: LinkPreview?) -> LinkPreview {
        guard kind == .loading, let known, known.url == url else { return self }
        return known
    }

    /// O link, só se for `http(s)`.
    public var link: URL? {
        guard let url = URL(string: url), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return url
    }

    /// Caminho do player, só se for a página de embed da própria API.
    public var playerPath: String? {
        guard let player, player.range(of: "^/api/embed/[A-Za-z0-9_-]+/[A-Za-z0-9_-]+$", options: .regularExpression) != nil
        else { return nil }
        return player
    }

    /// Toca dentro do app.
    public var playable: Bool { (kind == .video || kind == .reel) && playerPath != nil }

    /// A linha embaixo do título. Num vídeo, quem fez diz mais que a descrição, quase sempre uma lista de links.
    public var byline: String? { kind == .video || kind == .reel ? author?.name ?? description : description }

    /// Letra do ícone quando o site não tem um.
    public var initial: String { site.first.map { String($0).uppercased() } ?? "?" }
}

/// O link do rascunho e se a pessoa tirou a prévia dele.
public struct LinkDraft: Equatable, Sendable {
    public private(set) var url: String?
    public private(set) var removed = false

    public init() {}

    /// Trocar o link traz a prévia de volta.
    public mutating func update(_ text: String) {
        let next = Self.firstLink(in: text)
        guard next != url else { return }
        url = next
        removed = false
    }

    public mutating func setRemoved(_ value: Bool) { removed = value && url != nil }

    /// `linkPreview` do envio: `false` só quando a pessoa tirou a prévia.
    public var sendFlag: Bool? { removed ? false : nil }

    /// O primeiro link que ganha prévia: fora de código e que não é convite do noxxie.
    public static func firstLink(in text: String) -> String? {
        let visible = text
            .replacingOccurrences(of: "```[\\s\\S]*?(```|$)", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "`[^`\\n]*`", with: " ", options: .regularExpression)
        var rest = visible[...]
        while let range = rest.range(of: "https?://[^\\s<>\"]+", options: [.regularExpression, .caseInsensitive]) {
            let link = trimmed(String(rest[range]))
            rest = rest[range.upperBound...]
            guard let host = URLComponents(string: link)?.host, !host.isEmpty else { continue }
            let lowered = host.lowercased()
            if lowered == "noxxie.io" || lowered.hasSuffix(".noxxie.io"), InviteCode.parse(link) != nil { continue }
            return link
        }
        return nil
    }

    /// Tira a pontuação da frase; um ")" fica se abriu dentro do link.
    private static func trimmed(_ link: String) -> String {
        var link = link
        while let last = link.last {
            if last == ")" {
                guard link.filter({ $0 == ")" }).count > link.filter({ $0 == "(" }).count else { break }
            } else if !".,;:!?'*]}".contains(last) {
                break
            }
            link.removeLast()
        }
        return link
    }
}
