import Foundation
import Testing
@testable import NoxxieKit

@Suite struct ChatScrollTests {
    private func state(_ last: String, _ unread: Int, _ first: String? = nil) -> ReadState {
        ReadState(channelId: "c", serverId: nil, lastReadId: last, unread: unread, firstUnreadId: first)
    }

    private func advance(_ state: inout ReadState, upTo id: Int64, others: [Int64], complete: Bool) -> Bool {
        state.read(upTo: id, others: others, complete: complete)
    }

    @Test func opensAtTheFirstUnreadOrAtTheEnd() {
        #expect(UnreadBatch(opening: nil) == nil)
        #expect(UnreadBatch(opening: state("5", 0)) == nil)
        #expect(UnreadBatch(opening: state("5", 2, "8")) == UnreadBatch(from: 5, count: 2))
        // Nunca lida: só dá para saber onde começa se o servidor disser.
        #expect(UnreadBatch(opening: state("0", 4, "12")) == UnreadBatch(from: 11, count: 4))
        #expect(UnreadBatch(opening: state("0", 4)) == nil)
    }

    @Test func countsArrivalsOnlyWhileReadingFurtherUp() {
        let waiting = UnreadBatch(from: 5, count: 2)
        #expect(UnreadBatch.adding([9], to: nil, following: true) == nil)
        #expect(UnreadBatch.adding([9], to: waiting, following: true) == waiting)
        #expect(UnreadBatch.adding([], to: waiting, following: false) == waiting)
        #expect(UnreadBatch.adding([9, 10], to: waiting, following: false) == UnreadBatch(from: 5, count: 4))
        #expect(UnreadBatch.adding([9, 10], to: UnreadBatch(from: 5, count: 99), following: false)?.count == 100)
        #expect(UnreadBatch.adding([10, 9], to: UnreadBatch(from: 5, count: 2, seen: true), following: false) == UnreadBatch(from: 8, count: 2))
        #expect(UnreadBatch.adding([9], to: nil, following: false) == UnreadBatch(from: 8, count: 1))
    }

    @Test func guidesFromThreeUnreadOnTheirSide() {
        let batch = UnreadBatch(from: 5, count: 3)
        #expect(batch.guide(at: .above) == .top)
        #expect(batch.guide(at: .below) == .bottom)
        #expect(batch.guide(at: .visible) == nil)
        #expect(UnreadBatch(from: 5, count: 2).guide(at: .above) == nil)
        #expect(UnreadBatch(from: 5, count: 9, seen: true).guide(at: .below) == nil)
    }

    @Test func findsWhereTheFirstUnreadIs() {
        let batch = UnreadBatch(from: 5, count: 3)
        #expect(batch.side(firstUnread: 6, startsAbove: false, visible: 8...20) == .above)
        #expect(batch.side(firstUnread: 6, startsAbove: false, visible: 4...6) == .visible)
        #expect(batch.side(firstUnread: 30, startsAbove: false, visible: 8...20) == .below)
        #expect(batch.side(firstUnread: 8, startsAbove: true, visible: 8...20) == .above)
        // Ainda não carregada: está no histórico que falta, abaixo.
        #expect(batch.side(firstUnread: nil, startsAbove: false, visible: 1...4) == .below)
        #expect(batch.side(firstUnread: 6, startsAbove: false, visible: nil) == .visible)
        #expect(batch.startsAbove(firstLoaded: 9, hasOlder: true))
        #expect(!batch.startsAbove(firstLoaded: 5, hasOlder: true))
        #expect(!batch.startsAbove(firstLoaded: 9, hasOlder: false))
        #expect(!batch.startsAbove(firstLoaded: nil, hasOlder: true))
    }

    @Test func offersTheEndMoreThanAScreenAway() {
        #expect(!ChatScroll.awayFromEnd(distance: 600, screen: 600, hasNewer: false))
        #expect(ChatScroll.awayFromEnd(distance: 601, screen: 600, hasNewer: false))
        #expect(ChatScroll.awayFromEnd(distance: 0, screen: 600, hasNewer: true))
    }

    @Test func readingAdvancesWithWhatWasSeen() {
        var read = state("5", 4, "6")
        var changed: Bool
        changed = advance(&read, upTo: 7, others: [4, 6, 7, 8, 9], complete: true)
        #expect(changed)
        #expect(read == state("7", 2, "8"))
        // Rolar de volta não desfaz a leitura.
        changed = advance(&read, upTo: 6, others: [6, 7, 8, 9], complete: true)
        #expect(!changed)
        changed = advance(&read, upTo: 7, others: [6, 7, 8, 9], complete: true)
        #expect(!changed)
        changed = advance(&read, upTo: 9, others: [6, 7, 8, 9], complete: true)
        #expect(changed)
        #expect(read == state("9", 0))
    }

