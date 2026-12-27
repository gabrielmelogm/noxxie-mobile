import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import NoxxieKit

struct AvatarCropTests {
    @Test func coversTheCircleAndStartsCentered() {
        let crop = AvatarCrop(width: 2000, height: 1000)
        #expect(crop.displayWidth == 2 && crop.displayHeight == 1)
        #expect(crop.source == (500, 0, 1000))
    }

    @Test func panStopsAtTheEdges() {
        var crop = AvatarCrop(width: 2000, height: 1000)
        crop.pan(x: 9, y: 9)
        #expect(crop.x == 0.5 && crop.y == 0)
        #expect(crop.source == (0, 0, 1000))
        crop.pan(x: -99, y: 0)
        #expect(crop.source == (1000, 0, 1000))
    }

    @Test func zoomKeepsTheCenterAndTheLimits() {
        var crop = AvatarCrop(width: 1000, height: 1500)
        crop.setZoom(2)
        #expect(crop.source == (250, 500, 500))
        crop.pan(x: 0.25, y: 0)
        #expect(crop.source == (125, 500, 500))
        crop.setZoom(9)
        #expect(crop.zoom == 3)
        // O ponto no centro do círculo continua o mesmo (375 px).
        #expect(abs(crop.source.x + crop.source.side / 2 - 375) <= 1)
        crop.setZoom(0.1)
        #expect(crop.zoom == 1 && crop.x == 0)
        crop.setZoom(.nan)
        #expect(crop.zoom == 1)
    }

    @Test func sourceNeverLeavesTheImage() {
        for (width, height) in [(1, 1), (3, 2), (333, 517), (4032, 3024), (100, 2048)] {
            var crop = AvatarCrop(width: width, height: height)
            for zoom in [1.0, 1.37, 2.2, 3] {
                crop.setZoom(zoom)
                for (dx, dy) in [(5.0, 5.0), (-10, -10), (0.3, 0.7)] {
                    crop.pan(x: dx, y: dy)
                    let source = crop.source
                    #expect(source.side >= 1 && source.x >= 0 && source.y >= 0)
                    #expect(source.x + source.side <= width && source.y + source.side <= height)
                }
            }
        }
    }
}

extension PlanTests {
    private func client() -> APIClient {
        APIClient(baseURL: URL(string: "https://stub.test/api")!, token: "t0k", configuration: StubURLProtocol.configuration())
    }

    @Test func uploadsTheRawImageAndReadsTheAccount() async throws {
        StubURLProtocol.respond(status: 200, body: #"{"id":"a1","name":"Ana","avatar":"/api/files/f1/avatar.webp","avatarSource":"upload","avatarBytes":38912}"#)
        let user = try await client().uploadAvatar(Data([0xFF, 0xD8, 0xFF]))
        let request = try #require(StubURLProtocol.lastRequest)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.absoluteString == "https://stub.test/api/me/avatar")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "image/jpeg")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer t0k")
        #expect(StubURLProtocol.lastBody == Data([0xFF, 0xD8, 0xFF]))
        #expect(user.avatarOrigin == .upload && user.avatarBytes == 38912)
        #expect(client().mediaURL(user.avatar)?.absoluteString == "https://stub.test/api/files/f1/avatar.webp")
    }

    @Test func removesTheAvatarAndUsesTheDiscordOne() async throws {
        StubURLProtocol.respond(status: 200, body: #"{"id":"a1","name":"Ana","avatar":null,"avatarSource":null,"avatarBytes":null}"#)
        #expect(try await client().removeAvatar().avatarOrigin == .none)
        #expect(StubURLProtocol.lastRequest?.httpMethod == "DELETE")
        #expect(StubURLProtocol.lastRequest?.url?.path == "/api/me/avatar")

        StubURLProtocol.respond(status: 204, body: "")
        try await client().setDiscordAvatar(true)
        #expect(StubURLProtocol.lastRequest?.httpMethod == "PATCH")
        #expect(StubURLProtocol.lastRequest?.url?.path == "/api/discord/account")
        #expect(StubURLProtocol.lastBody == Data(#"{"useAvatar":true}"#.utf8))

        StubURLProtocol.respond(status: 200, body: #"{"enabled":true,"account":{"id":"9","username":"ana","displayName":"","useAvatar":false,"canListGuilds":true}}"#)
        #expect(try await client().discordStatus().account?.name == "ana")
        StubURLProtocol.respond(status: 200, body: #"{"enabled":true,"account":null}"#)
        #expect(try await client().discordStatus().account == nil)
    }

    @Test(arguments: [404, 405]) func explainsServersWithoutTheAvatarRoute(status: Int) async throws {
        StubURLProtocol.respond(status: status, body: "")
        let expected = APIError.server(status: status, message: "Este servidor do Noxxie ainda não aceita foto de perfil.")
        await #expect(throws: expected) { try await client().uploadAvatar(Data([1])) }
        await #expect(throws: expected) { try await client().removeAvatar() }
        StubURLProtocol.respond(status: 413, body: #"{"error":"A imagem passa de 2 MB."}"#)
        await #expect(throws: APIError.server(status: 413, message: "A imagem passa de 2 MB.")) { try await client().uploadAvatar(Data([1])) }
    }

    @Test func fileSizes() {
        #expect(PlanText.fileSize(38_912) == "38 KB")
        #expect(PlanText.fileSize(10) == "1 KB")
        #expect(PlanText.fileSize(4_404_019) == "4,2 MB")
        #expect(PlanText.fileSize(1_048_500) == "1 MB")
    }
}
