import Foundation

// Plano Pro e configuração remota (`GET /config`, tabela `app_config` da API).
// Os números aqui são só os padrões da API, usados quando o servidor ainda não
// manda a configuração (servidor antigo ou falha ao carregar).

public enum PlanName: String, Codable, Hashable, Sendable {
    case free, pro

    /// Nome desconhecido conta como grátis.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PlanName(rawValue: raw) ?? .free
    }
}

/// O que um plano permite.
public struct PlanLimits: Codable, Hashable, Sendable {
    /// Altura máxima da tela compartilhada: 360, 720 ou 1080.
    public var screenMaxHeight: Int
    /// 30 ou 60.
    public var screenMaxFps: Int
    public var storageBytes: Int64
    /// Pessoas por sala nos servidores de quem tem o plano.
    public var roomCapacity: Int
    /// Telas compartilhadas ao mesmo tempo por sala.
    public var roomScreens: Int

    public init(screenMaxHeight: Int, screenMaxFps: Int, storageBytes: Int64, roomCapacity: Int, roomScreens: Int) {
        self.screenMaxHeight = screenMaxHeight
        self.screenMaxFps = screenMaxFps
        self.storageBytes = storageBytes
        self.roomCapacity = roomCapacity
        self.roomScreens = roomScreens
    }

    enum CodingKeys: String, CodingKey { case screenMaxHeight, screenMaxFps, storageBytes, roomCapacity, roomScreens }

    /// Campo que falta fica com o padrão grátis: um limite malformado não pode
    /// impedir de decodificar a conta.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = PlanLimits.defaultFree
        screenMaxHeight = (try? c.decodeIfPresent(Int.self, forKey: .screenMaxHeight)) ?? fallback.screenMaxHeight
        screenMaxFps = (try? c.decodeIfPresent(Int.self, forKey: .screenMaxFps)) ?? fallback.screenMaxFps
        storageBytes = (try? c.decodeIfPresent(Int64.self, forKey: .storageBytes)) ?? fallback.storageBytes
        roomCapacity = (try? c.decodeIfPresent(Int.self, forKey: .roomCapacity)) ?? fallback.roomCapacity
        roomScreens = (try? c.decodeIfPresent(Int.self, forKey: .roomScreens)) ?? fallback.roomScreens
    }

    public static let defaultFree = PlanLimits(screenMaxHeight: 720, screenMaxFps: 30, storageBytes: 524_288_000,
                                               roomCapacity: 10, roomScreens: 2)
    public static let defaultPro = PlanLimits(screenMaxHeight: 1080, screenMaxFps: 60, storageBytes: 5_368_709_120,
                                              roomCapacity: 20, roomScreens: 5)
}

public struct Plans: Codable, Hashable, Sendable {
    public var free: PlanLimits
    public var pro: PlanLimits

    public init(free: PlanLimits, pro: PlanLimits) {
        self.free = free
        self.pro = pro
    }

    public static let defaults = Plans(free: .defaultFree, pro: .defaultPro)
}

/// Preço do Pro, editado pelo admin. Sem pagamento por ora (`checkoutAvailable`).
public struct Pricing: Codable, Hashable, Sendable {
    public var priceCents: Int
    public var currency: String
    public var periodDays: Int
    public var checkoutAvailable: Bool
    /// Pro grátis enquanto durar a versão beta (`POST /me/pro/trial`).
    public var betaFree: Bool

    public init(priceCents: Int, currency: String, periodDays: Int, checkoutAvailable: Bool, betaFree: Bool = true) {
        self.priceCents = priceCents
        self.currency = currency
        self.periodDays = periodDays
        self.checkoutAvailable = checkoutAvailable
        self.betaFree = betaFree
    }

    public static let defaults = Pricing(priceCents: 500, currency: "BRL", periodDays: 30, checkoutAvailable: false)

    enum CodingKeys: String, CodingKey { case priceCents, currency, periodDays, checkoutAvailable, betaFree }

