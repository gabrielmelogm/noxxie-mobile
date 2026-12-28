import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import NoxxieKit

@Suite struct ForwardTests {
    private func message(_ forwarded: String) throws -> Message {
        try NoxxieJSON.decoder().decode(Message.self, from: Data("""
        {"id":"9","channelId":"c","clientId":"k","author":{"id":"u","name":"Ana"},"content":"vejam\\n\\n↪ Mensagem encaminhada:\\nOlá",
         "createdAt":"2026-12-28T12:00:00Z","forwarded":\(forwarded)}
        """.utf8))
    }

    private func body(_ origin: String, extra: String = "") -> String {
        #"{"comment":"vejam","content":"Olá","author":null,"sentAt":"2026-12-28T11:00:00Z","origin":\#(origin)\#(extra)}"#
    }

    @Test func readsTheOrigin() throws {
        let channel = try #require(try message(body(#"{"type":"channel","channelId":"c1","channelName":"geral","channelType":"text","serverId":"s","serverName":"Clube","messageId":"1"}"#)).forwarded)
        #expect(channel.origin.label() == "Encaminhada de #geral · Clube")
        #expect(channel.origin.channel == Channel(id: "c1", serverId: "s", name: "geral", type: .text))
        // Sem a original não há para onde ir.
        let gone = try #require(try message(body(#"{"type":"channel","channelId":"c1","channelName":"geral","channelType":"text","serverId":"s","serverName":"Clube"}"#)).forwarded)
        #expect(gone.origin.channel == nil)
        for (type, label) in [("private", "Encaminhada de um canal privado"), ("server", "Encaminhada de outro servidor"),
                              ("direct", "Encaminhada de uma conversa direta"), ("unknown", "Mensagem encaminhada"), ("novidade", "Mensagem encaminhada")] {
            let origin = try #require(try message(body(#"{"type":"\#(type)"}"#)).forwarded).origin
            #expect(origin.label() == label && origin.channel == nil)
        }
    }

    @Test func separatesTheCommentFromTheCopy() throws {
        let copy = try message(body(#"{"type":"private"}"#, extra: #","attachments":[{"id":"f","filename":"a.png","url":"","size":1,"contentType":null,"width":null,"height":null,"deleted":true}]"#))
        #expect(copy.ownContent == "vejam" && copy.copyableText == "vejam\n\nOlá")
        #expect(copy.forwarded?.attachments?.first?.deleted == true)
        let plain = try message("null")
        #expect(plain.forwarded == nil && plain.ownContent == plain.content)
    }

    @Test func choosesUpToFiveAndRepeatsTheIdOnRetry() throws {
        var selection = ForwardSelection()
        for id in ["a", "b", "c", "d", "e", "f"] { selection.toggle(id) }
        #expect(selection.ids == ["a", "b", "c", "d", "e"] && selection.isFull)
        for id in ["c", "d", "e"] { selection.toggle(id) }
        let first = selection.targets(comment: "oi")
        let results = try NoxxieJSON.decoder().decode([ForwardResult].self, from: Data(#"[{"channelId":"a","error":"Não","status":403},{"channelId":"b"}]"#.utf8))
        #expect(selection.settle(results) == 1)
        #expect(selection.ids == ["a"])
        #expect(selection.targets(comment: "oi") == [first[0]])
        // Outro comentário é outra mensagem.
        #expect(selection.targets(comment: "outro")[0].clientId != first[0].clientId)
        #expect(ForwardSelection.comment("  oi \n") == "oi")
        #expect(ForwardSelection.comment(String(repeating: "é", count: 600)).unicodeScalars.count == 500)
    }
}

// Na suíte em série, que divide o `StubURLProtocol`.
extension PlanTests {
    @Test func forwardsAMessage() async throws {
        let api = APIClient(baseURL: URL(string: "https://stub.test/api")!, token: "t0k", configuration: StubURLProtocol.configuration())
        StubURLProtocol.respond(status: 200, body: #"{"results":[{"channelId":"c2","error":"Sem acesso.","status":403}]}"#)
        let results = try await api.forwardMessage(channelId: "c1", messageId: "7", to: [ForwardTarget(channelId: "c2", clientId: "k")], comment: "oi")
        #expect(results.first?.error == "Sem acesso." && results.first?.status == 403 && results.first?.message == nil)
        let request = try #require(StubURLProtocol.lastRequest)
        #expect(request.httpMethod == "POST" && request.url?.path == "/api/channels/c1/messages/7/forward")
        StubURLProtocol.respond(status: 404, body: #"{"error":"Mensagem não encontrada."}"#)
        let error = await #expect(throws: APIError.self) { try await api.forwardMessage(channelId: "c1", messageId: "7", to: [], comment: "") }
        #expect(error == .server(status: 404, message: "Mensagem não encontrada."))
    }
}
