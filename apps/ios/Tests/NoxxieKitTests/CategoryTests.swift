import Foundation
import Testing
@testable import NoxxieKit

@Suite struct CategoryTests {
    private func channel(_ id: String, _ categoryId: String? = nil, _ type: ChannelKind = .text) -> Channel {
        var channel = Channel(id: id, serverId: "s", name: id, type: type)
        channel.categoryId = categoryId
        return channel
    }
    private func category(_ id: String, isPrivate: Bool = false) -> ChannelCategory {
        ChannelCategory(id: id, serverId: "s", name: id, isPrivate: isPrivate)
    }
    private func ids(_ layout: ChannelLayout) -> String { layout.rows.map(\.id).joined(separator: " ") }

    private var layout: ChannelLayout {
        ChannelLayout(channels: [channel("avisos"), channel("geral", "A"), channel("random", "A"), channel("cofre", "C")],
                      categories: [category("A"), category("B"), category("C", isPrivate: true)])
    }

    /// 0 avisos, 1 A, 2 geral, 3 random, 4 B, 5 C, 6 cofre.
    @Test func movesChannelsBetweenCategories() throws {
        #expect(ids(layout) == "avisos A geral random B C cofre")
        #expect(layout.move(from: 0, to: 3) == .channel(id: "avisos", categoryId: "A", beforeId: "random"))
        #expect(layout.move(from: 0, to: 4) == .channel(id: "avisos", categoryId: "A", beforeId: nil))
        #expect(layout.move(from: 3, to: 5) == .channel(id: "random", categoryId: "B", beforeId: nil))
        #expect(layout.move(from: 6, to: 0) == .channel(id: "cofre", categoryId: nil, beforeId: "avisos"))
        // Logo acima da primeira categoria, fica sem nenhuma.
        #expect(layout.move(from: 2, to: 1) == .channel(id: "geral", categoryId: nil, beforeId: nil))
        // O primeiro canal da categoria já está ali.
        #expect(layout.move(from: 2, to: 2) == nil)
        #expect(layout.move(from: 2, to: 3) == nil)
        #expect(layout.move(from: 9, to: 0) == nil)
        let move = try #require(layout.move(from: 0, to: 7))
        let next = layout.applying(move)
        #expect(ids(next) == "A geral random B C cofre avisos")
        #expect(next.channels.last?.isPrivate == true)
    }

    @Test func movesCategoriesWithTheirChannels() throws {
        #expect(layout.move(from: 5, to: 0) == .category(id: "C", beforeId: "A"))
        #expect(layout.move(from: 1, to: 7) == .category(id: "A", beforeId: nil))
        // No meio dos canais dela mesma, nada muda.
        #expect(layout.move(from: 1, to: 3) == nil)
        // No meio dos canais de outra, vai para depois dela.
        #expect(layout.move(from: 4, to: 3) == nil)
        #expect(layout.move(from: 5, to: 3) == .category(id: "C", beforeId: "B"))
        #expect(ids(layout.applying(.category(id: "C", beforeId: "A"))) == "avisos C cofre A geral random B")
    }

    @Test func keepsTextAndVoiceApartWithoutCategories() {
        let layout = ChannelLayout(channels: [channel("v1", nil, .voice), channel("t1"), channel("t2"), channel("v2", nil, .voice)], categories: [])
        #expect(ids(layout) == "t1 t2 v1 v2")
        #expect(layout.move(from: 0, to: 2) == .channel(id: "t1", categoryId: nil, beforeId: nil))
        // Uma conversa solta entre as salas fica no fim das conversas.
        #expect(layout.move(from: 1, to: 4) == nil)
        #expect(layout.move(from: 3, to: 0) == .channel(id: "v2", categoryId: nil, beforeId: "v1"))
    }

    @Test func showsAsLooseAChannelWhoseCategoryIsNotSeen() {
        let layout = ChannelLayout(channels: [channel("a", "oculta")], categories: [category("A")])
        #expect(layout.groups.first?.channels.map(\.id) == ["a"])
    }

