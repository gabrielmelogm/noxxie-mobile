import Foundation
import NoxxieKit
import Observation

/// A moderação dos servidores: os castigos da própria pessoa e, no servidor
/// aberto, os cargos, as pessoas e (para quem pode) os castigos de todos.
@MainActor
@Observable
final class ModerationModel {
    struct ServerState {
        var roles: [Role] = []
        var members: [String: ServerMember] = [:]
        /// `nil` enquanto carrega ou sem a permissão.
        var timeouts: ServerTimeouts?
    }

    /// Meus castigos, por servidor.
    private(set) var own: [String: OwnTimeout] = [:]
    private(set) var servers: [String: ServerState] = [:]
    /// Anda quando um texto de "faltam…" muda ou um castigo acaba.
    private(set) var now = Date()

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var reloads: [String: Task<Void, Never>] = [:]
    /// Muda ao sair da conta: respostas da sessão anterior não valem mais.
    @ObservationIgnored private var session = UUID()

    func attach(_ app: AppModel) { self.app = app }

    func reset() {
        session = UUID()
        clock?.cancel()
        reloads.values.forEach { $0.cancel() }
        reloads = [:]
        own = [:]
        servers = [:]
    }

    // MARK: - Consultas

    /// Meu castigo no servidor, enquanto dura.
    func ownTimeout(serverId: String?) -> OwnTimeout? {
        guard let serverId, let timeout = own[serverId], timeout.expiresAt > now else { return nil }
        return timeout
    }

    func access(_ userId: String?, serverId: String) -> ServerAccess? {
        guard let userId, let state = servers[serverId], let member = state.members[userId] else { return nil }
        return ServerAccess(member: member, roles: state.roles)
    }

    func myAccess(serverId: String) -> ServerAccess? { access(app?.me?.id, serverId: serverId) }

    /// O filtro é só do dono, seja qual for o cargo.
    func canManageFilter(serverId: String) -> Bool { myAccess(serverId: serverId)?.owner == true }
    func canTimeout(serverId: String) -> Bool { myAccess(serverId: serverId)?.can(.timeoutMembers) == true }

    func activeTimeouts(serverId: String) -> [ServerTimeout] {
        servers[serverId]?.timeouts?.active.filter { $0.expiresAt > now } ?? []
    }

    /// O castigo de alguém, para quem pode dar castigo ali.
    func timeout(of userId: String, serverId: String?) -> ServerTimeout? {
        guard let serverId else { return nil }
        return activeTimeouts(serverId: serverId).first { $0.user.id == userId }
    }

    // MARK: - Carregar

    /// Falha em silêncio: um servidor antigo não tem a rota.
    func loadOwn() async {
        guard let app else { return }
        let session = self.session
        guard let list = try? await app.api.ownTimeouts(), session == self.session else { return }
        own = Dictionary(list.map { ($0.serverId, $0) }, uniquingKeysWith: { a, _ in a })
        tick()
    }

