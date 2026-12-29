import Foundation
import Testing
@testable import NoxxieKit

@Suite struct TableTests {
    private func person(_ id: String, _ table: Int, _ chair: Int, tables: Bool? = true) -> VoiceParticipant {
        VoiceParticipant(peerId: id, user: User(id: id, name: id), tables: tables, seat: TableSeat(table: table, chair: chair))
    }

    // Os mesmos números de `apps/desktop/src/lib/tables.test.ts`: mude juntos.
    @Test(arguments: [
        (2, 1, 2, 0.33), (3, 1, 2, 0.319), (3, 1, 3, 0.392), (3, 2, 3, 0.405),
        (4, 1, 2, 0.33), (4, 1, 3, 0.437), (4, 1, 4, 0.273),
        (6, 1, 2, 0.419), (6, 1, 3, 0.203), (6, 1, 4, 0.437), (6, 1, 5, 0.357), (6, 1, 6, 0.174),
    ])
    func volumeBetweenTables(count: Int, from: Int, to: Int, volume: Double) {
        let tables = Array(1...count)
        #expect(abs(TableMode.volume(tables: tables, from: from, to: to) - volume) < 0.005)
        #expect(TableMode.volume(tables: tables, from: to, to: from) == TableMode.volume(tables: tables, from: from, to: to))
    }

    @Test func ownTableIsLouderAndOldAppsStayNormal() {
        let people = [person("a", 1, 0), person("b", 1, 1), person("c", 2, 0), person("old", 2, 1, tables: false)]
        let volumes = TableMode.volumes(people, me: "a")
        #expect(volumes["b"] == 1)
        #expect(volumes["old"] == 1)
        #expect(abs((volumes["c"] ?? 0) - 0.33) < 0.005)
        #expect(TableMode.volumes(people, me: "a", seat: TableSeat(table: 2, chair: 2))["c"] == 1)
        #expect(TableMode.volumes([VoiceParticipant(peerId: "x", user: User(id: "x", name: "x"))], me: "a") == ["x": 1])
    }

    @Test func tablesAreDerivedFromWhoSits() {
        #expect(TableMode.tables([]) == [1])
        #expect(TableMode.tables([TableSeat(table: 4, chair: 0), nil, TableSeat(table: 2, chair: 1)]) == [1, 2, 4])
        #expect(TableMode.newTable(others: [TableSeat(table: 1, chair: 0), TableSeat(table: 3, chair: 0)]) == 2)
        #expect(TableMode.newTable(others: (2...6).map { TableSeat(table: $0, chair: 0) }) == nil)
    }

    @Test func dropGoesToTheNearestFreeChair() throws {
        let layout = TableMode.Layout(tables: [1, 2], width: 360)
        let chair = try #require(layout.chair(TableSeat(table: 2, chair: 1)))
        #expect(layout.nearest(x: chair.x, y: chair.y, others: []) == chair.seat)
        #expect(layout.nearest(x: chair.x + 5, y: chair.y, others: [chair.seat])?.table == 2)
        #expect(layout.nearest(x: chair.x, y: chair.y, others: [chair.seat]) != chair.seat)
    }

    @Test func quickChoicesGoAsOneAndTheLastWins() {
        var choice = SeatChoice()
        let seat = { TableSeat(table: 1, chair: $0) }
        let first = choice.choose(seat(1))
        let sentFirst = choice.take()
        let second = choice.choose(seat(2))
        let third = choice.choose(seat(3))
        #expect([first, second, third] == [true, true, false])
        #expect(sentFirst == .voiceSeat(seat(1)))
        // A resposta da primeira não desfaz a última.
        choice.answered()
        #expect(choice.seat == seat(3))
        let sentLast = choice.take()
        #expect(sentLast == .voiceSeat(seat(3)))
        choice.answered()
        #expect(choice.seat == nil)
        _ = choice.choose(TableSeat(table: 2, chair: 0), newTable: true)
        let created = choice.take()
        #expect(created == .voiceNewTable)
    }

    @Test func protocolCarriesSeats() throws {
        let user = #"{"id":"u","name":"Ana"}"#
        let joined = try RealtimeEvent.decode(Data(#"{"type":"voice.joined","channelId":"c","peerId":"p","table":{"by":\#(user)},"participants":[{"peerId":"p","user":\#(user),"muted":false,"deafened":false,"screen":false,"tables":true,"seat":{"table":2,"chair":4}}]}"#.utf8))
        guard case let .voiceJoined(_, _, people, table) = joined else { Issue.record("\(joined)"); return }
        #expect(table?.by?.name == "Ana")
        #expect(people.first?.seat == TableSeat(table: 2, chair: 4))
        let moved = try RealtimeEvent.decode(Data(#"{"type":"voice.seat","channelId":"c","peerId":"p","seat":{"table":1,"chair":0}}"#.utf8))
        guard case let .voiceSeat(_, peer, seat) = moved else { Issue.record("\(moved)"); return }
        #expect(peer == "p")
        #expect(seat == TableSeat(table: 1, chair: 0))

        func object(_ command: RealtimeCommand) throws -> [String: Any] {
            try #require(try JSONSerialization.jsonObject(with: Data(try command.encoded().utf8)) as? [String: Any])
        }
        let join = try object(.voiceJoin(channelId: "c", muted: false, deafened: false, resume: true, seat: seat))
        #expect(join["tables"] as? Bool == true)
        #expect((join["seat"] as? [String: Int]) == ["table": 1, "chair": 0])
        #expect(try object(.voiceJoin(channelId: "c", muted: false, deafened: false, resume: false))["seat"] == nil)
        #expect(try object(.voiceSeat(seat))["chair"] as? Int == 0)
        #expect(try object(.voiceNewTable)["type"] as? String == "voice.table.new")
        var changes = ProfileChanges()
        changes.tableTipHidden = true
        #expect(String(decoding: try JSONEncoder().encode(changes), as: UTF8.self) == #"{"tableTipHidden":true}"#)
    }
}
