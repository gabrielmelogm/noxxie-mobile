import Foundation
import NoxxieKit
import Observation

/// Mensagens de um canal: histórico paginado, envio otimista e eventos do
/// realtime.
@MainActor
@Observable
final class ChatModel {
    /// Mensagem enviada que ainda não voltou da API.
    struct Pending: Identifiable, Equatable {
        let clientId: String
        let content: String
        let replyTo: String?
        let gif: GifChoice?
        var failed = false
        var id: String { clientId }
    }

    struct Typist: Identifiable {
        let user: User
        let until: Date
        var id: String { user.id }
    }

    let channel: Channel
    private(set) var messages: [Message] = []
    private(set) var pending: [Pending] = []
    private(set) var typists: [Typist] = []
    private(set) var hasMore = true
    private(set) var loaded = false
    private(set) var loadingOlder = false
    var replyingTo: Message?

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var lastTypingSent = Date.distantPast
    @ObservationIgnored private var typingSweep: Task<Void, Never>?

    init(channel: Channel, app: AppModel) {
        self.channel = channel
        self.app = app
    }

    var me: User? { app?.me }

    // MARK: - Histórico

    func loadInitial() async {
        guard !loaded, let app else { return }
        guard let page = await app.attempt({ try await app.api.messages(channelId: self.channel.id) }) else { return }
        messages = page.messages.sorted { $0.sequence < $1.sequence }
        hasMore = page.hasMore
        loaded = true
        markRead()
    }

    func loadOlder() async {
        guard loaded, hasMore, !loadingOlder, let app, let oldest = messages.first else { return }
        loadingOlder = true
        defer { loadingOlder = false }
        guard let page = await app.attempt({ try await app.api.messages(channelId: self.channel.id, before: oldest.id) }) else { return }
        let known = Set(messages.map(\.id))
        messages.insert(contentsOf: page.messages.filter { !known.contains($0.id) }.sorted { $0.sequence < $1.sequence }, at: 0)
        hasMore = page.hasMore
    }

    /// Depois de reconectar: busca a página mais recente e junta com o que há.
    func catchUp() async {
        guard loaded, let app else { return }
        guard let page = await app.attempt({ try await app.api.messages(channelId: self.channel.id) }) else { return }
        for message in page.messages { receive(message) }
    }

    func markRead() {
        guard let last = messages.last, app?.activeChannel == channel.id else { return }
        app?.markRead(channelId: channel.id, messageId: last.id)
    }

    // MARK: - Enviar

    func send(_ text: String) {
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        enqueue(content: String(content.prefix(4000)))
    }

    func sendGif(_ gif: GifChoice) {
        enqueue(content: "", gif: gif)
    }

    private func enqueue(content: String, gif: GifChoice? = nil) {
        guard channel.readOnly != true else { return }
        let item = Pending(clientId: UUID().uuidString.lowercased(), content: content, replyTo: replyingTo?.id, gif: gif)
        replyingTo = nil
        pending.append(item)
        deliver(item)
    }

    func retry(_ item: Pending) {
        guard let index = pending.firstIndex(of: item) else { return }
        pending[index].failed = false
        deliver(pending[index])
    }

    func discard(_ item: Pending) {
        pending.removeAll { $0.clientId == item.clientId }
    }

    private func deliver(_ item: Pending) {
        guard let app else { return }
        let channelId = channel.id
        Task {
            // O `clientId` torna o reenvio seguro: a API devolve a mesma mensagem.
            let body = SendMessageBody(clientId: item.clientId, content: item.content, replyTo: item.replyTo, gif: item.gif)
            if let message = await app.attempt({ try await app.api.sendMessage(channelId: channelId, body) }) {
                receive(message)
            } else if let index = pending.firstIndex(where: { $0.clientId == item.clientId }) {
                pending[index].failed = true
            }
        }
    }

    /// Avisa que a pessoa está digitando, no máximo a cada 2 s (o mesmo
    /// limite da API).
    func userIsTyping() {
        guard Date().timeIntervalSince(lastTypingSent) > 2, let app else { return }
        lastTypingSent = Date()
        let channelId = channel.id
        Task { await app.realtime.send(.typingStart(channelId: channelId)) }
    }

    func delete(_ message: Message) {
        guard let app else { return }
        let channelId = channel.id
        Task {
            if await app.attempt({ try await app.api.deleteMessage(channelId: channelId, messageId: message.id) }) != nil {
                remove(message.id)
            }
        }
    }

    func edit(_ message: Message, to text: String) {
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty, content != message.content, let app else { return }
        let channelId = channel.id
        Task {
            if let updated = await app.attempt({ try await app.api.editMessage(channelId: channelId, messageId: message.id, content: content) }) {
                receive(updated)
            }
        }
    }

    func toggleReaction(_ emoji: String, on message: Message) {
        guard let app, let me = app.me else { return }
        let mine = message.reactions?.first { $0.emoji == emoji }?.users.contains(me.id) ?? false
        let channelId = channel.id
        Task {
            if let reactions = await app.attempt({ try await app.api.toggleReaction(channelId: channelId, messageId: message.id, emoji: emoji, add: !mine) }) {
                setReactions(reactions, on: message.id)
            }
        }
    }

    // MARK: - Eventos

    func receive(_ message: Message) {
        pending.removeAll { $0.clientId == message.clientId }
        typists.removeAll { $0.user.id == message.author.id }
        if let index = messages.firstIndex(where: { $0.id == message.id }) {
            messages[index] = message
            return
        }
        // Mensagens chegam quase sempre em ordem: procura de trás para a frente.
        let index = messages.lastIndex { $0.sequence < message.sequence }.map { $0 + 1 } ?? 0
        if index == 0, hasMore, !messages.isEmpty { return } // mais antiga que o histórico carregado
        messages.insert(message, at: index)
        markRead()
    }

    func remove(_ messageId: String) {
        messages.removeAll { $0.id == messageId }
    }

    func setReactions(_ reactions: [Reaction], on messageId: String) {
        guard let index = messages.firstIndex(where: { $0.id == messageId }) else { return }
        messages[index].reactions = reactions
    }

    /// O evento `typing` se repete enquanto a pessoa digita; some sozinho.
    func typing(_ user: User) {
        guard user.id != me?.id else { return }
        typists.removeAll { $0.user.id == user.id }
        typists.append(Typist(user: user, until: Date().addingTimeInterval(5)))
        typingSweep?.cancel()
        typingSweep = Task { [weak self] in
            while let self, !self.typists.isEmpty {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                self.typists.removeAll { $0.until < Date() }
            }
        }
    }
}