    /// Cargos, pessoas e castigos do servidor na tela. O que falhar fica como estava.
    func load(serverId: String) async {
        guard let app else { return }
        let session = self.session, api = app.api
        async let roles = try? api.roles(serverId: serverId)
        async let members = try? api.members(serverId: serverId)
        let (loadedRoles, loadedMembers) = await (roles, members)
        guard session == self.session else { return }
        var state = servers[serverId] ?? ServerState()
        if let loadedRoles { state.roles = loadedRoles }
        if let loadedMembers { state.members = Dictionary(loadedMembers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
        servers[serverId] = state
        await loadTimeouts(serverId: serverId)
    }

    func loadTimeouts(serverId: String) async {
        guard let app else { return }
        guard canTimeout(serverId: serverId) else {
            servers[serverId]?.timeouts = nil
            return
        }
        let session = self.session
        guard let list = try? await app.api.timeouts(serverId: serverId), session == self.session else { return }
        servers[serverId]?.timeouts = list
        tick()
    }

    // MARK: - Ações

    func give(_ user: User, serverId: String, duration: TimeoutDuration, reason: String) async throws {
        guard let app else { return }
        _ = try await app.api.giveTimeout(serverId: serverId, userId: user.id, duration: duration, reason: reason)
        await loadTimeouts(serverId: serverId)
    }

    /// Encerra antes do prazo. O erro aparece no alerta do app.
    func end(_ user: User, serverId: String) async {
        guard let app else { return }
        let api = app.api
        guard await app.attempt({ try await api.endTimeout(serverId: serverId, userId: user.id) }) != nil else { return }
        await loadTimeouts(serverId: serverId)
    }

    /// Dá ou tira de um cargo a permissão de dar castigo.
    func toggleTimeouts(of role: Role, serverId: String) async {
        guard let app else { return }
        let api = app.api
        let permissions = role.permissions.symmetricDifference(.timeoutMembers)
        guard let saved = await app.attempt({ try await api.updateRole(serverId: serverId, roleId: role.id, permissions: permissions) }) else { return }
        if let index = servers[serverId]?.roles.firstIndex(where: { $0.id == saved.id }) { servers[serverId]?.roles[index] = saved }
    }

    // MARK: - Realtime

    func handle(_ event: RealtimeEvent) {
        switch event {
        case let .timeoutUpdated(serverId, serverName, timeout):
            own[serverId] = timeout
            tick()
            let locale = app?.language.locale ?? .current
            if let timeout {
                app?.alert = String(format: settingsString("Você está de castigo em %@ até %@. Motivo: %@", locale: locale),
                                    serverName, TimeoutText.when(timeout.expiresAt, locale: locale), timeout.reason)
            } else {
                app?.alert = String(format: settingsString("Seu castigo em %@ foi encerrado. Você já pode falar de novo.", locale: locale), serverName)
            }
        case .timeoutsChanged(let serverId):
            guard servers[serverId] != nil else { break }
            schedule("timeouts:" + serverId) { await $0.loadTimeouts(serverId: serverId) }
        case .membershipChanged(let serverId):
            guard servers[serverId] != nil else { break }
            schedule("server:" + serverId, after: 1) { await $0.load(serverId: serverId) }
        case .serverGone(let serverId):
            servers[serverId] = nil
            own[serverId] = nil
        default:
            break
        }
    }

    /// O realtime voltou: o que mudou enquanto estava fora vem pela API.
    func catchUp() async {
        await loadOwn()
        for serverId in servers.keys { await load(serverId: serverId) }
    }

    /// Junta uma rajada de eventos num pedido só.
    private func schedule(_ key: String, after seconds: Double = 0.3, _ work: @escaping @MainActor (ModerationModel) async -> Void) {
        reloads[key]?.cancel()
        reloads[key] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            await work(self)
        }
    }

    /// Atualiza a hora e acorda na próxima mudança. Um castigo que acaba sozinho
    /// não tem evento: a lista é lida de novo para ele ir para o histórico.
    private func tick() {
        now = Date()
        for (serverId, state) in servers where state.timeouts?.active.contains(where: { $0.expiresAt <= now }) == true {
            schedule("timeouts:" + serverId, after: 1.5) { await $0.loadTimeouts(serverId: serverId) }
        }
        let ends = own.values.map(\.expiresAt) + servers.values.flatMap { $0.timeouts?.active.map(\.expiresAt) ?? [] }
        clock?.cancel()
        guard let next = TimeLeft.nextChange(of: ends, now: now) else { return }
        clock = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0.05, next.timeIntervalSinceNow + 0.05)))
            guard !Task.isCancelled else { return }
            self?.tick()
        }
    }
}

/// Separa a recusa da moderação dos outros erros, que seguem para o alerta do app.
func catchingRefusal<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> Result<T, ModerationRefusal> {
    do {
        return .success(try await operation())
    } catch APIError.moderation(let refusal) {
        return .failure(refusal)
    }
}

/// Uma edição que o filtro do servidor recusou.
struct RefusedEdit: Equatable {
    let id = UUID()
    let message: Message
    let text: String
    let match: FilterMatch
}
