import Foundation
import Testing
@testable import NoxxieKit

@Suite struct VoiceTests {
    private let user = #"{"id":"6f1c2c1e-0000-4000-8000-000000000001","name":"Ana"}"#

    private func decode(_ json: String) throws -> RealtimeEvent {
        try RealtimeEvent.decode(Data(json.utf8))
    }

    private func object(_ command: RealtimeCommand) throws -> [String: Any] {
        let data = Data(try command.encoded().utf8)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func decodesJoinedWithParticipants() throws {
        let event = try decode(#"{"type":"voice.joined","channelId":"c","peerId":"p1","participants":[{"peerId":"p1","user":\#(user),"muted":false,"deafened":false,"screen":true,"camera":false}]}"#)
        guard case let .voiceJoined(channelId, peerId, participants, table) = event else { Issue.record("\(event)"); return }
        #expect(channelId == "c")
        #expect(peerId == "p1")
        #expect(participants.first?.user.name == "Ana")
        #expect(participants.first?.screen == true)
        #expect(participants.first?.serverMuted == nil)
        #expect(table == nil)
    }

    @Test func decodesSnapshotAndLeft() throws {
        let snapshot = try decode(#"{"type":"server.snapshot","serverId":"s","channels":{"c":[{"peerId":"p","user":\#(user),"muted":true,"deafened":false,"screen":false}]}}"#)
        guard case let .serverSnapshot(serverId, channels) = snapshot else { Issue.record("\(snapshot)"); return }
        #expect(serverId == "s")
        #expect(channels["c"]?.first?.muted == true)

        let moved = try decode(#"{"type":"voice.left","channelId":"c","reason":"moved","by":\#(user),"to":{"id":"d","serverId":"s","name":"Outra","type":"voice"}}"#)
        guard case let .voiceLeft(_, reason, by, to) = moved else { Issue.record("\(moved)"); return }
        #expect(reason == "moved")
        #expect(by?.name == "Ana")
        #expect(to?.name == "Outra")

        let left = try decode(#"{"type":"voice.left","channelId":"c","reason":"left"}"#)
        guard case let .voiceLeft(_, reason2, by2, _) = left else { Issue.record("\(left)"); return }
        #expect(reason2 == "left")
        #expect(by2 == nil)
    }

    @Test func decodesSignalFromTheDesktop() throws {
        let event = try decode(#"{"type":"voice.signal","channelId":"c","peerId":"p","data":{"description":{"type":"offer","sdp":"v=0\r\n"},"streams":{"abc":"screen","def":"camera"}}}"#)
        guard case let .voiceSignal(_, peerId, data) = event else { Issue.record("\(event)"); return }
        #expect(peerId == "p")
        #expect(data.description?.type == "offer")
        #expect(data.streams?["abc"] == .screen)
        #expect(data.streams?["def"] == .camera)

        let candidate = try decode(#"{"type":"voice.signal","channelId":"c","peerId":"p","data":{"candidate":{"candidate":"candidate:1 1 udp 1 1.2.3.4 5 typ host","sdpMid":"0","sdpMLineIndex":0,"usernameFragment":"ab"}}}"#)
        guard case let .voiceSignal(_, _, data2) = candidate else { Issue.record("\(candidate)"); return }
        #expect(data2.candidate?.sdpMLineIndex == 0)
        #expect(data2.candidate?.usernameFragment == "ab")
    }

    @Test func decodesRing() throws {
        let event = try decode(#"{"type":"voice.ring","caller":\#(user),"serverId":"s","serverName":"Srv","channelId":"c","channelName":"Geral","expiresInMs":30000}"#)
        guard case let .voiceRing(ring) = event else { Issue.record("\(event)"); return }
        #expect(ring.caller.name == "Ana")
        #expect(ring.channelName == "Geral")
    }

    @Test func encodesVoiceCommands() throws {
        let join = try object(.voiceJoin(channelId: "c", muted: true, deafened: false, resume: false))
        #expect(join["type"] as? String == "voice.join")
        #expect(join["channelId"] as? String == "c")
        #expect(join["muted"] as? Bool == true)
        #expect(join["resume"] as? Bool == false)

        let state = try object(.voiceState(muted: false, deafened: true))
        #expect(state["type"] as? String == "voice.state")
        #expect(state["deafened"] as? Bool == true)
        #expect(state["screen"] as? Bool == false)
        #expect(state["camera"] as? Bool == false)

        let cameraState = try object(.voiceState(muted: true, deafened: false, camera: true))
        #expect(cameraState["camera"] as? Bool == true)
        #expect(cameraState["screen"] as? Bool == false)

        let signal = try object(.voiceSignal(peerId: "p", data: SignalPayload(description: .init(type: "answer", sdp: "x"))))
        #expect(signal["type"] as? String == "voice.signal")
        let data = try #require(signal["data"] as? [String: Any])
        // Campos ausentes não vão como null.
        #expect(data.keys.sorted() == ["description"])

        #expect(try object(.voiceLeave)["type"] as? String == "voice.leave")
        #expect(try object(.voiceRingDecline(callerId: "u"))["callerId"] as? String == "u")
    }

    @Test func iceServersAcceptTextOrList() throws {
        let json = #"{"iceServers":[{"urls":"stun:a"},{"urls":["turn:b","turns:c"],"username":"u","credential":"p"}]}"#
        let config = try JSONDecoder().decode(IceConfig.self, from: Data(json.utf8))
        #expect(config.iceServers[0].urls == ["stun:a"])
        #expect(config.iceServers[1].urls == ["turn:b", "turns:c"])
        #expect(config.iceServers[1].credential == "p")
    }

    @Test func negotiationRolesMatchTheDesktop() {
        let small = "1b1c0000-0000-4000-8000-000000000000"
        let large = "a0000000-0000-4000-8000-000000000000"
        #expect(VoiceProtocol.makesInitialOffer(me: small, peer: large))
        #expect(!VoiceProtocol.makesInitialOffer(me: large, peer: small))
        #expect(VoiceProtocol.isPolite(me: large, peer: small))
        #expect(!VoiceProtocol.isPolite(me: small, peer: large))
    }

    @Test func namesVideoStreams() {
        let named: [String: VideoSource] = ["s1": .screen, "c1": .camera]
        #expect(VoiceProtocol.videoSource(streamId: "c1", named: named) == .camera)
        #expect(VoiceProtocol.videoSource(streamId: "disc-call-camera", named: [:]) == .camera)
        #expect(VoiceProtocol.videoSource(streamId: "disc-call-screen", named: [:]) == .screen)
        #expect(VoiceProtocol.videoSource(streamId: "unknown", named: [:]) == .screen)
        #expect(VoiceProtocol.isScreenAudio(streamId: "s1", named: named))
        #expect(VoiceProtocol.isScreenAudio(streamId: "disc-call-screen", named: [:]))
        #expect(!VoiceProtocol.isScreenAudio(streamId: "disc-call-audio", named: [:]))
    }

    @Test func opusStereoAddsTheParameters() {
        let sdp = "v=0\r\na=rtpmap:111 opus/48000/2\r\na=fmtp:111 minptime=10;useinbandfec=1\r\na=rtpmap:96 VP8/90000\r\na=fmtp:96 x=1\r\n"
        let out = VoiceProtocol.opusStereo(sdp)
        #expect(out.contains("a=fmtp:111 minptime=10;useinbandfec=1;stereo=1;sprop-stereo=1\r\n"))
        #expect(out.contains("a=fmtp:96 x=1\r\n"))
        // Idempotente.
        #expect(VoiceProtocol.opusStereo(out) == out)
        #expect(VoiceProtocol.opusStereo("v=0\r\n") == "v=0\r\n")
    }

    @Test func dropsCandidatesOfAnotherIceGeneration() {
        let sdp = "v=0\r\na=ice-ufrag:abcd\r\n"
        #expect(VoiceProtocol.candidate(.init(candidate: "c", sdpMid: "0", sdpMLineIndex: 0, usernameFragment: "abcd"), matches: sdp))
        #expect(!VoiceProtocol.candidate(.init(candidate: "c", sdpMid: "0", sdpMLineIndex: 0, usernameFragment: "zzzz"), matches: sdp))
        #expect(VoiceProtocol.candidate(.init(candidate: "c", sdpMid: "0", sdpMLineIndex: 0), matches: sdp))
    }
}