    @Test func readingWithHistoryStillToLoadKeepsTheRest() {
        var read = state("5", 80, "6")
        var changed: Bool
        changed = advance(&read, upTo: 7, others: [6, 7, 8], complete: false)
        #expect(changed)
        #expect(read.unread == 78)
        var few = state("5", 1, "6")
        changed = advance(&few, upTo: 6, others: [6, 7, 8], complete: false)
        #expect(changed)
        #expect(few.unread == 2)
    }

    @Test func followsTheOtherDevices() {
        var read = state("5", 4, "6")
        read.synced(upTo: "7", left: 2)
        #expect(read == state("7", 2))
        // Um aviso atrasado não volta a leitura.
        read.synced(upTo: "6", left: 3)
        #expect(read == state("7", 2))
        // O próprio eco de um servidor antigo não zera o que falta.
        read.synced(upTo: "7", left: nil)
        #expect(read.unread == 2)
        read.synced(upTo: "9", left: nil)
        #expect(read == state("9", 0))
    }

    @Test func countsMessagesNotSeen() {
        var read = state("0", 0)
        read.received("12")
        read.received("13")
        #expect(read == state("0", 2, "12"))
        read.unread = 100
        read.received("14")
        #expect(read.unread == 100)
        #expect(state("5", 3).merged(over: state("8", 0)) == state("8", 0))
        #expect(state("9", 1).merged(over: state("8", 0)) == state("9", 1))
        #expect(state("9", 1).merged(over: nil) == state("9", 1))
    }

    @Test func decodesTheReadEvent() throws {
        guard case let .readUpdated(_, last, unread) = try RealtimeEvent.decode(Data(#"{"type":"read.updated","channelId":"c","lastReadId":"7","unread":2}"#.utf8)) else {
            Issue.record("esperava read.updated"); return
        }
        #expect(last == "7" && unread == 2)
        guard case let .readUpdated(_, _, old) = try RealtimeEvent.decode(Data(#"{"type":"read.updated","channelId":"c","lastReadId":"7"}"#.utf8)) else {
            Issue.record("esperava read.updated"); return
        }
        #expect(old == nil)
    }
}

@Suite struct SearchTests {
    private typealias Piece = SearchExcerpt.Piece

    @Test func decodesBothGroups() throws {
        let person = #"{"id":"u2","name":"Bia"}"#
        let json = #"""
        {"channels":[],"people":[],"nextCursor":null,"nextDirectCursor":"40",
         "messages":[{"id":"9","channelId":"c1","channelName":"geral","serverId":"s1","serverName":"Clube","author":\#(person),"content":"oi","createdAt":"2026-12-15T13:17:00Z"}],
         "directMessages":[{"id":"41","channelId":"d1","user":\#(person),"author":{"id":"u1","name":"Ana"},"content":"café","createdAt":"2026-12-15T13:17:00Z"}]}
        """#
        let results = try NoxxieJSON.decoder().decode(SearchResults.self, from: Data(json.utf8))
        #expect(results.messages.first?.serverName == "Clube")
        #expect(results.directMessages.first?.user.name == "Bia")
        #expect(results.directMessages.first?.author.name == "Ana")
        #expect(results.nextDirectCursor == "40" && results.nextCursor == nil)
    }

    @Test func oldServersHaveNoDirectMessages() throws {
        let results = try NoxxieJSON.decoder().decode(SearchResults.self, from: Data(#"{"channels":[],"people":[],"messages":[],"nextCursor":null}"#.utf8))
        #expect(results.directMessages.isEmpty && results.nextDirectCursor == nil)
    }

    @Test func marksTheTermsInTheExcerpt() {
        #expect(SearchExcerpt.pieces("Um Café\nquente", query: "cafe") == [Piece(text: "Um ", match: false), Piece(text: "Café", match: true), Piece(text: " quente", match: false)])
        #expect(SearchExcerpt.pieces("nada aqui", query: "x") == [Piece(text: "nada aqui", match: false)])
        #expect(SearchExcerpt.pieces("oi", query: "!!") == [Piece(text: "oi", match: false)])
        #expect(SearchExcerpt.pieces("", query: "oi").isEmpty)
    }

    @Test func cutsLongTextsBeforeTheFirstTerm() {
        let pieces = SearchExcerpt.pieces(String(repeating: "palavra ", count: 30) + "ponte final", query: "ponte")
        #expect(pieces.first?.text.hasPrefix("…") == true)
        #expect((pieces.first?.text.count ?? 99) <= 25)
        #expect(pieces[1] == Piece(text: "ponte", match: true))
    }
}
