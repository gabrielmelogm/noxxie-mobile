import Foundation
import Testing
@testable import NoxxieKit

@Suite struct PKCETests {
    private func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }

    @Test func sha256MatchesKnownVectors() {
        #expect(hex(SHA256.hash(Array("abc".utf8))) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        // Mais de um bloco de 64 bytes.
        #expect(hex(SHA256.hash(Array(repeating: UInt8(ascii: "a"), count: 1000))) == "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
    }

    @Test func challengeIsBase64URLOfSHA256() {
        #expect(PKCE.challenge("dBjftJeZ4CVP-mB0unHl4eDEJl8M9q5TLoUZzLwYE3gK") == "NFk5QOUi_JdMx_-j7B5ZDlzLdmqOQH0t2dlADrwhdvc")
    }

    @Test func verifierHasTheLengthGoogleAccepts() {
        // 48 bytes, como o desktop: 64 caracteres (a API aceita de 43 a 128).
        let verifier = PKCE.random(48)
        #expect(verifier.count == 64)
        #expect(verifier.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
    }

    @Test func googleURLCarriesTheLoopbackRedirect() throws {
        let url = PKCE.googleAuthorizationURL(clientId: "id", redirectURI: "http://127.0.0.1:5123", state: "s", verifier: "v")
        let query = LoopbackRequest.query(url)
        #expect(query["redirect_uri"] == "http://127.0.0.1:5123")
        #expect(query["code_challenge_method"] == "S256")
        #expect(query["response_type"] == "code")
    }

    @Test func parsesTheLoopbackRequest() throws {
        let url = try #require(LoopbackRequest.callbackURL(fromRequest: "GET /?code=abc&state=xyz HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n", port: 5123))
        #expect(url.absoluteString == "http://127.0.0.1:5123/?code=abc&state=xyz")
        #expect(LoopbackRequest.query(url) == ["code": "abc", "state": "xyz"])
        #expect(LoopbackRequest.callbackURL(fromRequest: "POST / HTTP/1.1", port: 1) == nil)
    }
}

@Suite struct DecodingTests {
    let decoder = NoxxieJSON.decoder()

    @Test func parsesChronoDates() throws {
        #expect(NoxxieJSON.parseDate("2026-12-15T13:17:00Z") != nil)
        #expect(NoxxieJSON.parseDate("2026-12-15T13:17:00.123Z") != nil)
        let micro = try #require(NoxxieJSON.parseDate("2026-12-15T13:17:00.123456Z"))
        let plain = try #require(NoxxieJSON.parseDate("2026-12-15T13:17:00Z"))
        #expect(abs(micro.timeIntervalSince(plain) - 0.123) < 0.001)
        #expect(NoxxieJSON.parseDate("ontem") == nil)
    }

    @Test func decodesAMessageWithOmittedFields() throws {
        let json = """
        {"id":"7301","channelId":"0b8e6a1c-6f8f-4b55-9a41-4b7d3f0f1a10","clientId":"5c2a7a6e-0000-4000-8000-000000000001",
         "author":{"id":"a1","name":"Ana Lima","pronouns":"","bio":"","banner":"brand","avatar":null,"avatarSource":null},
         "content":"oi <@b2>, tudo bem? <@everyone>","createdAt":"2026-12-15T13:17:00.123456Z",
         "mentions":[{"id":"B2","name":"Bia","pronouns":"","bio":"","banner":"green","avatar":null,"avatarSource":null}],
         "attachments":[{"id":"f1","filename":"foto.png","url":"/api/files/f1/foto.png","size":10,"contentType":"image/png","width":1,"height":1}]}
        """
        let message = try decoder.decode(Message.self, from: Data(json.utf8))
        #expect(message.sequence == 7301)
        #expect(message.author.initials == "AL")
        #expect(message.reactions == nil)
        #expect(message.attachments?.first?.isImage == true)
        #expect(message.displayContent == "oi @Bia, tudo bem? @everyone")
    }

    @Test func decodesChannelsWithTheReservedPrivateKey() throws {
        let json = #"[{"id":"c1","serverId":"s1","name":"geral","type":"text","source":"local","readOnly":false,"private":true},{"id":"c2","serverId":null,"name":"","type":"stage","source":"local","readOnly":false,"private":false,"mute":{"until":null}}]"#
        let channels = try decoder.decode([Channel].self, from: Data(json.utf8))
        #expect(channels[0].isPrivate == true)
        #expect(channels[1].type == .unknown)
        #expect(channels[1].mute != nil)
    }

