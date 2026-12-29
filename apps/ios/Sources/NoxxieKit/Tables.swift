import Foundation

/// Uma cadeira numa sala em modo mesa: mesa de 1 a 6, cadeira de 0 a 5.
public struct TableSeat: Codable, Hashable, Sendable {
    public var table: Int
    public var chair: Int

    public init(table: Int, chair: Int) {
        self.table = table
        self.chair = chair
    }
}

/// Uma sala em modo mesa. `by`: quem ligou, ou `nil` se a conta não existe mais.
public struct TableRoom: Codable, Hashable, Sendable {
    public var by: User?

    public init(by: User? = nil) { self.by = by }
}

/// O modo mesa: quem ouve quem, e a que volume. As regras e os números dos
/// testes são os de `apps/desktop/src/lib/tables.ts`, para duas pessoas sempre
/// concordarem na distância entre elas.
public enum TableMode {
    public static let maxTables = 6
    public static let chairs = 6
    /// As outras mesas nunca ficam mais baixas que isto.
    public static let minVolume = 0.15

    /// Onde cada mesa fica no salão do desktop (0 a 1), pela quantidade.
    private static let halls: [[(x: Double, y: Double)]] = [
        [(0.5, 0.45)],
        [(0.27, 0.45), (0.73, 0.45)],
        [(0.25, 0.3), (0.72, 0.3), (0.5, 0.74)],
        [(0.27, 0.28), (0.73, 0.28), (0.27, 0.74), (0.73, 0.74)],
        [(0.18, 0.28), (0.5, 0.28), (0.82, 0.28), (0.18, 0.74), (0.5, 0.74), (0.82, 0.74)],
    ]

    /// As mesas da sala, por número: a primeira e as que têm alguém.
    public static func tables(_ seats: [TableSeat?]) -> [Int] {
        Set([1] + seats.compactMap { $0?.table }).sorted()
    }

    /// O número de uma mesa nova (o servidor decide igual), ou `nil` no limite.
    public static func newTable(others: [TableSeat?]) -> Int? {
        let used = tables(others)
        return (1...maxTables).first { !used.contains($0) }
    }

    /// A que volume uma mesa chega na outra.
    public static func volume(tables: [Int], from: Int, to: Int) -> Double {
        guard from != to, let a = tables.firstIndex(of: from), let b = tables.firstIndex(of: to) else { return 1 }
        let places = halls[min(max(tables.count, 1), halls.count) - 1]
        guard places.indices.contains(a), places.indices.contains(b) else { return 1 }
        let dx = places[b].x - places[a].x
        let dy = (places[b].y - places[a].y) * 0.6
        let t = min(1, max(0, ((dx * dx + dy * dy).squareRoot() - 0.2) / 0.6))
        return max(minVolume, 0.45 - 0.3 * t * t * (3 - 2 * t))
    }

    /// A que volume cada pessoa chega em `me`, com `seat` no lugar da cadeira
    /// atual, se vier. Um app antigo não conhece o modo: é ouvido normalmente.
    public static func volumes(_ people: [VoiceParticipant], me: String, seat: TableSeat? = nil) -> [String: Double] {
        let mine = seat ?? people.first { $0.peerId == me }?.seat
        let tables = tables([mine] + people.filter { $0.peerId != me }.map(\.seat))
        return Dictionary(people.map { person in
            guard person.peerId != me, let mine, let theirs = person.seat, person.tables != false else { return (person.peerId, 1) }
            return (person.peerId, volume(tables: tables, from: mine.table, to: theirs.table))
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Mesas uma embaixo da outra, em pontos.
    public struct Layout: Equatable, Sendable {
        public struct Table: Equatable, Sendable {
            public var number: Int
            public var x: Double, y: Double, width: Double, height: Double
        }
        public struct Chair: Equatable, Sendable {
            public var seat: TableSeat
            public var x: Double, y: Double
            /// Acima da mesa: o nome vai do lado de fora.
            public var above: Bool
        }

        public static let slot = 220.0
        public var tables: [Table]
        public var chairs: [Chair]
        public var height: Double { Double(tables.count) * Self.slot }

        public init(tables numbers: [Int], width: Double) {
            let w = width * 0.72, h = 58.0
            tables = numbers.enumerated().map { index, number in
                Table(number: number, x: width / 2, y: Self.slot * (Double(index) + 0.5), width: w, height: h)
            }
            chairs = tables.flatMap { table in
                (0..<TableMode.chairs).map { chair in
                    let above = chair < 3
                    let column = Double(above ? chair - 1 : 4 - chair)
                    return Chair(seat: TableSeat(table: table.number, chair: chair), x: table.x + column * w * 0.36,
                                 y: table.y + (above ? -1 : 1) * (h / 2 + 34), above: above)
                }
            }
        }

        public func chair(_ seat: TableSeat) -> Chair? { chairs.first { $0.seat == seat } }

        /// A cadeira livre mais perto de um ponto (`others`: as de todas as outras pessoas).
        public func nearest(x: Double, y: Double, others: [TableSeat?]) -> TableSeat? {
            chairs.filter { !others.contains($0.seat) }
                .min { hypot($0.x - x, $0.y - y) < hypot($1.x - x, $1.y - y) }?.seat
        }
    }
}

/// A cadeira que a pessoa escolheu, até o servidor responder. Escolhas em
/// seguida viram uma só, e a última sempre vai.
public struct SeatChoice: Equatable, Sendable {
    /// Intervalo entre envios: o servidor recusa mais de 10 em 5 s.
    public static let interval: TimeInterval = 0.5

    public private(set) var seat: TableSeat?
    private var fresh = false
    private var scheduled = false
    private var unanswered = 0

    public init() {}

    /// Escolhe. Devolve se falta agendar o envio (`take`).
    public mutating func choose(_ seat: TableSeat, newTable: Bool = false) -> Bool {
        self.seat = seat
        fresh = newTable
        defer { scheduled = true }
        return !scheduled
    }

    /// O comando da última escolha.
    public mutating func take() -> RealtimeCommand? {
        scheduled = false
        guard let seat else { return nil }
        unanswered += 1
        return fresh ? .voiceNewTable : .voiceSeat(seat)
    }

    /// O servidor respondeu uma escolha (aceitou ou recusou): vale a última.
    public mutating func answered() {
        unanswered = max(0, unanswered - 1)
        if unanswered == 0, !scheduled { seat = nil }
    }
}
