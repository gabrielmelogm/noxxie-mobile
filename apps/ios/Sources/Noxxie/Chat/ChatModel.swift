import Foundation
import NoxxieKit
import Observation

/// Um destino da rolagem. Cada pedido é novo, mesmo para o mesmo lugar.
struct ChatLanding: Equatable {
    enum Target: Equatable { case end, unread, message(String) }
    let id = UUID()
    let target: Target
    let animated: Bool
}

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
    /// Há mensagens mais novas por carregar, abaixo das que estão na lista.
    private(set) var hasNewer = false
    private(set) var loadingNewer = false
    /// As não lidas até onde o chat guia, e onde fica a linha "Novas mensagens".
    private(set) var batch: UnreadBatch?
    /// Para onde a tela vai depois de carregar ou de um toque.
    private(set) var landing: ChatLanding?
    /// Muda quando a tela deve acompanhar o final: a pessoa estava nele, ou enviou algo.
    private(set) var followTick = 0
    /// A mensagem aberta pela busca, destacada por uns segundos.
    var highlighted: String?
    var replyingTo: Message?
    /// Os anexos da próxima mensagem.
    let tray = AttachmentTrayModel()
    /// A mensagem que o filtro acabou de recusar, à espera de voltar ao campo.
    private(set) var refusedId: String?
    /// Por que o texto voltou ao campo; some no próximo envio.
    private(set) var refusal: FilterMatch?
    var refusedEdit: RefusedEdit?

    @ObservationIgnored private weak var app: AppModel?
    /// Mensagem em que a próxima abertura deve parar (busca).
    @ObservationIgnored var focusNext: String?
    /// A tela está no final da lista. Quem diz é a tela.
    @ObservationIgnored var atEnd = false
    /// Chegaram enquanto a lista não ia até o final: entram quando ela chegar lá.
    @ObservationIgnored private var late: [Message] = []
    /// Última chegada já contada como não lida: ao reconectar, algumas se repetem.
    @ObservationIgnored private var counted: Int64 = 0
    /// Só a carga mais recente troca a lista.
    @ObservationIgnored private var loadRevision = 0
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

    /// Abre na mensagem pedida pela busca, na primeira não lida ou no final.
    /// `fresh`: a tela acabou de ser criada; ao voltar para ela, nada se move.
    func open(fresh: Bool) async {
        let before = landing
        await openHistory(fresh: fresh)
        // Sem conexão, vale o que já estava carregado.
        if fresh, loaded, landing == before { land(.end) }
    }

    private func openHistory(fresh: Bool) async {
        guard let app else { return }
        if let id = focusNext {
            focusNext = nil
            batch = UnreadBatch(opening: app.unread[channel.id])
            // Uma página de cada lado; o resto carrega ao rolar.
            if let sequence = Int64(id) { await load(around: sequence - 1, then: .message(id)) }
            if !loaded { await loadLatest() }
            return
        }
        guard fresh || !loaded else { return }
        batch = UnreadBatch(opening: app.unread[channel.id])
        guard let batch else {
            if loaded, !hasNewer { land(.end) } else { await loadLatest() }
            return
        }
        if loaded, !hasNewer, !batch.startsAbove(firstLoaded: messages.first?.sequence, hasOlder: hasMore) {
            land(.unread)
        } else {
            await load(around: batch.from, then: .unread)
        }
    }

    private func land(_ target: ChatLanding.Target, animated: Bool = false) {
        landing = ChatLanding(target: target, animated: animated)
    }

    /// Troca a lista pela última página do histórico.
    private func loadLatest() async {
        guard let app else { return }
        loadRevision += 1
        let revision = loadRevision
        guard let page = await app.attempt({ try await app.api.messages(channelId: self.channel.id) }),
              revision == loadRevision else { return }
        show(page.messages, hasMore: page.hasMore, hasNewer: false)
        land(.end)
    }

    /// Troca a lista por uma página de cada lado de `marker`.
    private func load(around marker: Int64, then target: ChatLanding.Target) async {
        guard let app else { return }
        loadRevision += 1
        let revision = loadRevision
        async let olderPage = app.attempt { try await app.api.messages(channelId: self.channel.id, before: String(marker + 1)) }
        async let newerPage = app.attempt { try await app.api.messages(channelId: self.channel.id, after: String(marker)) }
        let (older, newer) = (await olderPage, await newerPage)
        guard let older, let newer, revision == loadRevision else { return }
        show(older.messages + newer.messages, hasMore: older.hasMore, hasNewer: newer.hasMore)
        land(target)
    }

    private func show(_ page: [Message], hasMore: Bool, hasNewer: Bool) {
        messages = page.sorted { $0.sequence < $1.sequence }
        self.hasMore = hasMore
        self.hasNewer = hasNewer
        loaded = true
        if !hasNewer { takeLate() }
        counted = max(counted, messages.last?.sequence ?? 0)
    }

    /// A lista chegou ao final do histórico: junta o que veio ao vivo.
    private func takeLate() {
        let last = messages.last?.sequence ?? 0
        messages += late.filter { $0.sequence > last }.sorted { $0.sequence < $1.sequence }
        late = []
    }

    /// A página seguinte, quando o chat abriu no meio do histórico.
    func loadNewer() async {
        guard loaded, hasNewer, !loadingNewer, let app, let newest = messages.last else { return }
        loadingNewer = true
        defer { loadingNewer = false }
        let revision = loadRevision
        guard let page = await app.attempt({ try await app.api.messages(channelId: self.channel.id, after: newest.id) }),
              revision == loadRevision, hasNewer else { return }
        let known = Set(messages.map(\.id))
        messages += page.messages.filter { !known.contains($0.id) }.sorted { $0.sequence < $1.sequence }
        hasNewer = page.hasMore
        if !hasNewer { takeLate() }
    }

    func loadOlder() async {
        guard loaded, hasMore, !loadingOlder, let app, let oldest = messages.first else { return }
        loadingOlder = true
        defer { loadingOlder = false }
        let revision = loadRevision
        guard let page = await app.attempt({ try await app.api.messages(channelId: self.channel.id, before: oldest.id) }),
              revision == loadRevision else { return }
        let known = Set(messages.map(\.id))
        messages.insert(contentsOf: page.messages.filter { !known.contains($0.id) }.sorted { $0.sequence < $1.sequence }, at: 0)
        hasMore = page.hasMore
    }

    /// Depois de reconectar: busca a página mais recente e junta com o que há.
    func catchUp() async {
        guard loaded, let app else { return }
        let revision = loadRevision
        guard let page = await app.attempt({ try await app.api.messages(channelId: self.channel.id) }),
              revision == loadRevision else { return }
        let incoming = page.messages.sorted { $0.sequence < $1.sequence }
        let newest = messages.last?.sequence ?? 0
        if !hasNewer, page.hasMore, let first = incoming.first, first.sequence > newest, !messages.isEmpty {
            // Chegou mais de uma página: o que falta no meio carrega ao rolar.
            hasNewer = true
            batch = UnreadBatch(opening: app.unread[channel.id]) ?? batch
            counted = max(counted, incoming.last?.sequence ?? 0)
        }
        for message in incoming {
            arrived(message)
            receive(message)
        }
    }

    // MARK: - Leitura e rolagem

    /// No final, com a conversa na tela: o que chega é visto na hora.
    var following: Bool { atEnd && !hasNewer && loaded && app?.activeChannel == channel.id }

    /// A primeira não lida, se já está carregada: a linha "Novas mensagens" fica nela.
    var firstUnread: Message? {
        guard let batch, !unreadStartsAbove else { return nil }
        return messages.first { $0.sequence > batch.from && $0.author.id != me?.id }
    }

    /// A primeira não lida está numa página mais antiga.
    var unreadStartsAbove: Bool {
        batch?.startsAbove(firstLoaded: messages.first?.sequence, hasOlder: hasMore) ?? false
    }

    /// Chegou uma mensagem ao vivo. Chame antes de `receive`, que move a lista.
    func arrived(_ message: Message) {
        guard message.sequence > counted else { return }
        counted = message.sequence
        guard message.author.id != me?.id else { return }
        batch = UnreadBatch.adding([message.sequence], to: batch, following: following)
    }

    /// A pessoa viu até esta mensagem.
    func read(upTo sequence: Int64) {
        guard let app, app.activeChannel == channel.id else { return }
        let others = messages.filter { $0.author.id != me?.id }.map(\.sequence)
        app.markRead(channel, upTo: sequence, others: others, complete: !hasNewer)
    }

    /// Chegou ao final: não falta nada.
    func reachedEnd() {
        guard following, let last = messages.last else { return }
        if batch?.seen == false { batch?.seen = true }
        read(upTo: last.sequence)
    }

    /// Outro aparelho leu tudo.
    func readElsewhere() {
        if batch?.seen == false { batch?.seen = true }
    }

    /// "Ir para o final": mostra a mais recente e marca tudo como lido.
    func goToEnd() async {
        if hasNewer { await loadLatest() } else { land(.end, animated: true) }
        guard !hasNewer, let last = messages.last else { return }
        if batch?.seen == false { batch?.seen = true }
        read(upTo: last.sequence)
    }

    /// Vai até a primeira não lida, carregando a parte do histórico em que ela está.
    func goToUnread() async {
        guard let batch else { return }
        if firstUnread != nil { land(.unread, animated: true) } else { await load(around: batch.from, then: .unread) }
    }

    /// "Marcar lida": some a guia e a pessoa continua onde está.
    func markAllRead() async -> Bool {
        guard let app else { return false }
        var newest = messages.last?.sequence
        if hasNewer {
            guard let page = await app.attempt({ try await app.api.messages(channelId: self.channel.id, limit: 1) }) else { return false }
            newest = page.messages.last?.sequence
        }
        guard let newest else { return false }
        if batch?.seen == false { batch?.seen = true }
        app.markRead(channel, upTo: newest, others: [], complete: true)
        return true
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
        // A própria mensagem leva ao final.
        if hasNewer { Task { await goToEnd() } } else { followTick += 1 }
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
        guard !content.isEmpty || message.forwarded != nil, content != message.ownContent, let app else { return }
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
        let follow = following
        settle(message.clientId)
        typists.removeAll { $0.user.id == message.author.id }
        if let index = messages.firstIndex(where: { $0.id == message.id }) {
            var message = message
            message.linkPreview = message.linkPreview?.keepingFinished(messages[index].linkPreview)
            messages[index] = message
            return
        }
        if hasNewer || !loaded {
            // A lista ainda não vai até aqui: um buraco no meio passaria despercebido.
            late.removeAll { $0.id == message.id }
            late = (late + [message]).suffix(200)
            return
        }
        // Mensagens chegam quase sempre em ordem: procura de trás para a frente.
        let index = messages.lastIndex { $0.sequence < message.sequence }.map { $0 + 1 } ?? 0
        if index == 0, hasMore, !messages.isEmpty { return } // mais antiga que o histórico carregado
        messages.insert(message, at: index)
        if follow { followTick += 1 }
    }

    func remove(_ messageId: String) {
        late.removeAll { $0.id == messageId }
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