    @Test func encodesTheSelectedGifAsAnAttachment() throws {
        let json = """
        {"page":2,"hasNext":true,"results":[{"id":"7","slug":"gato","title":"Gato",
         "url":"https://static.klipy.com/gato.webp","thumbnail":"https://static.klipy.com/gato-sm.webp",
         "still":"https://static.klipy.com/gato.jpg","width":320,"height":240}]}
        """
        let page = try decoder.decode(GifPage.self, from: Data(json.utf8))
        let gif = try #require(page.results.first)
        #expect(page.page == 2)
        #expect(page.hasNext)
        #expect(gif.id == "7")

        let body = SendMessageBody(clientId: "client-id", content: "", replyTo: "42", gif: gif.choice)
        let encoder = NoxxieJSON.encoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let encoded = String(decoding: try encoder.encode(body), as: UTF8.self)
        #expect(encoded == #"{"clientId":"client-id","content":"","gif":{"height":240,"slug":"gato","still":"https://static.klipy.com/gato.jpg","title":"Gato","url":"https://static.klipy.com/gato.webp","width":320},"replyTo":"42"}"#)

        let text = SendMessageBody(clientId: "client-id", content: "Oi")
        #expect(String(decoding: try encoder.encode(text), as: UTF8.self) == #"{"clientId":"client-id","content":"Oi"}"#)
    }

    @Test func decodesFriends() throws {
        let json = #"{"friends":[{"user":{"id":"u1","name":"Caio"},"status":"dnd","since":"2026-01-01T00:00:00Z"}],"incoming":[{"user":{"id":"u2","name":"Duda"},"createdAt":"2026-01-02T00:00:00Z"}],"outgoing":[]}"#
        let list = try decoder.decode(FriendList.self, from: Data(json.utf8))
        #expect(list.friends.first?.status == .dnd)
        #expect(list.incoming.count == 1)
    }

