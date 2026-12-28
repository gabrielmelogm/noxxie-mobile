import Foundation

/// Uma categoria do servidor. A API manda as categorias, e os canais, na ordem
/// de mostrar, a mesma do computador e do Android.
public struct ChannelCategory: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var serverId: String
    public var name: String
    public var isPrivate: Bool
    /// Quantas pessoas veem; só nas privadas.
    public var people: Int?
    /// A pessoa deixou fechada, em todos os aparelhos dela.
    public var collapsed: Bool

    enum CodingKeys: String, CodingKey {
        case id, serverId, name, people, collapsed
        case isPrivate = "private"
    }

    public init(id: String, serverId: String, name: String, isPrivate: Bool = false, people: Int? = nil, collapsed: Bool = false) {
        self.id = id
        self.serverId = serverId
        self.name = name
        self.isPrivate = isPrivate
        self.people = people
        self.collapsed = collapsed
    }

    public static let nameLimit = 40
}

/// Quem vê uma categoria (e os canais dela).
public struct CategoryAccess: Codable, Hashable, Sendable {
    public var isPrivate: Bool
    public var roles: [String]
    public var members: [String]

    enum CodingKeys: String, CodingKey {
        case roles, members
        case isPrivate = "private"
    }

    public init(isPrivate: Bool = false, roles: [String] = [], members: [String] = []) {
        self.isPrivate = isPrivate
        self.roles = roles
        self.members = members
    }

    /// O mesmo acesso, sem olhar a ordem.
    public func matches(_ other: CategoryAccess) -> Bool {
        isPrivate == other.isPrivate
            && (!isPrivate || (Set(roles) == Set(other.roles) && Set(members) == Set(other.members)))
    }

    /// Quem veria: dono, pessoas escolhidas, quem tem um dos cargos e quem está criando.
    public func audience(_ people: [ServerMember], creator: String? = nil) -> Int {
        guard isPrivate else { return people.count }
        return people.filter { person in
            person.owner || person.id == creator || members.contains(person.id) || !Set(person.roles ?? []).isDisjoint(with: roles)
        }.count
    }
}

/// O que o app usa de um cargo do servidor.
public struct RoleSummary: Decodable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// `0xRRGGBB`; `nil` para a cor padrão.
    public var color: UInt32?
    public var permissions: Int
    /// O @everyone, que todo mundo tem.
    public var everyone: Bool

    static let manageChannels = 2

    /// Se a pessoa pode criar, mover e excluir canais e categorias. A API confere de novo.
    public static func managesChannels(_ member: ServerMember, roles: [RoleSummary]) -> Bool {
        member.owner || roles.contains {
            $0.permissions & manageChannels != 0 && ($0.everyone || member.roles?.contains($0.id) == true)
        }
    }
}

/// Uma mudança de lugar: `beforeId` é o que fica logo depois, `nil` para o fim.
/// Num canal, `categoryId` nulo tira das categorias.
public enum ChannelMove: Encodable, Equatable, Sendable {
    case channel(id: String, categoryId: String?, beforeId: String?)
    case category(id: String, beforeId: String?)

    private enum CodingKeys: String, CodingKey { case type, id, categoryId, beforeId }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        // Os nulos vão escritos: a API espera os campos.
        switch self {
        case let .channel(id, categoryId, beforeId):
            try c.encode("channel", forKey: .type)
            try c.encode(id, forKey: .id)
            try c.encode(categoryId, forKey: .categoryId)
            try c.encode(beforeId, forKey: .beforeId)
        case let .category(id, beforeId):
            try c.encode("category", forKey: .type)
            try c.encode(id, forKey: .id)
            try c.encode(beforeId, forKey: .beforeId)
        }
    }
}

/// Os canais de um servidor nos seus grupos, e a conta de para onde algo vai
/// ao ser arrastado. Segue `lib/channelOrder.ts` do computador.
public struct ChannelLayout: Equatable, Sendable {
    public struct Group: Equatable, Identifiable, Sendable {
        /// `nil` nos canais sem categoria, que vêm primeiro.
        public var category: ChannelCategory?
        public var channels: [Channel]
        public var id: String { category?.id ?? "" }
    }