    @Test func readsTheEvents() throws {
        guard case .categoriesChanged("s") = try RealtimeEvent.decode(Data(#"{"type":"categories.changed","serverId":"s"}"#.utf8)) else {
            Issue.record("categories.changed não foi reconhecido"); return
        }
        let json = #"{"type":"category.collapsed","serverId":"s","categoryId":"A","collapsed":true}"#
        guard case .categoryCollapsed("s", "A", true) = try RealtimeEvent.decode(Data(json.utf8)) else {
            Issue.record("category.collapsed não foi reconhecido"); return
        }
    }

    @Test func knowsWhoManagesAndWhoSees() throws {
        let decoder = NoxxieJSON.decoder()
        let roles = try decoder.decode([RoleSummary].self, from: Data(#"[{"id":"m","name":"Mods","color":3066993,"position":1,"permissions":2,"everyone":false},{"id":"s","name":"@everyone","color":null,"position":0,"permissions":8,"everyone":true}]"#.utf8))
        let people = try decoder.decode([ServerMember].self, from: Data(#"[{"user":{"id":"a","name":"Ana"},"owner":true,"roles":[]},{"user":{"id":"b","name":"Bia"},"owner":false,"roles":["m"]},{"user":{"id":"c","name":"Caio"},"owner":false,"roles":[]}]"#.utf8))
        #expect(people.map { RoleSummary.managesChannels($0, roles: roles) } == [true, true, false])
        #expect(CategoryAccess().audience(people) == 3)
        #expect(CategoryAccess(isPrivate: true).audience(people) == 1)
        #expect(CategoryAccess(isPrivate: true, roles: ["m"]).audience(people, creator: "c") == 3)
        #expect(CategoryAccess(isPrivate: true, roles: ["m", "n"]).matches(CategoryAccess(isPrivate: true, roles: ["n", "m"])))
    }
}

/// No `PlanTests` porque o servidor falso é um só, e a suíte dele roda em série.
extension PlanTests {
    private func client() -> APIClient {
        APIClient(baseURL: URL(string: "https://stub.test/api")!, token: "t0k", configuration: StubURLProtocol.configuration())
    }
    private func body() throws -> NSDictionary {
        let data = try #require(StubURLProtocol.lastBody)
        return try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    @Test func talksToTheCategoryRoutes() async throws {
        let created = #"{"id":"A","serverId":"s","name":"Staff","private":true,"people":2,"collapsed":false}"#
        StubURLProtocol.respond(status: 201, body: created)
        let category = try await client().createCategory(serverId: "s", name: "Staff", access: CategoryAccess(isPrivate: true, roles: ["m"]))
        #expect(category.isPrivate && category.people == 2)
        #expect(StubURLProtocol.lastRequest?.url?.path == "/api/servers/s/categories")
        #expect(try body() == ["name": "Staff", "private": true, "roles": ["m"], "members": [String]()] as NSDictionary)

        StubURLProtocol.respond(status: 200, body: created)
        _ = try await client().updateCategory(id: "A", name: "Staff", access: nil)
        #expect(StubURLProtocol.lastRequest?.httpMethod == "PATCH")
        #expect(try body() == ["name": "Staff"] as NSDictionary)

        StubURLProtocol.respond(status: 204, body: "")
        try await client().deleteCategory(id: "A", channels: true)
        #expect(StubURLProtocol.lastRequest?.url?.absoluteString == "https://stub.test/api/categories/A?channels=delete")

        // Os nulos vão escritos.
        try await client().moveChannel(serverId: "s", .channel(id: "c", categoryId: nil, beforeId: nil))
        #expect(StubURLProtocol.lastRequest?.url?.path == "/api/servers/s/channels/move")
        #expect(try body() == ["type": "channel", "id": "c", "categoryId": NSNull(), "beforeId": NSNull()] as NSDictionary)
        try await client().setCategoryCollapsed(id: "A", false)
        #expect(StubURLProtocol.lastRequest?.httpMethod == "DELETE")
    }
}