    /// Campo que falta fica com o padrão.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = Pricing.defaults
        priceCents = try c.decodeIfPresent(Int.self, forKey: .priceCents) ?? fallback.priceCents
        currency = try c.decodeIfPresent(String.self, forKey: .currency) ?? fallback.currency
        periodDays = try c.decodeIfPresent(Int.self, forKey: .periodDays) ?? fallback.periodDays
        checkoutAvailable = try c.decodeIfPresent(Bool.self, forKey: .checkoutAvailable) ?? fallback.checkoutAvailable
        betaFree = try c.decodeIfPresent(Bool.self, forKey: .betaFree) ?? fallback.betaFree
    }

    /// "R$ 5,00" (com espaço comum, não o inseparável do formatador).
    public func formattedPrice(locale: Locale = Locale(identifier: "pt-BR")) -> String {
        let value = Decimal(priceCents) / 100
        return value.formatted(.currency(code: currency).locale(locale))
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{202F}", with: " ")
    }
}

/// `GET /config`. Servidores sem preço ainda mandam só `plans`.
public struct AppConfig: Codable, Hashable, Sendable {
    public var plans: Plans
    public var pricing: Pricing

    public init(plans: Plans = .defaults, pricing: Pricing = .defaults) {
        self.plans = plans
        self.pricing = pricing
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        plans = try c.decodeIfPresent(Plans.self, forKey: .plans) ?? .defaults
        pricing = try c.decodeIfPresent(Pricing.self, forKey: .pricing) ?? .defaults
    }

    enum CodingKeys: String, CodingKey { case plans, pricing }
}

/// Onde o selo Pro aparece para as outras pessoas.
public enum ProBadgePlace: String, Codable, CaseIterable, Hashable, Sendable {
    case profile, messages, members

    /// Só os lugares conhecidos, sem repetir, na ordem fixa da API.
    public static func normalized(_ places: some Sequence<ProBadgePlace>) -> [ProBadgePlace] {
        let set = Set(places)
        return allCases.filter(set.contains)
    }
}

extension User {
    /// Plano em vigor da própria conta (servidor antigo: grátis).
    public var isPro: Bool { plan == .pro }

    /// Pro ativado de graça durante a versão beta (`proSource == "beta"`).
    public var hasBetaPro: Bool { isPro && proSource == "beta" }

    /// Lugares escolhidos para o selo. Sem o campo (servidor antigo), só o perfil.
    public var badgePlaces: [ProBadgePlace] {
        guard let proBadgeIn else { return [.profile] }
        return ProBadgePlace.normalized(proBadgeIn.compactMap(ProBadgePlace.init(rawValue:)))
    }

    /// Se o selo aparece neste lugar. Na própria conta (com `plan`) usa o plano
    /// e a escolha da pessoa; nas outras, o `pro` que a API só manda quando o
    /// selo está visível.
    public func showsProBadge(in place: ProBadgePlace) -> Bool {
        let visible = plan != nil ? (plan == .pro && showProBadge != false) : pro == true
        return visible && badgePlaces.contains(place)
    }
}

/// Textos do plano gerados dos limites (pt-BR por padrão; o app passa o
/// formato traduzido).
public enum PlanText {
    public static let summaryFormat =
        "Compartilhe em %lldp a %lld fps, guarde até %@ na nuvem e receba até %lld pessoas por sala nos seus servidores."

    /// "Compartilhe em 1080p a 60 fps, guarde até 5 GB na nuvem e receba até 20 pessoas…"
    public static func summary(_ limits: PlanLimits, format: String = summaryFormat,
                               locale: Locale = Locale(identifier: "pt-BR")) -> String {
        // Sem `locale` no formato: 1080 não pode virar "1.080".
        String(format: format, Int64(limits.screenMaxHeight), Int64(limits.screenMaxFps),
               storage(limits.storageBytes, locale: locale), Int64(limits.roomCapacity))
    }

    /// Bytes em MB ou GB de 1024, como a API: 524288000 → "500 MB", 5368709120 → "5 GB".
    public static func storage(_ bytes: Int64, locale: Locale = Locale(identifier: "pt-BR")) -> String {
        let mib = Double(bytes) / 1_048_576
        let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1)).grouping(.never).locale(locale)
        if mib >= 1024 {
            return "\((mib / 1024).formatted(style)) GB"
        }
        return "\(mib.formatted(style)) MB"
    }

    /// Tamanho de um arquivo: abaixo de 1 MB, em KB inteiros (nunca "0 KB").
    public static func fileSize(_ bytes: Int64, locale: Locale = Locale(identifier: "pt-BR")) -> String {
        let kib = Int64((Double(bytes) / 1024).rounded())
        return kib < 1024 ? "\(max(kib, 1)) KB" : storage(bytes, locale: locale)
    }
}