    /// Uma linha da tela de ordenar.
    public enum Row: Equatable, Identifiable, Sendable {
        case category(ChannelCategory, count: Int)
        case channel(Channel)

        public var id: String {
            switch self {
            case .category(let category, _): category.id
            case .channel(let channel): channel.id
            }
        }
    }

    public var channels: [Channel]
    public var categories: [ChannelCategory]

    public init(channels: [Channel], categories: [ChannelCategory]) {
        self.channels = channels
        self.categories = categories
    }

    public var groups: [Group] {
        let known = Set(categories.map(\.id))
        let loose = channels.filter { channel in channel.categoryId.map { !known.contains($0) } ?? true }
        return [Group(category: nil, channels: loose)]
            + categories.map { category in Group(category: category, channels: channels.filter { $0.categoryId == category.id }) }
    }

    /// Tudo aberto, para ordenar. Sem categorias, as conversas vêm antes das
    /// salas de voz, como na lista de canais.
    public var rows: [Row] {
        if categories.isEmpty {
            return (channels.filter { $0.type != .voice } + channels.filter { $0.type == .voice }).map(Row.channel)
        }
        return groups.flatMap { group in
            (group.category.map { [Row.category($0, count: group.channels.count)] } ?? []) + group.channels.map(Row.channel)
        }
    }

    /// A mudança de soltar a linha `source` na posição `destination` de `rows`
    /// (as do `onMove` do SwiftUI); `nil` quando nada muda.
    public func move(from source: Int, to destination: Int) -> ChannelMove? {
        let rows = rows
        guard rows.indices.contains(source), (0...rows.count).contains(destination) else { return nil }
        let above = rows[..<destination].filter { $0.id != rows[source].id }
        let below = rows[destination...].filter { $0.id != rows[source].id }
        let move: ChannelMove
        switch rows[source] {
        case .category(let category, _):
            // No meio dos canais de outra categoria, vai para depois dela.
            let next = below.lazy.compactMap { row -> String? in
                if case .category(let other, _) = row { other.id } else { nil }
            }.first
            move = .category(id: category.id, beforeId: next)
        case .channel(let channel):
            let into = above.reversed().lazy.compactMap { row -> String? in
                if case .category(let category, _) = row { category.id } else { nil }
            }.first
            var next: String?
            for row in below {
                guard case .channel(let other) = row else { break }
                // Sem categorias, conversas e salas de voz têm uma lista cada.
                if categories.isEmpty, (other.type == .voice) != (channel.type == .voice) { continue }
                next = other.id
                break
            }
            move = .channel(id: channel.id, categoryId: into, beforeId: next)
        }
        return applying(move).rows.map(\.id) == rows.map(\.id) && applying(move).channel(move) == channel(move) ? nil : move
    }

    /// A categoria do canal de uma mudança: trocar de grupo sem mudar de linha também conta.
    private func channel(_ move: ChannelMove) -> String? {
        guard case .channel(let id, _, _) = move else { return nil }
        return channels.first { $0.id == id }?.categoryId
    }

    /// As listas depois da mudança.
    public func applying(_ move: ChannelMove) -> ChannelLayout {
        func place<T: Identifiable>(_ item: T, in list: [T], before: String?) -> [T] where T.ID == String {
            var rest = list.filter { $0.id != item.id }
            rest.insert(item, at: before.flatMap { id in rest.firstIndex { $0.id == id } } ?? rest.endIndex)
            return rest
        }
        var next = self
        switch move {
        case let .category(id, beforeId):
            guard let category = categories.first(where: { $0.id == id }) else { return self }
            next.categories = place(category, in: categories, before: beforeId)
        case let .channel(id, categoryId, beforeId):
            guard var channel = channels.first(where: { $0.id == id }) else { return self }
            // Entrando numa privada, segue o acesso dela; saindo, mantém o que tinha.
            if categoryId != channel.categoryId, categories.first(where: { $0.id == categoryId })?.isPrivate == true { channel.isPrivate = true }
            channel.categoryId = categoryId
            next.channels = place(channel, in: channels, before: beforeId)
        }
        return next
    }
}
