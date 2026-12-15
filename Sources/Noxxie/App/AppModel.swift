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
    var conversations: [Conversation] = []
    var friends = FriendList()
    /// Mensagens não lidas por canal (a API limita em 100).
    var unread: [String: ReadState] = [:]
    var connected = false
    var signingIn = false
    var signInError: String?
    /// Erro de uma ação, mostrado num alerta.
    var alert: String?
    var discordLoginEnabled = false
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
            }
        })
        Task { await bootstrap() }
    }

    // MARK: - Sessão

    func bootstrap() async {
        discordLoginEnabled = (try? await api.discordAuthEnabled()) ?? false
        guard let token = SessionStore.load() else {
            phase = .signedOut
            return
        }
        await api.setToken(token)
        do {
            me = try await api.me()
            phase = .signedIn
            await realtime.start(token: token)
            await PushNotifications.shared.enable()
            await reload()
        } catch APIError.unauthorized {
            await endSession()
        } catch {
            phase = .offline(error.localizedDescription)
        }
    }

    enum Provider { case google, discord }

    func signIn(with provider: Provider) async {
        signingIn = true
        signInError = nil
        defer { signingIn = false }
        do {
            let flow = BrowserSignIn(api: api)
            let session = provider == .google ? try await flow.google() : try await flow.discord()
            SessionStore.save(session.token)
            await api.setToken(session.token)
            me = session.user
            phase = .signedIn
            await realtime.start(token: session.token)
            await PushNotifications.shared.enable()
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
        voice.reset()
        SessionStore.clear()
        await api.setToken(nil)
        await realtime.stop()
        me = nil
        servers = []
        channels = [:]
        conversations = []
        friends = FriendList()
        unread = [:]
        chats = [:]
        readyBefore = false
        phase = .signedOut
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
    }

    func loadChannels(serverId: String) async {
        if let value = await attempt({ try await self.api.channels(serverId: serverId) }) {
            channels[serverId] = value
        }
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
             .voiceRing, .voiceRingEnded:
            break

        case let .messageCreated(message, serverId):
            chats[message.channelId]?.receive(message)
            if serverId == nil { bumpConversation(with: message) }
            if message.author.id != me?.id, activeChannel != message.channelId {
                var state = unread[message.channelId]
                    ?? ReadState(channelId: message.channelId, serverId: serverId, lastReadId: "0", unread: 0)
                state.unread = min(100, state.unread + 1)
                unread[message.channelId] = state
            }
        case .messageUpdated(let message):
            chats[message.channelId]?.receive(message)
        case let .messageDeleted(channelId, messageId):
            chats[channelId]?.remove(messageId)
        case let .messageReactions(channelId, messageId, reactions):
            chats[channelId]?.setReactions(reactions, on: messageId)
        case let .typing(channelId, user):
            chats[channelId]?.typing(user)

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
        case .userUpdated(let user):
            if user.id == me?.id {
                // `user.updated` não traz o e-mail nem o idioma.
                var updated = user
                updated.email = me?.email
                updated.language = me?.language
                me = updated
            }

        case .channelCreated(let channel), .channelUpdated(let channel):
            guard let serverId = channel.serverId else { break }
            var list = channels[serverId] ?? []
            if let index = list.firstIndex(where: { $0.id == channel.id }) { list[index] = channel } else { list.append(channel) }
            channels[serverId] = list
        case let .channelDeleted(serverId, channelId):
            if let serverId { channels[serverId]?.removeAll { $0.id == channelId } }
            chats[channelId] = nil
        case .channelsChanged(let serverId):
            Task { await loadChannels(serverId: serverId) }
        case .serverUpdated(let server):
            if let index = servers.firstIndex(where: { $0.id == server.id }) { servers[index] = server }
        case .serverGone(let serverId):
            servers.removeAll { $0.id == serverId }
            channels[serverId] = nil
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
