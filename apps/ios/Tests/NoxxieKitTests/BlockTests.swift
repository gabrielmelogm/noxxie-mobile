import Foundation
import Testing
@testable import NoxxieKit

@Suite struct BlockTests {
    @Test func decodesTheListAndTheEvent() throws {
        let json = #"[{"user":{"id":"b2","name":"Bia"},"createdAt":"2026-12-22T10:00:00.123456Z"}]"#
        let list = try NoxxieJSON.decoder().decode([BlockedPerson].self, from: Data(json.utf8))
        #expect(list.map(\.id) == ["b2"])
        guard case .blocksChanged = try RealtimeEvent.decode(Data(#"{"type":"blocks.changed"}"#.utf8)) else {
            Issue.record("blocks.changed não foi reconhecido")
            return
        }
    }
}
