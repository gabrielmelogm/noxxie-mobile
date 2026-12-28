import Foundation

// O que o chat decide enquanto a pessoa rola: onde abre, quando guia até a
// primeira não lida e quando oferece a volta ao final. São as mesmas regras do
// desktop (`lib/chatScroll.ts`) e do Android (`ChatScroll.kt`).

/// As não lidas até onde o chat guia.
public struct UnreadBatch: Hashable, Sendable {
    /// A guia aparece a partir desta quantidade; menos que isso é fácil de achar.
    public static let guideFrom = 3
    /// Teto da API: a partir dele a conta vira "100+".
    public static let cap = 100

    /// Onde a primeira não lida está em relação à parte visível da lista.
    public enum Side: Sendable { case above, visible, below }
    public enum Guide: Sendable { case top, bottom }

    /// As não lidas vêm depois deste id.
    public var from: Int64
    public var count: Int
    /// A pessoa chegou ao final: a linha "Novas mensagens" fica, a guia sai.
    public var seen: Bool

    public init(from: Int64, count: Int, seen: Bool = false) {
        self.from = from
        self.count = count
        self.seen = seen
    }

    /// As não lidas de quando o chat abre. Sem elas (`nil`), ele abre no final.
    public init?(opening state: ReadState?) {
        guard let state, state.unread > 0 else { return nil }
        let marker = Int64(state.lastReadId) ?? 0
        if marker > 0 {
            self.init(from: marker, count: state.unread)
        } else if let first = state.firstUnreadId.flatMap({ Int64($0) }) {
            // Conversa nunca lida: o marcador fica logo antes da primeira.
            self.init(from: first - 1, count: state.unread)
        } else {
            return nil
        }
    }

    /// Depois que chegam mensagens de outras pessoas com o chat aberto. Quem está
    /// no final (`following`) as vê chegar; para quem lê mais acima, elas somam às
    /// não lidas, ou começam uma nova leva se tudo antes já tinha sido visto.
    public static func adding(_ ids: [Int64], to batch: UnreadBatch?, following: Bool) -> UnreadBatch? {
        guard !following, let first = ids.min() else { return batch }
        if var batch, !batch.seen {
            batch.count = min(cap, batch.count + ids.count)
            return batch
        }
        return UnreadBatch(from: first - 1, count: min(cap, ids.count))
    }

    /// As mensagens carregadas começam depois das não lidas: a primeira delas
    /// está numa página mais antiga e não há onde desenhar a linha.
    public func startsAbove(firstLoaded: Int64?, hasOlder: Bool) -> Bool {
        guard hasOlder, let firstLoaded else { return false }
        return firstLoaded > from
    }

    /// `firstUnread`: a primeira não lida carregada. `visible`: ids na tela.
    public func side(firstUnread: Int64?, startsAbove: Bool, visible: ClosedRange<Int64>?) -> Side {
        guard let visible else { return .visible }
        if startsAbove { return .above }
        guard let firstUnread else { return .below }
        if firstUnread < visible.lowerBound { return .above }
        return firstUnread > visible.upperBound ? .below : .visible
    }

    /// No topo para as não lidas que ficaram acima, embaixo para as que chegaram.
    public func guide(at side: Side) -> Guide? {
        guard !seen, count >= Self.guideFrom else { return nil }
        switch side {
        case .above: return .top
        case .below: return .bottom
        case .visible: return nil
        }
    }
}

public enum ChatScroll {
    /// Folga para contar como "no final".
    public static let endSlack = 24.0

    /// "Ir para o final" aparece a mais de uma tela da mensagem mais recente.
    public static func awayFromEnd(distance: Double, screen: Double, hasNewer: Bool) -> Bool {
        hasNewer || distance > screen
    }
}

extension ReadState {
    private var marker: Int64 { Int64(lastReadId) ?? 0 }

    /// A pessoa viu até `id`. `others`: as mensagens carregadas de outras pessoas,
    /// em ordem. `complete`: elas vão até a mais recente. Devolve se mudou algo.
    public mutating func read(upTo id: Int64, others: [Int64], complete: Bool) -> Bool {
        let left = others.filter { $0 > id }
        guard id > marker || (id == marker && complete && left.isEmpty && unread > 0) else { return false }
        if complete {
            unread = min(UnreadBatch.cap, left.count)
        } else {
            // Falta carregar mais abaixo: desconta o que foi visto. A resposta da API acerta a conta.
            let seen = others.filter { $0 > marker && $0 <= id }.count
            unread = max(left.count, unread - seen, 0)
        }
        lastReadId = String(max(id, marker))
        firstUnreadId = left.first.map(String.init)
        return true
    }

    /// Chegou uma mensagem que a pessoa não está vendo.
    public mutating func received(_ messageId: String) {
        if unread == 0 { firstUnreadId = messageId }
        unread = min(UnreadBatch.cap, unread + 1)
    }

    /// `read.updated`: este ou outro aparelho leu até `id`. `left` não vem de
    /// servidores antigos, onde ler sempre lia tudo.
    public mutating func synced(upTo id: String, left: Int?) {
        let id = Int64(id) ?? 0
        guard id >= marker else { return }
        if let left { unread = left } else if id > marker { unread = 0 }
        if id > marker { firstUnreadId = nil }
        lastReadId = String(id)
    }

    /// O estado vindo da API não volta atrás no que já foi lido aqui e ainda não
    /// chegou lá.
    public func merged(over local: ReadState?) -> ReadState {
        guard let local, local.marker > marker else { return self }
        return local
    }
}
