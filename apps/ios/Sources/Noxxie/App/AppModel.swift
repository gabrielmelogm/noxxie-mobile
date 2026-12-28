import Foundation
import NoxxieKit
import Observation

/// Estado do app: sessão, listas e o laço de eventos do realtime.
@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case loading
        case signedOut
        case signedIn
        /// Tem sessão salva, mas a API não respondeu.
        case offline(String)
    }

    var phase: Phase = .loading
    var me: User?
    var servers: [Server] = []
    var channels: [String: [Channel]] = [:]
    /// Categorias de cada servidor, em ordem (veja `AppModel+Categories.swift`).
    var categories: [String: [ChannelCategory]] = [:]
    @ObservationIgnored var channelMoves = ChannelMoves()
    var conversations: [Conversation] = []
    var friends = FriendList()
    /// Quem a pessoa bloqueou.
    private(set) var blocked: [BlockedPerson] = []
    /// Mensagens não lidas por canal (a API limita em 100).
    var unread: [String: ReadState] = [:]
    var connected = false
    var signingIn = false
    var signInError: String?
    /// Erro de uma ação, mostrado num alerta.
    var alert: String?
    var discordLoginEnabled = false
    var appleLoginEnabled = false
    /// Limites dos planos e preço do Pro (`GET /config`). Sem carregar, os padrões.
    var config = AppConfig()
    private(set) var provider: Provider?
    private(set) var language = InterfaceLanguage(rawValue: UserDefaults.standard.string(forKey: "interfaceLanguage") ?? "") ?? .system
    private(set) var presence = PresenceStatus(rawValue: UserDefaults.standard.string(forKey: "presence") ?? "") ?? .online
    private(set) var savingProfile = false
    /// Canal aberto na tela: não conta como não lido.
    var activeChannel: String?
    /// Aba escolhida.
    var tab: Tab = .servers
    /// Servidor a abrir na aba de servidores (toque numa notificação).
    var openingServer: Server?

    enum Tab: Hashable { case servers, conversations, friends, profile }

    let api = APIClient()
    let realtime: RealtimeClient
    let voice = VoiceModel()
    @ObservationIgnored private var chats: [String: ChatModel] = [:]
    @ObservationIgnored private var listeners: [Task<Void, Never>] = []
    /// O primeiro `ready` da sessão vem logo depois do `reload()` do login.
    @ObservationIgnored private var readyBefore = false
    @ObservationIgnored private var sessionID = UUID()
    @ObservationIgnored private var endingSession = false
    /// Última mudança do selo: só a resposta dela vale.
    @ObservationIgnored private var badgeRevision = 0

    init() {
        realtime = RealtimeClient(url: api.realtimeURL)
        voice.attach(self)
        PushNotifications.shared.attach(self)
        listeners.append(Task { [weak self] in
            guard let events = self?.realtime.events else { return }
            for await event in events { self?.handle(event) }
        })
        listeners.append(Task { [weak self] in
            guard let states = self?.realtime.connection else { return }
            for await connected in states {
                self?.connected = connected
                self?.voice.connectionChanged(connected)
                if connected, let self, self.presence != .online {
                    self.setPresence(self.presence)
                }
            }
        })
        Task { await bootstrap() }
    }

    // MARK: - Sessão

    func bootstrap() async {
        async let discord = try? api.discordAuthEnabled()
        async let apple = try? api.appleAuthEnabled()
        discordLoginEnabled = await discord ?? false
        appleLoginEnabled = await apple ?? false
        guard let session = SessionStore.load() else {
            phase = .signedOut
            return
        }
        await api.setToken(session.token)
        do {
            applyOwnProfile(try await api.me())
            provider = session.provider
            sessionID = UUID()
            phase = .signedIn
            await realtime.start(token: session.token)
            await PushNotifications.shared.sync()
            await reload()
        } catch APIError.unauthorized {
            await endSession()
        } catch {
            phase = .offline(error.localizedDescription)
        }
    }

    enum Provider: String, Codable { case google, discord, apple }

    /// Login pelo navegador, com o Google ou o Discord.
    func signIn(with provider: Provider) async {
        await signIn(with: provider) { [api] in
            let flow = BrowserSignIn(api: api)
            return provider == .google ? try await flow.google() : try await flow.discord()
        }
    }

    /// Login com a Apple, depois que a pessoa confirmou na folha do iOS.
    func signIn(withApple login: AppleLogin) async {
        await signIn(with: .apple) { [api] in try await api.appleLogin(login) }
    }

    private func signIn(with provider: Provider, _ flow: () async throws -> AuthSession) async {
        guard !signingIn else { return }
        signingIn = true
        signInError = nil
        defer { signingIn = false }
        do {
            let session = try await flow()
            SessionStore.save(.init(token: session.token, provider: provider))
            await api.setToken(session.token)
            applyOwnProfile(session.user)
            self.provider = provider
            sessionID = UUID()
            phase = .signedIn
            await realtime.start(token: session.token)
            await PushNotifications.shared.sync()
            await reload()
        } catch is CancellationError {
            // A pessoa fechou o navegador.
        } catch {
            signInError = error.localizedDescription
        }
    }

    func signOut() async {
        try? await api.logout()
        await endSession()
    }

    /// Esquece a sessão local (logout ou sessão expirada).
    func endSession() async {
        guard !endingSession else { return }
        endingSession = true
        defer { endingSession = false }
        sessionID = UUID()
        voice.reset()
        SessionStore.clear()
        await api.setToken(nil)
        await realtime.stop()
        me = nil
        provider = nil
        servers = []
        channels = [:]
        categories = [:]
        channelMoves = ChannelMoves()
        conversations = []
        friends = FriendList()
        blocked = []
        unread = [:]
        config = AppConfig()
        chats = [:]
        readyBefore = false
        if tab == .profile { tab = .servers }
        phase = .signedOut
    }

    func saveProfile(_ changes: ProfileChanges) async throws -> User {
        try await changeProfile { try await $0.updateProfile(changes) }
    }

    func uploadAvatar(_ jpeg: Data) async throws -> User {
        try await changeProfile { try await $0.uploadAvatar(jpeg) }
    }

    func removeAvatar() async throws -> User {
        try await changeProfile { try await $0.removeAvatar() }
    }

    func useDiscordAvatar() async throws -> User {
        try await changeProfile {
            try await $0.setDiscordAvatar(true)
            return try await $0.me()
        }
    }

    private func changeProfile(_ change: @MainActor (APIClient) async throws -> User) async throws -> User {
        guard !savingProfile else { throw CancellationError() }
        savingProfile = true
        defer { savingProfile = false }
        let sessionID = self.sessionID
        do {
            let updated = try await change(api)
            guard sessionID == self.sessionID else { throw CancellationError() }
            applyOwnProfile(updated)
            return updated
        } catch APIError.unauthorized {
            if sessionID == self.sessionID { await endSession() }
            throw APIError.unauthorized
        }
    }

    func deleteAccount() async throws {
        let sessionID = self.sessionID
        do {
            try await api.deleteAccount()
            if sessionID == self.sessionID { await endSession() }
        } catch APIError.unauthorized {
            if sessionID == self.sessionID { await endSession() }
            throw APIError.unauthorized
        }
    }

    /// Aceita os termos em vigor. Se eles mudaram (409), recarrega a conta para
    /// a tela pedir o aceite da versão nova.
    func acceptTerms() async throws {
        guard let version = me?.termsVersion else { return }
        let sessionID = self.sessionID
        do {
            let user = try await api.acceptTerms(version: version)
            guard sessionID == self.sessionID else { throw CancellationError() }
            applyOwnProfile(user)
        } catch APIError.unauthorized {
            if sessionID == self.sessionID { await endSession() }
            throw APIError.unauthorized
        } catch let error as APIError {
            if case .server(status: 409, _) = error { await reloadMe() }
            throw error
        }
    }

    /// Mostra ou esconde o selo Pro, ou muda onde ele aparece. Muda na hora e
    /// volta ao que o servidor tem se der errado.
    func setProBadge(show: Bool? = nil, places: [ProBadgePlace]? = nil) {
        guard var updated = me else { return }
        let previous = updated
        var changes = ProfileChanges()
        if let show {
            updated.showProBadge = show
            changes.showProBadge = show
        }
        if let places {
            let ordered = ProBadgePlace.normalized(places)
            updated.proBadgeIn = ordered.map(\.rawValue)
            changes.proBadgeIn = ordered
        }
        guard !changes.isEmpty else { return }
        me = updated
        badgeRevision += 1
        let revision = badgeRevision
        let sessionID = self.sessionID
        Task {
            do {
                let user = try await api.updateProfile(changes)
                guard sessionID == self.sessionID, revision == badgeRevision else { return }
                applyOwnProfile(user)
            } catch APIError.unauthorized {
                if sessionID == self.sessionID { await endSession() }
            } catch {
                guard sessionID == self.sessionID, revision == badgeRevision else { return }
                alert = error.localizedDescription
                if let user = try? await api.me(), sessionID == self.sessionID, revision == badgeRevision {
                    applyOwnProfile(user)
                } else if sessionID == self.sessionID, revision == badgeRevision {
                    me = previous
                }
            }
        }
    }

    /// Recarrega a própria conta (plano, limites, selo).
    func reloadMe() async {
        let sessionID = self.sessionID
        guard let user = try? await api.me(), sessionID == self.sessionID, phase == .signedIn else { return }
        applyOwnProfile(user)
    }

    /// Carrega a configuração remota. Falha em silêncio: servidor antigo não tem
    /// `/config` e as telas usam os padrões.
    func loadConfig() async {
        let sessionID = self.sessionID
        guard let value = try? await api.config(), sessionID == self.sessionID else { return }
        config = value
    }

    private func applyOwnProfile(_ user: User) {
        me = user
        language = InterfaceLanguage(rawValue: user.language ?? "") ?? .system
        UserDefaults.standard.set(language.rawValue, forKey: "interfaceLanguage")
    }

    // MARK: - Dados

    func reload() async {
        async let servers = attempt { try await self.api.servers() }
        async let conversations = attempt { try await self.api.conversations() }
        async let friends = attempt { try await self.api.friends() }
        async let reads = attempt { try await self.api.readStates() }
        if let value = await servers { self.servers = value }
        if let value = await conversations { self.conversations = value }
        if let value = await friends { self.friends = value }
        if let value = await reads { unread = Dictionary(value.map { ($0.channelId, $0) }, uniquingKeysWith: { a, _ in a }) }
        await reloadBlocked()
        await loadConfig()
    }

    func loadChannels(serverId: String) async {
        await loadChannelLayout(serverId: serverId)
    }

    /// Mostra o servidor na aba de servidores; sem a lista ainda, espera o `reload`.
    func openServer(id: String) {
        tab = .servers
        Task {
            if !servers.contains(where: { $0.id == id }) { await reload() }
            guard let server = servers.first(where: { $0.id == id }) else { return }
            openingServer = server
            await loadChannels(serverId: id)
        }
    }

    func reloadFriends() async {
        if let value = await attempt({ try await self.api.friends() }) { friends = value }
    }

    /// Falha em silêncio: servidor antigo não tem `/blocks`.
    func reloadBlocked() async {
        let sessionID = self.sessionID
        guard let value = try? await api.blocked(), sessionID == self.sessionID else { return }
        blocked = value
    }

    func isBlocked(_ userId: String) -> Bool { blocked.contains { $0.id == userId } }

    /// Bloqueia ou desbloqueia. A lista de amigos muda junto (`friends.changed`).
    func setBlocked(_ user: User, _ value: Bool) async {
        guard await attempt({ try await self.api.setBlocked(userId: user.id, value) }) != nil else { return }
        blocked.removeAll { $0.id == user.id }
        if value {
            blocked.insert(BlockedPerson(user: user, createdAt: .now), at: 0)
            friends.friends.removeAll { $0.user.id == user.id }
            friends.incoming.removeAll { $0.user.id == user.id }
            friends.outgoing.removeAll { $0.user.id == user.id }
        }
    }

    func reloadConversations() async {
        if let value = await attempt({ try await self.api.conversations() }) { conversations = value }
    }

    /// Assina os eventos do servidor na tela (digitação, edições, reações).
    func watch(serverId: String?) {
        Task { await realtime.watch(serverId: serverId) }
    }

    func chat(for channel: Channel) -> ChatModel {
        if let chat = chats[channel.id] { return chat }
        let chat = ChatModel(channel: channel, app: self)
        chats[channel.id] = chat
        return chat
    }

    func openConversation(with user: User) async -> Conversation? {
        guard let conversation = await attempt({ try await self.api.openConversation(userId: user.id) }) else { return nil }
        if !conversations.contains(where: { $0.id == conversation.id }) {
            conversations.insert(conversation, at: 0)
        }
        return conversation
    }

    func unreadCount(channelId: String) -> Int { unread[channelId]?.unread ?? 0 }

    func unreadCount(serverId: String) -> Int {
        unread.values.filter { $0.serverId == serverId }.reduce(0) { $0 + $1.unread }
    }

    func markRead(channelId: String, messageId: String) {
        guard let current = unread[channelId] else {
            unread[channelId] = ReadState(channelId: channelId, serverId: nil, lastReadId: messageId, unread: 0)
            Task { _ = await attempt { try await self.api.markRead(channelId: channelId, messageId: messageId) } }
            return
        }
        guard (Int64(messageId) ?? 0) > (Int64(current.lastReadId) ?? 0) || current.unread > 0 else { return }
        unread[channelId]?.lastReadId = messageId
        unread[channelId]?.unread = 0
        Task { _ = await attempt { try await self.api.markRead(channelId: channelId, messageId: messageId) } }
    }

    func setPresence(_ status: PresenceStatus) {
        presence = status
        UserDefaults.standard.set(status.rawValue, forKey: "presence")
        Task { await realtime.send(.setPresence(status)) }
    }

    /// Roda uma chamada à API. Encerra a sessão no 401 e mostra os outros
    /// erros num alerta.
    func attempt<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T) async -> T? {
        do {
            return try await operation()
        } catch APIError.unauthorized {
            await endSession()
        } catch is CancellationError {
        } catch {
            alert = error.localizedDescription
        }
        return nil
    }

    // MARK: - Realtime

    private func handle(_ event: RealtimeEvent) {
        voice.handle(event)
        switch event {
        case .ready:
            guard readyBefore else { readyBefore = true; break }
            // Reconectou: o que mudou enquanto estava fora volta pela API.
            Task {
                await reload()
                for chat in chats.values { await chat.catchUp() }
            }
        case .sessionExpired:
            Task { await endSession() }
        case .pong, .other, .error, .serverSnapshot, .voiceParticipants, .voiceJoined, .voiceLeft, .voiceSignal,
             .voiceRing, .voiceRingEnded, .voiceReaction:
            break

        case let .messageCreated(message, serverId):
            chats[message.channelId]?.receive(message)
            if serverId == nil { bumpConversation(with: message) }
            if message.author.id != me?.id, activeChannel != message.channelId {
                var state = unread[message.channelId]
                    ?? ReadState(channelId: message.channelId, serverId: serverId, lastReadId: "0", unread: 0)
                state.unread = min(100, state.unread + 1)
                unread[message.channelId] = state
                if presence != .dnd, !voice.inCall, !isBlocked(message.author.id),
                   serverId == nil || message.mentions?.contains(where: { $0.id == me?.id }) == true {
                    PushNotifications.shared.playMessageSound()
                }
            }
        case .messageUpdated(let message):
            chats[message.channelId]?.receive(message)
        case let .messageDeleted(channelId, messageId):
            chats[channelId]?.remove(messageId)
        case let .messageReactions(channelId, messageId, reactions):
            chats[channelId]?.setReactions(reactions, on: messageId)
        case let .typing(channelId, user):
            if !isBlocked(user.id) { chats[channelId]?.typing(user) }

        case let .presenceUpdated(userId, status):
            if let index = friends.friends.firstIndex(where: { $0.user.id == userId }) {
                friends.friends[index].status = status
            }
        case let .readUpdated(channelId, lastReadId):
            unread[channelId]?.lastReadId = lastReadId
            unread[channelId]?.unread = 0
        case .dmCreated(let conversation):
            if !conversations.contains(where: { $0.id == conversation.id }) {
                conversations.insert(conversation, at: 0)
            }
        case .friendsChanged:
            Task { await reloadFriends() }
        case .blocksChanged:
            Task { await reloadBlocked() }
        case .userUpdated(let user):
            if user.id == me?.id, let me {
                // `user.updated` é o perfil público: o e-mail, o idioma e o
                // plano ficam como estão.
                var updated = user
                updated.email = me.email
                updated.language = me.language
                updated.plan = me.plan
                updated.proUntil = me.proUntil
                updated.proSince = me.proSince
                updated.showProBadge = me.showProBadge
                updated.limits = me.limits
                updated.admin = me.admin
                updated.termsPending = me.termsPending
                updated.termsVersion = me.termsVersion
                updated.proBadgeIn = me.proBadgeIn
                if updated.avatar == me.avatar { updated.avatarBytes = me.avatarBytes }
                self.me = updated
                // Foto trocada em outro aparelho: o tamanho dela só vem no `/me`.
                if updated.avatarOrigin == .upload, updated.avatarBytes == nil, !savingProfile {
                    Task { await reloadMe() }
                }
            }
        case .configUpdated:
            Task {
                await reloadMe()
                await loadConfig()
            }
        case .planUpdated:
            Task { await reloadMe() }

        case .channelCreated(var channel), .channelUpdated(var channel):
            guard let serverId = channel.serverId else { break }
            var list = channels[serverId] ?? []
            if let index = list.firstIndex(where: { $0.id == channel.id }) {
                channel.categoryId = channel.categoryId ?? list[index].categoryId
                list[index] = channel
            } else { list.append(channel) }
            channels[serverId] = list
        case let .channelDeleted(serverId, channelId):
            if let serverId { channels[serverId]?.removeAll { $0.id == channelId } }
            chats[channelId] = nil
        case .categoryCollapsed(let serverId, let categoryId, let collapsed):
            showCollapsed(serverId: serverId, categoryId: categoryId, collapsed)
        case .channelsChanged(let serverId), .categoriesChanged(let serverId):
            Task { await loadChannels(serverId: serverId) }
        case .serverUpdated(let server):
            if let index = servers.firstIndex(where: { $0.id == server.id }) { servers[index] = server }
        case .serverGone(let serverId):
            servers.removeAll { $0.id == serverId }
            channels[serverId] = nil
            categories[serverId] = nil
        }
    }

    /// Leva a conversa da DM para o topo com a última mensagem.
    private func bumpConversation(with message: Message) {
        guard let index = conversations.firstIndex(where: { $0.channel.id == message.channelId }) else {
            // DM que ainda não está na lista.
            Task { await reloadConversations() }
            return
        }
        var conversation = conversations.remove(at: index)
        conversation.lastMessageId = message.id
        conversation.lastMessage = LastMessage(id: message.id, authorId: message.author.id, content: message.displayContent, createdAt: message.createdAt)
        conversations.insert(conversation, at: 0)
    }
}
