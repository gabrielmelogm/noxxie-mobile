import Foundation
import Testing
@testable import NoxxieKit

@Suite struct ReportTests {
    @Test func encodesTheReasonAndOmitsEmptyDetails() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        func json(_ body: ReportBody) throws -> String { String(decoding: try encoder.encode(body), as: UTF8.self) }
        #expect(try json(ReportBody(reason: .hate, details: "")) == #"{"reason":"hate"}"#)
        #expect(try json(ReportBody(reason: .other, details: "golpe")) == #"{"details":"golpe","reason":"other"}"#)
    }

    /// Os mesmos ids do `ReportReason` da API.
    @Test func reasonsMatchTheAPI() {
        #expect(ReportReason.allCases.map(\.rawValue) == ["spam", "harassment", "hate", "sexual", "minors", "violence", "impersonation", "other"])
    }
}
