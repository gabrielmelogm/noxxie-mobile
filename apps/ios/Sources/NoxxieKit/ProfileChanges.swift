public enum InterfaceLanguage: String, CaseIterable, Sendable {
    case system
    case portuguese = "pt-BR"
    case english = "en"
    case spanish = "es"
}

public struct ProfileChanges: Encodable, Equatable, Sendable {
    public enum Media: Equatable, Sendable {
        case replace(GifChoice)
        case remove
    }

    public var name: String?
    public var pronouns: String?
    public var bio: String?
    public var banner: String?
    public var avatarGif: Media?
    public var bannerGif: Media?
    public var language: InterfaceLanguage?
    public var showProBadge: Bool?
    public var tableTipHidden: Bool?
    /// Enviado sem repetir e na ordem fixa da API.
    public var proBadgeIn: [ProBadgePlace]?

    public init() {}

    public var isEmpty: Bool { self == Self() }

    private enum CodingKeys: String, CodingKey {
        case name, pronouns, bio, banner, avatarGif, bannerGif, language, showProBadge, proBadgeIn, tableTipHidden
    }

    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encodeIfPresent(name, forKey: .name)
        try fields.encodeIfPresent(pronouns, forKey: .pronouns)
        try fields.encodeIfPresent(bio, forKey: .bio)
        try fields.encodeIfPresent(banner, forKey: .banner)
        for (change, key) in [(avatarGif, CodingKeys.avatarGif), (bannerGif, .bannerGif)] {
            switch change {
            case .replace(let gif): try fields.encode(gif, forKey: key)
            case .remove: try fields.encodeNil(forKey: key)
            case nil: break
            }
        }
        try fields.encodeIfPresent(showProBadge, forKey: .showProBadge)
        try fields.encodeIfPresent(tableTipHidden, forKey: .tableTipHidden)
        if let proBadgeIn {
            try fields.encode(ProBadgePlace.normalized(proBadgeIn), forKey: .proBadgeIn)
        }
        if let language {
            if language == .system {
                try fields.encodeNil(forKey: .language)
            } else {
                try fields.encode(language.rawValue, forKey: .language)
            }
        }
    }
}
