import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import NoxxieKit

// Em série: os testes de rede dividem o `StubURLProtocol`.
@Suite(.serialized) struct PlanTests {
    let decoder = NoxxieJSON.decoder()

    @Test func decodesTheConfigWithPricing() throws {
        let json = """
        {"plans":{"free":{"screenMaxHeight":720,"screenMaxFps":30,"storageBytes":524288000,"roomCapacity":10,"roomScreens":2},
                  "pro":{"screenMaxHeight":1080,"screenMaxFps":60,"storageBytes":5368709120,"roomCapacity":20,"roomScreens":5}},
         "pricing":{"priceCents":750,"currency":"BRL","periodDays":30,"checkoutAvailable":true}}
        """
        let config = try decoder.decode(AppConfig.self, from: Data(json.utf8))
        #expect(config.plans == .defaults)
        #expect(config.pricing == Pricing(priceCents: 750, currency: "BRL", periodDays: 30, checkoutAvailable: true))
    }

    @Test func configFromAnOlderServerFallsBackToDefaults() throws {
        let json = """
        {"plans":{"free":{"screenMaxHeight":360,"screenMaxFps":30,"storageBytes":1048576,"roomCapacity":4,"roomScreens":1},
                  "pro":{"screenMaxHeight":1080,"screenMaxFps":60,"storageBytes":5368709120,"roomCapacity":25,"roomScreens":5}}}
        """
        let config = try decoder.decode(AppConfig.self, from: Data(json.utf8))
        #expect(config.plans.free.roomCapacity == 4)
        #expect(config.pricing == .defaults)
        #expect(try decoder.decode(AppConfig.self, from: Data("{}".utf8)) == AppConfig())
        let partial = try decoder.decode(Pricing.self, from: Data(#"{"priceCents":990}"#.utf8))
        #expect(partial == Pricing(priceCents: 990, currency: "BRL", periodDays: 30, checkoutAvailable: false))
    }

    @Test func decodesTheOwnAccountPlanFields() throws {
        let json = """
        {"id":"a1","name":"Levi","email":"levi@example.com","plan":"pro","proUntil":"2027-01-16T12:00:00Z",
         "proSince":"2026-12-17T12:00:00.123456Z","showProBadge":true,"proBadgeIn":["messages","profile","bogus"],"admin":false,
         "limits":{"screenMaxHeight":1080,"screenMaxFps":60,"storageBytes":5368709120,"roomCapacity":20,"roomScreens":5}}
        """
        let me = try decoder.decode(User.self, from: Data(json.utf8))
        #expect(me.isPro)
        #expect(me.proUntil != nil && me.proSince != nil)
        #expect(me.limits == .defaultPro)
        #expect(me.badgePlaces == [.profile, .messages])
        #expect(me.showsProBadge(in: .messages))
        #expect(!me.showsProBadge(in: .members))

        var hidden = me
        hidden.showProBadge = false
        #expect(!hidden.showsProBadge(in: .profile))
        var free = me
        free.plan = .free
        #expect(!free.showsProBadge(in: .profile))
    }

    @Test func olderServersAndOtherPeople() throws {
        // Conta sem nenhum campo do plano: grátis, sem selo.
        let old = try decoder.decode(User.self, from: Data(#"{"id":"a1","name":"Ana"}"#.utf8))
        #expect(!old.isPro && old.plan == nil && old.limits == nil)
        #expect(!old.showsProBadge(in: .profile))

        // Outra pessoa: `pro` sem lugares (v1) mostra só no perfil.
        let v1 = try decoder.decode(User.self, from: Data(#"{"id":"b2","name":"Bia","pro":true}"#.utf8))
        #expect(v1.showsProBadge(in: .profile))
        #expect(!v1.showsProBadge(in: .messages))
        let v2 = try decoder.decode(User.self, from: Data(#"{"id":"b2","name":"Bia","pro":true,"proBadgeIn":["members"]}"#.utf8))
        #expect(v2.showsProBadge(in: .members) && !v2.showsProBadge(in: .profile))

        // Plano desconhecido conta como grátis; limites incompletos usam o padrão.
        let odd = try decoder.decode(User.self, from: Data(#"{"id":"c3","name":"Caio","plan":"ultra","limits":{"roomCapacity":12}}"#.utf8))
        #expect(odd.plan == .free)
        #expect(odd.limits?.roomCapacity == 12 && odd.limits?.screenMaxHeight == 720)
    }

    @Test func encodesTheBadgeChanges() throws {
        var changes = ProfileChanges()
        changes.showProBadge = false
        changes.proBadgeIn = [.members, .profile, .members]
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let json = String(decoding: try encoder.encode(changes), as: UTF8.self)
        #expect(json == #"{"proBadgeIn":["profile","members"],"showProBadge":false}"#)

        var empty = ProfileChanges()
        empty.proBadgeIn = []
        #expect(String(decoding: try encoder.encode(empty), as: UTF8.self) == #"{"proBadgeIn":[]}"#)
        #expect(!empty.isEmpty)
    }

    @Test func formatsThePrice() {
        #expect(Pricing.defaults.formattedPrice() == "R$ 5,00")
        #expect(Pricing(priceCents: 1990, currency: "BRL", periodDays: 30, checkoutAvailable: false).formattedPrice() == "R$ 19,90")
        #expect(Pricing.defaults.formattedPrice(locale: Locale(identifier: "en_US")).contains("5.00"))
    }

    @Test func describesTheLimits() {
        #expect(PlanText.storage(524_288_000) == "500 MB")
        #expect(PlanText.storage(5_368_709_120) == "5 GB")
        #expect(PlanText.storage(1_610_612_736) == "1,5 GB")
        #expect(PlanText.summary(.defaultPro)
            == "Compartilhe em 1080p a 60 fps, guarde até 5 GB na nuvem e receba até 20 pessoas por sala nos seus servidores.")
        #expect(PlanText.summary(.defaultFree).contains("720p a 30 fps"))
    }

    @Test func decodesThePlanEvents() throws {
        guard case .configUpdated = try RealtimeEvent.decode(Data(#"{"type":"config.updated"}"#.utf8)) else {
            Issue.record("config.updated")
            return
        }
        guard case .planUpdated = try RealtimeEvent.decode(Data(#"{"type":"plan.updated"}"#.utf8)) else {
            Issue.record("plan.updated")
            return
        }
    }

    @Test func betaFreeDefaultsToOn() throws {
        // Config antiga, sem o campo: o Pro grátis do beta vale.
        let old = try decoder.decode(Pricing.self, from: Data(#"{"priceCents":500}"#.utf8))
        #expect(old.betaFree)
        #expect(Pricing.defaults.betaFree && AppConfig().pricing.betaFree)
        let off = try decoder.decode(AppConfig.self, from: Data(#"{"pricing":{"betaFree":false}}"#.utf8))
        #expect(!off.pricing.betaFree)
        #expect(off.pricing.priceCents == 500)
    }

    @Test func decodesTheProSource() throws {
        let beta = try decoder.decode(User.self, from: Data(#"{"id":"a1","name":"Ana","plan":"pro","proSource":"beta"}"#.utf8))
        #expect(beta.proSource == "beta" && beta.hasBetaPro)
        let admin = try decoder.decode(User.self, from: Data(#"{"id":"a1","name":"Ana","plan":"pro","proSource":"admin"}"#.utf8))
        #expect(admin.isPro && !admin.hasBetaPro)
        let old = try decoder.decode(User.self, from: Data(#"{"id":"a1","name":"Ana","plan":"pro"}"#.utf8))
        #expect(old.proSource == nil && !old.hasBetaPro)
        // Pro vencido não conta como Pro do beta.
        let expired = try decoder.decode(User.self, from: Data(#"{"id":"a1","name":"Ana","plan":"free","proSource":"beta"}"#.utf8))
        #expect(!expired.hasBetaPro)
    }

    @Test func sendsTheSessionAndReadsTheAPIError() async throws {
        let api = APIClient(baseURL: URL(string: "https://stub.test/api")!, token: "t0k",
                            configuration: StubURLProtocol.configuration())
        StubURLProtocol.respond(status: 200, body: #"{"id":"a1","name":"Ana","plan":"pro"}"#)
        #expect(try await api.me().isPro)
        let request = try #require(StubURLProtocol.lastRequest)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.absoluteString == "https://stub.test/api/me")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer t0k")

        StubURLProtocol.respond(status: 409, body: #"{"error":"Tente de novo."}"#)
        await #expect(throws: APIError.server(status: 409, message: "Tente de novo.")) { try await api.me() }
    }
}

/// Responde às requisições de `stub.test` sem rede.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var response: (status: Int, body: Data) = (200, Data())
    nonisolated(unsafe) private static var captured: URLRequest?

    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return config
    }

    static func respond(status: Int, body: String) {
        lock.withLock { response = (status, Data(body.utf8)) }
    }

    static var lastRequest: URLRequest? { lock.withLock { captured } }

    /// O corpo da última requisição; o URLSession da Apple o entrega como stream.
    static var lastBody: Data? {
        guard let request = lastRequest else { return nil }
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(contentsOf: buffer[..<count]) }
        return data
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "stub.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let (status, body) = Self.lock.withLock {
            Self.captured = request
            return Self.response
        }
        let http = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                   headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