    @Test func profilePatchLeavesUnchangedFieldsOutAndSendsExplicitRemovals() throws {
        var changes = ProfileChanges()
        #expect(changes.isEmpty)
        changes.pronouns = ""
        changes.avatarGif = .remove
        changes.language = .system
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(String(decoding: try encoder.encode(changes), as: UTF8.self) ==
                #"{"avatarGif":null,"language":null,"pronouns":""}"#)

        changes = ProfileChanges()
        changes.language = .spanish
        #expect(String(decoding: try encoder.encode(changes), as: UTF8.self) == #"{"language":"es"}"#)
        #expect(!changes.isEmpty)
    }

    @Test func mediaURLsResolveAgainstTheAPI() {
        let api = APIClient()
        #expect(api.mediaURL("/api/files/f1/foto.png")?.absoluteString == "https://api.noxxie.io/api/files/f1/foto.png")
        #expect(api.mediaURL("https://lh3.googleusercontent.com/a")?.host == "lh3.googleusercontent.com")
        #expect(api.mediaURL(nil) == nil)
        #expect(api.realtimeURL.absoluteString == "wss://api.noxxie.io/api/realtime")
    }
}

@Suite struct RealtimeTests {
    @Test func decodesEvents() throws {
        func event(_ json: String) throws -> RealtimeEvent { try RealtimeEvent.decode(Data(json.utf8)) }

        guard case let .ready(peer, resume) = try event(#"{"type":"ready","peerId":"p","resume":"r"}"#) else { Issue.record("ready"); return }
        #expect(peer == "p" && resume == "r")

        guard case let .messageDeleted(channel, message) = try event(#"{"type":"message.deleted","channelId":"c","messageId":"9"}"#) else { Issue.record("deleted"); return }
        #expect(channel == "c" && message == "9")

        guard case let .typing(_, user) = try event(#"{"type":"typing","channelId":"c","user":{"id":"u","name":"Eva"}}"#) else { Issue.record("typing"); return }
        #expect(user.name == "Eva")

        let created = #"{"type":"message.created","message":{"id":"1","channelId":"c","clientId":"k","author":{"id":"u","name":"Eva"},"content":"oi","createdAt":"2026-12-15T13:17:00Z"},"serverId":"s","serverName":"S","channelName":"geral","channelType":"text"}"#
        guard case let .messageCreated(m, server) = try event(created) else { Issue.record("created"); return }
        #expect(m.content == "oi" && server == "s")
        guard case .messageCreated(_, nil) = try event(#"{"type":"message.created","message":{"id":"2","channelId":"d","clientId":"k","author":{"id":"u","name":"Eva"},"content":"dm","createdAt":"2026-12-15T13:17:00Z"}}"#) else { Issue.record("dm"); return }

        guard case .serverGone("s") = try event(#"{"type":"server.banned","serverId":"s","serverName":"x"}"#) else { Issue.record("banned"); return }
        guard case .sessionExpired = try event(#"{"type":"session.expired"}"#) else { Issue.record("expired"); return }
        guard case .other("voice.state") = try event(#"{"type":"voice.state","x":1}"#) else { Issue.record("other"); return }
    }

    @Test func encodesCommands() throws {
        #expect(try RealtimeCommand.authenticate(token: "t", resume: nil).encoded() == #"{"token":"t","type":"authenticate"}"#)
        #expect(try RealtimeCommand.authenticate(token: "t", resume: .init(peerId: "p", proof: "r")).encoded()
            == #"{"resume":{"peerId":"p","proof":"r"},"token":"t","type":"authenticate"}"#)
        #expect(try RealtimeCommand.watchServer(nil).encoded() == #"{"serverId":null,"type":"server.watch"}"#)
        #expect(try RealtimeCommand.typingStart(channelId: "c").encoded() == #"{"channelId":"c","type":"typing.start"}"#)
        #expect(try RealtimeCommand.setPresence(.idle).encoded() == #"{"status":"idle","type":"presence.set"}"#)
    }
}

@Suite struct PushTests {
    /// Trecho de um `embedded.mobileprovision`: o plist fica entre bytes do CMS.
    private func profile(_ environment: String?) -> Data {
        var plist = "<?xml version=\"1.0\"?><plist><dict><key>Entitlements</key><dict>"
        if let environment {
            plist += "<key>aps-environment</key>\n\t\t<string>\(environment)</string>"
        }
        plist += "<key>application-identifier</key><string>T.dev.noxxie.ios</string></dict></dict></plist>"
        return Data([0x30, 0x82, 0xff, 0x00]) + Data(plist.utf8) + Data([0xa0, 0x00])
    }

    @Test func readsTheAPNsEnvironmentFromTheProfile() {
        #expect(PushEnvironment.from(provisioningProfile: profile("development")) == .sandbox)
        #expect(PushEnvironment.from(provisioningProfile: profile("production")) == .production)
        // Sem a chave, ou sem perfil (App Store): produção.
        #expect(PushEnvironment.from(provisioningProfile: profile(nil)) == .production)
        #expect(PushEnvironment.from(provisioningProfile: nil) == .production)
    }

    @Test func encodesTheDeviceTokenInHex() {
        #expect(PushToken.hex(Data([0x00, 0x0f, 0xab, 0xff])) == "000fabff")
        #expect(PushToken.hex(Data(repeating: 1, count: 32)).count == 64)
    }

    @Test func readsTheVoiceArrivalFromThePush() {
        let push = VoiceArrivalPush(userInfo: [
            "aps": ["alert": ["title": "Ana entrou em #sala"]],
            "type": "voice.member.joined", "serverId": "s1", "channelId": "c1",
        ])
        #expect(push?.serverId == "s1")
        #expect(push?.channelId == "c1")
        #expect(VoiceArrivalPush(userInfo: ["type": "message.created", "serverId": "s1", "channelId": "c1"]) == nil)
        #expect(VoiceArrivalPush(userInfo: ["type": "voice.member.joined"]) == nil)
    }

    @Test func environmentEncodesAsTheAPIExpects() throws {
        let data = try NoxxieJSON.encoder().encode(["environment": PushEnvironment.sandbox])
        #expect(String(decoding: data, as: UTF8.self) == #"{"environment":"sandbox"}"#)
    }
}

@Suite struct InviteTests {
    let code = "3f2a9c1e-7b4d-4e8a-9c2f-1a2b3c4d5e6f"

    @Test func readsTheCodeFromTheLinkOrAlone() {
        #expect(InviteCode.parse("https://app.noxxie.io/?invite=\(code)") == code)
        #expect(InviteCode.parse("app.noxxie.io/?invite=\(code)") == code)
        #expect(InviteCode.parse("  \(code.uppercased())\n") == code)
        #expect(InviteCode.parse("https://app.noxxie.io/?ref=x&invite=\(code)") == code)
    }

    @Test func rejectsWhatIsNotAnInvite() {
        #expect(InviteCode.parse("") == nil)
        #expect(InviteCode.parse("k7Q2mX9") == nil)
        #expect(InviteCode.parse("https://app.noxxie.io/") == nil)
        #expect(InviteCode.parse("https://app.noxxie.io/?invite=nope") == nil)
    }

    @Test func decodesAPreviewAndCountsTheUsesLeft() throws {
        let json = #"""
        {"code":"\#(code)","url":"https://app.noxxie.io/?invite=\#(code)","expiresAt":null,"maxUses":10,"uses":3,
         "server":{"id":"s1","name":"Clube de Corrida","ownerId":"u1","icon":null,"description":""}}
        """#
        let invite = try NoxxieJSON.decoder().decode(Invite.self, from: Data(json.utf8))
        #expect(invite.server?.name == "Clube de Corrida")
        #expect(invite.expiresAt == nil)
        #expect(invite.usesLeft == 7)
    }

    @Test func encodesTheRingCommand() throws {
        #expect(try RealtimeCommand.voiceRing(userId: "u2").encoded() == #"{"type":"voice.ring","userId":"u2"}"#)
    }

    @Test func encodesAndDecodesCallReactions() throws {
        #expect(try RealtimeCommand.voiceReact(reaction: "heart").encoded() == #"{"reaction":"heart","type":"voice.react"}"#)
        let json = #"{"type":"voice.reaction","channelId":"c1","peerId":"p2","userId":"u2","reaction":"party"}"#
        guard case let .voiceReaction(channelId, peerId, reaction) = try RealtimeEvent.decode(Data(json.utf8)) else {
            Issue.record("esperava voice.reaction"); return
        }
        #expect(channelId == "c1" && peerId == "p2" && reaction == "party")
        #expect(VoiceReactions.emoji("party") == "🎉")
    }
}
