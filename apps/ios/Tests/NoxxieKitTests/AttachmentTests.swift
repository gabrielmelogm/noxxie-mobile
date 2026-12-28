import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import NoxxieKit

@Suite struct AttachmentTests {
    private let mb: Int64 = 1024 * 1024

    @Test func limits() {
        #expect(AttachmentRules.maxBytes == 15_728_640)
        #expect(AttachmentRules.room(after: 0) == 10)
        #expect(AttachmentRules.room(after: 10) == 0)
        #expect(AttachmentRules.room(after: 12) == 0)
        #expect(AttachmentRules.renamed("IMG_1.HEIC", to: "jpg") == "IMG_1.jpg")
        #expect(AttachmentRules.renamed("férias.2026.mov", to: "mp4") == "férias.2026.mp4")
        #expect(AttachmentRules.renamed("", to: "jpg") == "arquivo.jpg")
    }

    @Test func notices() {
        #expect(AttachmentNotice.tooLarge(name: "100%@.zip", bytes: 24 * mb).text() == "100%@.zip tem 24 MB. O limite é 15 MB por arquivo.")
        #expect(AttachmentNotice.videoTooLarge(bytes: 15 * mb + 1).text() == "Esse vídeo tem 15,1 MB. O limite é 15 MB por arquivo.")
        #expect(AttachmentNotice.severalTooLarge(3).text() == "3 arquivos passam de 15 MB e ficaram de fora.")
        #expect(AttachmentNotice.tooMany(dropped: 1).text() == "Dá para enviar até 10 arquivos de uma vez. 1 ficou de fora.")
        #expect(AttachmentNotice.tooMany(dropped: 4).text() == "Dá para enviar até 10 arquivos de uma vez. 4 ficaram de fora.")
        #expect(AttachmentNotice.tooLarge(name: "a.mov", bytes: 20 * mb + 1).text(locale: Locale(identifier: "en")) { _ in "%@ is %@." } == "a.mov is 20.1 MB.")
    }

