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
        let files: [OutgoingFile]
        /// `false` se a pessoa tirou a prévia do link.
        let linkPreview: Bool?
        /// O que já subiu: o reenvio continua daqui.
        var uploads: UploadQueue
        var failed = false
        /// O que o filtro do servidor recusou no texto.
        var refused: FilterMatch?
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
    /// Os anexos da próxima mensagem.
    let tray = AttachmentTrayModel()
    /// A mensagem que o filtro acabou de recusar, à espera de voltar ao campo.
    private(set) var refusedId: String?
    /// Por que o texto voltou ao campo; some no próximo envio.
    private(set) var refusal: FilterMatch?
    var refusedEdit: RefusedEdit?

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var lastTypingSent = Date.distantPast
    @ObservationIgnored private var typingSweep: Task<Void, Never>?
    /// Envios em andamento, por `clientId`.
    @ObservationIgnored private var deliveries: [String: Task<Void, Never>] = [:]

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

    /// Envia o texto com os anexos da bandeja.
    func send(_ text: String, linkPreview: Bool? = nil) {
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard channel.readOnly != true, tray.preparing == 0, !content.isEmpty || !tray.files.isEmpty else { return }
        enqueue(content: String(content.prefix(4000)), files: tray.take(), linkPreview: linkPreview)
    }

    func sendGif(_ gif: GifChoice) {
        enqueue(content: "", gif: gif)
    }

    private func enqueue(content: String, gif: GifChoice? = nil, files: [OutgoingFile] = [], linkPreview: Bool? = nil) {
        guard channel.readOnly != true else { return }
        let item = Pending(clientId: UUID().uuidString.lowercased(), content: content, replyTo: replyingTo?.id, gif: gif,
                           files: files, linkPreview: linkPreview, uploads: UploadQueue(sizes: files.map(\.size)))
        replyingTo = nil
        refusal = nil
        pending.append(item)
        deliver(item.clientId)
    }

    func retry(_ item: Pending) {
        guard let index = pending.firstIndex(where: { $0.clientId == item.clientId }), pending[index].failed else { return }
        pending[index].failed = false
        pending[index].refused = nil
        deliver(item.clientId)
    }

    /// Desiste de uma mensagem que falhou ou cujos arquivos ainda estão subindo.
    func discard(_ item: Pending) {
        // Com os arquivos no lugar, a mensagem já está a caminho e não dá mais para parar.
        guard let item = pending.first(where: { $0.clientId == item.clientId }), item.failed || item.uploads.next != nil else { return }
        deliveries[item.clientId]?.cancel()
        settle(item.clientId)
    }

    /// A mensagem saiu da fila: os arquivos temporários não servem mais.
    private func settle(_ clientId: String) {
        for item in pending where item.clientId == clientId {
            for file in item.files { file.delete() }
        }
        pending.removeAll { $0.clientId == clientId }
    }

    private func deliver(_ clientId: String) {
        deliveries[clientId] = Task {
            await upload(clientId)
            await post(clientId)
            deliveries[clientId] = nil
        }
    }

    /// Sobe um arquivo por vez, na ordem, só os que ainda faltam.
    private func upload(_ clientId: String) async {
        while let app, let item = pending.first(where: { $0.clientId == clientId }), !item.failed, let index = item.uploads.next {
            let api = app.api
            let file = item.files[index]
            let uploaded = await app.attempt {
                try await api.uploadFile(name: file.name, data: Data(contentsOf: file.url, options: .mappedIfSafe)) { fraction in
                    Task { @MainActor in
                        self.update(clientId) { $0.uploads.advance(index, to: fraction) }
                    }
                }
            }
            update(clientId) {
                if let uploaded {
                    $0.uploads.finish(index, id: uploaded.id)
                } else {
                    $0.uploads.interrupt()
                    $0.failed = true
                }
            }
        }
    }

    private func post(_ clientId: String) async {
        guard let app, let item = pending.first(where: { $0.clientId == clientId }), !item.failed else { return }
        let api = app.api
        let channelId = channel.id
        // O `clientId` torna o reenvio seguro: a API devolve a mesma mensagem.
        let body = SendMessageBody(clientId: item.clientId, content: item.content, replyTo: item.replyTo,
                                   files: item.uploads.fileIds, gif: item.gif, linkPreview: item.linkPreview)
        switch await app.attempt({ try await catchingRefusal { try await api.sendMessage(channelId: channelId, body) } }) {
        case .success(let message):
            receive(message)
        case .failure(let error):
            update(clientId) { $0.failed = true }
            refused(error) { match in
                update(clientId) { $0.refused = match }
                refusedId = clientId
            }
        case nil:
            update(clientId) { $0.failed = true }
        }
    }

    /// Devolve ao campo vazio a mensagem recusada, com os anexos e a resposta.
    /// `nil` se não há o que devolver ou a bandeja já tem outros anexos.
    func takeBackRefused() -> String? {
        guard let id = refusedId else { return nil }
        refusedId = nil
        guard tray.count == 0, let item = pending.first(where: { $0.clientId == id }), let match = item.refused else { return nil }
        pending.removeAll { $0.clientId == id }
        tray.restore(item.files)
        if replyingTo == nil { replyingTo = messages.first { $0.id == item.replyTo } }
        refusal = match
        return item.content
    }

    /// O filtro é tratado por quem chamou; o castigo aparece no alerta do app.
    private func refused(_ error: ModerationRefusal, filter: (FilterMatch) -> Void) {
        switch error.cause {
        case .filter(let match):
            filter(match)
        case .timedOut:
            app?.alert = error.message
            Task { await app?.moderation.loadOwn() }
        }
    }

    private func update(_ clientId: String, _ change: (inout Pending) -> Void) {
        guard let index = pending.firstIndex(where: { $0.clientId == clientId }) else { return }
        change(&pending[index])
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
            switch await app.attempt({ try await catchingRefusal { try await app.api.editMessage(channelId: channelId, messageId: message.id, content: content) } }) {
            case .success(let updated): receive(updated)
            case .failure(let error): refused(error) { refusedEdit = RefusedEdit(message: message, text: content, match: $0) }
            case nil: break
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
        settle(message.clientId)
        typists.removeAll { $0.user.id == message.author.id }
        if let index = messages.firstIndex(where: { $0.id == message.id }) {
            var message = message
            message.linkPreview = message.linkPreview?.keepingFinished(messages[index].linkPreview)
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
