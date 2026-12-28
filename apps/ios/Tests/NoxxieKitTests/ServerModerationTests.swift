import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import NoxxieKit

@Suite struct ServerAccessTests {
    private let everyone = Role(id: "e", name: "@everyone", position: 0, permissions: .createInvite, everyone: true)
    private let mod = Role(id: "m", name: "Moderação", position: 2, permissions: [.timeoutMembers, .manageMessages])
    private let helper = Role(id: "h", name: "Ajuda", position: 1)

    @Test func mirrorsTheAPIBits() {
        #expect(ServerPermissions.timeoutMembers.rawValue == 2048)
        #expect(ServerPermissions.manageFilter.rawValue == 4096)
        #expect(!ServerPermissions.manageServer.contains(.manageFilter))
        let known: ServerPermissions = [.manageServer, .manageChannels, .manageRoles, .createInvite, .manageMessages, .mentionEveryone,
                                        .banMembers, .pinMessages, .callMembers, .muteMembers, .moveMembers, .timeoutMembers, .manageFilter]
        #expect(known == .all)
    }

    @Test func onlyOutranksWhoIsBelow() {
        let owner = ServerAccess(owner: true, held: [])
        let moderator = ServerAccess(owner: false, held: [everyone, mod])
        let peer = ServerAccess(owner: false, held: [everyone, mod, helper])
        let member = ServerAccess(owner: false, held: [everyone])
        #expect(moderator.can(.timeoutMembers) && !member.can(.timeoutMembers) && owner.can(.timeoutMembers))
        #expect(moderator.outranks(member) && !moderator.outranks(peer) && !moderator.outranks(owner) && owner.outranks(moderator))
        #expect(!moderator.canToggleTimeouts(of: helper))
        #expect(owner.canToggleTimeouts(of: helper) && !owner.canToggleTimeouts(of: everyone))
        #expect(peer.topRole == "Moderação")
    }

    @Test func readsMembersAndRoles() throws {
        let decoder = NoxxieJSON.decoder()
        let roles = try decoder.decode([Role].self, from: Data(#"[{"id":"m","name":"Mod","color":3447003,"position":2,"permissions":2064,"everyone":false}]"#.utf8))
        let member = try decoder.decode(ServerMember.self, from: Data(#"{"user":{"id":"b","name":"Bia"},"owner":false,"roles":["m"],"status":"online"}"#.utf8))
        let access = ServerAccess(member: member, roles: roles)
        #expect(access.can(.timeoutMembers) && access.can(.manageMessages) && !access.can(.manageServer) && access.top == 2)
    }
}

@Suite struct FilterInputTests {
    @Test func wordsAreFoldedToCompare() {
        #expect(FilterInput.word("  OTÁRIO ") == "otário")
        #expect(FilterInput.word("a!") == nil)
        #expect(FilterInput.word(String(repeating: "a", count: 51)) == nil)
        #expect(FilterInput.same("otário", "OTARIO"))
        #expect(!FilterInput.same("otário", "otários"))
    }

    @Test func sitesLoseSchemeWwwAndPath() {
        #expect(FilterInput.site("https://www.Exemplo.com/a?b=1") == "exemplo.com")
        #expect(FilterInput.site("exemplo.com") == "exemplo.com")
        for invalid in ["exemplo", "ftp://exemplo.com", "a b.com", "", "1.2.3.4"] { #expect(FilterInput.site(invalid) == nil) }
    }

    @Test func orderDoesNotCountAsAChange() {
        #expect(ServerFilter(words: ["a", "b"]).matches(ServerFilter(words: ["b", "a"])))
        #expect(!ServerFilter(words: ["a"]).matches(ServerFilter(enabled: false, words: ["a"])))
    }
}

@Suite struct TimeoutTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func saysHowLongIsLeft() {
        func left(_ seconds: Double) -> TimeLeft { TimeLeft(until: now.addingTimeInterval(seconds), now: now) }
        #expect(left(20) == .minutes(1))
        #expect(left(59 * 60 + 1) == .hours(1, minutes: 0))
        #expect(left(125 * 60) == .hours(2, minutes: 5))
        #expect(left(86_400) == .days(1, hours: 0))
        #expect(left(604_800 - 90) == .days(7, hours: 0))
    }

    @Test func wakesUpWhenTheTextChanges() {
        #expect(TimeLeft.nextChange(of: [], now: now) == nil)
        #expect(TimeLeft.nextChange(of: [now.addingTimeInterval(-1)], now: now) == nil)
        #expect(TimeLeft.nextChange(of: [now.addingTimeInterval(130), now.addingTimeInterval(65)], now: now) == now.addingTimeInterval(5))
        #expect(TimeLeft.nextChange(of: [now.addingTimeInterval(120)], now: now) == now.addingTimeInterval(60))
    }

    @Test func reasonsAreTrimmedAndLimited() {
        #expect(TimeoutReason.parse("  spam ") == "spam")
        #expect(TimeoutReason.parse(" a ") == nil)
        #expect(TimeoutReason.parse(String(repeating: "a", count: 301)) == nil)
    }

    @Test func decodesTheEvents() throws {
        let given = #"{"type":"timeout.updated","serverId":"s","serverName":"Estúdio","timeout":{"serverId":"s","serverName":"Estúdio","reason":"ofensas","createdAt":"2026-12-28T10:00:00Z","expiresAt":"2026-12-28T11:00:00.123456Z"}}"#
        guard case let .timeoutUpdated(serverId, name, timeout) = try RealtimeEvent.decode(Data(given.utf8)) else {
            Issue.record("timeout.updated não foi reconhecido"); return
        }
        #expect(serverId == "s" && name == "Estúdio" && timeout?.reason == "ofensas")
        guard case .timeoutUpdated(_, _, nil) = try RealtimeEvent.decode(Data(#"{"type":"timeout.updated","serverId":"s","serverName":"E","timeout":null}"#.utf8)) else {
            Issue.record("o fim do castigo não foi reconhecido"); return
        }
        guard case .timeoutsChanged("s") = try RealtimeEvent.decode(Data(#"{"type":"timeouts.changed","serverId":"s"}"#.utf8)) else {
            Issue.record("timeouts.changed não foi reconhecido"); return
        }
        guard case .membershipChanged("s") = try RealtimeEvent.decode(Data(#"{"type":"roles.updated","serverId":"s","roles":[]}"#.utf8)) else {
            Issue.record("roles.updated não foi reconhecido"); return
        }
    }

    @Test func tellsTheRefusalsApart() {
        let filter = ModerationRefusal(Data(#"{"error":"Recusada.","code":"server_filter","kind":"word","term":"otário"}"#.utf8))
        #expect(filter?.cause == .filter(FilterMatch(kind: .word, term: "otário")))
        let timedOut = ModerationRefusal(Data(#"{"error":"Castigo.","code":"timed_out","serverId":"s","reason":"x","expiresAt":"2026-12-28T11:00:00Z"}"#.utf8))
        #expect(timedOut?.message == "Castigo.")
        #expect(timedOut?.cause == .timedOut(expiresAt: NoxxieJSON.parseDate("2026-12-28T11:00:00Z")))
        #expect(ModerationRefusal(Data(#"{"error":"Outro."}"#.utf8)) == nil)
        #expect(ModerationRefusal(Data(#"{"error":"Termos.","code":"terms_required"}"#.utf8)) == nil)
    }
}