    @Test func summary() {
        #expect(AttachmentNotice.summary(tooLarge: [], unreadable: false, dropped: 0).isEmpty)
        #expect(AttachmentNotice.summary(tooLarge: [("a", 1)], unreadable: true, dropped: 2)
            == [.tooLarge(name: "a", bytes: 1), .unreadable, .tooMany(dropped: 2)])
        #expect(AttachmentNotice.summary(tooLarge: [("a", 1), ("b", 2)], unreadable: false, dropped: 0) == [.severalTooLarge(2)])
    }

    @Test func retryDoesNotUploadAgain() {
        var queue = UploadQueue(sizes: [100, 300])
        #expect(queue.next == 0 && queue.fileIds == nil && queue.progress == 0)
        queue.advance(0, to: 0.5)
        #expect(queue.progress == 0.125)
        queue.advance(0, to: 0.2) // aviso atrasado
        queue.advance(1, to: 0.9) // ainda não é a vez dele
        #expect(queue.progress == 0.125)
        queue.finish(0, id: "f1")
        #expect(queue.next == 1 && queue.progress == 0.25)
        queue.advance(1, to: 0.5)
        queue.interrupt()
        #expect(queue.next == 1 && queue.progress == 0.25)
        queue.finish(1, id: "f2")
        queue.finish(0, id: "outro")
        #expect(queue.next == nil && queue.fileIds == ["f1", "f2"] && queue.progress == 1)
        #expect(UploadQueue(sizes: []).fileIds == nil && UploadQueue(sizes: []).next == nil)
    }

    @Test func badgesAndDurations() {
        #expect(FileBadge(filename: "Contrato.PDF") == FileBadge(filename: "x.pdf"))
        #expect(FileBadge(filename: "a.docx").label == "DOCX" && FileBadge(filename: "a.docx").color == 0x2F6FED)
        #expect(FileBadge(filename: "LEIAME").label == "ARQ")
        #expect(MediaTime.format(7.4) == "0:07")
        #expect(MediaTime.format(760) == "12:40")
        #expect(MediaTime.format(3723) == "1:02:03")
        #expect(MediaTime.format(.nan) == "0:00")
    }

    @Test func gridMedia() throws {
        func attachment(_ type: String, _ extra: String = "") throws -> NoxxieKit.Attachment {
            try NoxxieJSON.decoder().decode(NoxxieKit.Attachment.self, from: Data(#"{"id":"1","filename":"a","url":"/api/files/1/a","size":1,"contentType":"\#(type)"\#(extra)}"#.utf8))
        }
        #expect(try attachment("video/mp4").isVideo && attachment("video/mp4").isGridMedia)
        #expect(try attachment("image/png").isGridMedia)
        #expect(try !attachment("application/pdf").isGridMedia)
        #expect(try !attachment("image/gif", #","provider":"klipy""#).isGridMedia)
        #expect(try !attachment("image/png", #","deleted":true"#).isGridMedia)
    }
}

@Suite struct LinkPreviewTests {
    @Test func videoShowsItsAuthor() throws {
        func byline(_ kind: String, _ author: String) throws -> String? {
            let json = #"{"url":"https://a.com/","site":"a.com","kind":"\#(kind)","description":"D"\#(author)}"#
            return try NoxxieJSON.decoder().decode(LinkPreview.self, from: Data(json.utf8)).byline
        }
        let author = #","author":{"name":"Canal","handle":"canal"}"#
        #expect(try byline("video", author) == "Canal")
        #expect(try byline("video", "") == "D")
        #expect(try byline("article", author) == "D")
    }

    @Test func lateLoadingKeepsTheFinishedPreview() throws {
        func preview(_ json: String) throws -> LinkPreview { try NoxxieJSON.decoder().decode(LinkPreview.self, from: Data(json.utf8)) }
        let loading = try preview(#"{"url":"https://a.com/","site":"a.com","kind":"loading"}"#)
        let done = try preview(#"{"url":"https://a.com/","site":"a.com","kind":"article","title":"A"}"#)
        let other = try preview(#"{"url":"https://b.com/","site":"b.com","kind":"article","title":"B"}"#)
        #expect(loading.keepingFinished(done) == done)
        #expect(loading.keepingFinished(other) == loading)
        #expect(loading.keepingFinished(nil) == loading)
        #expect(done.keepingFinished(other) == done)
    }

    private func message(_ preview: String) throws -> Message {
        let json = """
        {"id":"7","channelId":"c","clientId":"k","author":{"id":"a","name":"Ana"},"content":"oi",
         "createdAt":"2026-12-28T12:00:00Z","linkPreview":\(preview)}
        """
        return try NoxxieJSON.decoder().decode(Message.self, from: Data(json.utf8))
    }

    @Test func decodesAVideo() throws {
        let preview = try #require(try message("""
        {"url":"https://youtu.be/abc","site":"youtube.com","kind":"video","title":"T","description":"D",
         "image":{"url":"/api/files/i/a.webp","width":480,"height":270},"icon":"/api/files/j/b.png",
         "author":{"name":"Canal","handle":"@canal"},"publishedAt":"2026-12-01T10:00:00.123456Z","duration":212,
         "player":"/api/embed/youtube/abc_-1"}
        """).linkPreview)
        #expect(preview.kind == .video && preview.playable && preview.duration == 212)
        #expect(preview.image?.width == 480 && preview.author?.handle == "@canal" && preview.publishedAt != nil)
        let api = APIClient(baseURL: URL(string: "https://stub.test/api")!)
        #expect(api.mediaURL(preview.playerPath)?.absoluteString == "https://stub.test/api/embed/youtube/abc_-1")
    }

    @Test func neverBreaksTheMessage() throws {
        let unknown = try #require(try message(#"{"url":"https://a.com","site":"a.com","kind":"podcast","duration":"x","image":{"url":1},"author":[]}"#).linkPreview)
        #expect(unknown.kind == .none && unknown.image == nil && unknown.duration == nil)
        for odd in ["{}", "[]", "\"x\"", "3"] {
            #expect(try message(odd).linkPreview?.kind == LinkPreview.Kind.none)
        }
        #expect(try message("null").linkPreview == nil)
        let reel = try #require(try message(#"{"url":"https://www.instagram.com/reel/x/","site":"instagram.com","kind":"reel","player":"/api/embed/instagram/x"}"#).linkPreview)
        #expect(reel.playable && reel.title == nil && reel.image == nil)
    }

    @Test func staleLoadingIsNone() throws {
        let item = try message(#"{"url":"https://a.com","site":"a.com","kind":"loading"}"#)
        let preview = try #require(item.linkPreview)
        #expect(preview.shownKind(createdAt: item.createdAt, now: item.createdAt.addingTimeInterval(15)) == .loading)
        #expect(preview.shownKind(createdAt: item.createdAt, now: item.createdAt.addingTimeInterval(15.1)) == .none)
    }

    @Test(arguments: ["https://evil.test/api/embed/x/y", "/api/files/1/a.html", "/api/embed/../files/1", "/api/embed/youtube/a?x=1", "//evil.test/api/embed/a/b"])
    func refusesOtherPlayers(path: String) throws {
        let preview = try #require(try message(#"{"url":"javascript:alert(1)","site":"a","kind":"video","player":"\#(path)"}"#).linkPreview)
        #expect(preview.playerPath == nil && !preview.playable && preview.link == nil)
    }

    @Test func findsTheFirstLink() {
        #expect(LinkDraft.firstLink(in: "veja https://a.com/x, e https://b.com") == "https://a.com/x")
        #expect(LinkDraft.firstLink(in: "(https://pt.wikipedia.org/wiki/Rust_(linguagem))") == "https://pt.wikipedia.org/wiki/Rust_(linguagem)")
        #expect(LinkDraft.firstLink(in: "`https://a.com` ```\nhttps://b.com\n``` https://c.com") == "https://c.com")
        #expect(LinkDraft.firstLink(in: "https://app.noxxie.io/?invite=6f9619ff-8b86-4011-b42d-00c04fc964ff https://c.com") == "https://c.com")
        #expect(LinkDraft.firstLink(in: "sem link, só a.com") == nil)
        #expect(LinkDraft.firstLink(in: "https://") == nil)
    }

    @Test func removalLastsUntilTheLinkChanges() {
        var draft = LinkDraft()
        draft.setRemoved(true)
        #expect(draft.sendFlag == nil)
        draft.update("oi https://a.com")
        #expect(draft.sendFlag == nil)
        draft.setRemoved(true)
        draft.update("oi https://a.com tudo bem")
        #expect(draft.sendFlag == false)
        draft.update("https://b.com")
        #expect(draft.url == "https://b.com" && draft.sendFlag == nil)
    }

    @Test func sendBody() throws {
        func json(_ body: SendMessageBody) throws -> String {
            let encoder = NoxxieJSON.encoder()
            encoder.outputFormatting = .sortedKeys
            return String(decoding: try encoder.encode(body), as: UTF8.self)
        }
        #expect(try json(SendMessageBody(clientId: "k", content: "oi")) == #"{"clientId":"k","content":"oi"}"#)
        #expect(try json(SendMessageBody(clientId: "k", content: "", files: ["f1", "f2"], linkPreview: false))
            == #"{"clientId":"k","content":"","files":["f1","f2"],"linkPreview":false}"#)
    }
}

// Na suíte em série, que divide o `StubURLProtocol`.
extension PlanTests {
    private func client() -> APIClient {
        APIClient(baseURL: URL(string: "https://stub.test/api")!, token: "t0k", configuration: StubURLProtocol.configuration())
    }

    @Test func uploadsAFile() async throws {
        StubURLProtocol.respond(status: 201, body: #"{"id":"f1","name":"a+b ç.jpg","url":"/api/files/f1/a.jpg","size":3,"contentType":"image/jpeg","width":1,"height":1,"createdAt":"2026-12-28T12:00:00Z"}"#)
        let file = try await client().uploadFile(name: "a+b ç.jpg", data: Data([1, 2, 3]))
        #expect(file.id == "f1" && file.width == 1)
        let request = try #require(StubURLProtocol.lastRequest)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://stub.test/api/files?name=a%2Bb%20%C3%A7.jpg")
        #expect(request.value(forHTTPHeaderField: "Content-Length") == "3")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer t0k")
        #expect(request.timeoutInterval >= 120)
        // O corpo de um upload nem sempre aparece no URLProtocol.
        if let body = StubURLProtocol.lastBody { #expect(body == Data([1, 2, 3])) }
    }

    @Test(arguments: [(507, "Seu espaço de 500 MB na nuvem está cheio."), (429, "Muitos envios. Espere um pouco."), (413, "O arquivo passa do limite de 15 MB.")])
    func showsTheUploadError(status: Int, message: String) async throws {
        StubURLProtocol.respond(status: status, body: #"{"error":"\#(message)"}"#)
        let error = await #expect(throws: APIError.self) { try await client().uploadFile(name: "a", data: Data([1])) }
        #expect(error == .server(status: status, message: message))
        #expect(error?.localizedDescription == message)
    }

    @Test func readsTheStorageAndTheDraftPreview() async throws {
        StubURLProtocol.respond(status: 200, body: #"{"files":[],"used":600,"quota":500,"maxFileSize":15728640}"#)
        let storage = try await client().cloudStorage()
        #expect(storage == CloudStorage(used: 600, quota: 500) && storage.free == 0)

        StubURLProtocol.respond(status: 200, body: #"{"url":"https://a.com/?q=1+2&x=y","site":"a.com","kind":"article","title":"T"}"#)
        #expect(try await client().linkPreview(url: "https://a.com/?q=1+2&x=y").title == "T")
        let query = try #require(StubURLProtocol.lastRequest?.url?.query(percentEncoded: true))
        #expect(query.contains("%2B") && query.contains("%26x"))
        StubURLProtocol.respond(status: 404, body: "")
        await #expect(throws: APIError.self) { try await client().linkPreview(url: "https://a.com") }
    }
}
