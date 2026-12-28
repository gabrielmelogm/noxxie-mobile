import NoxxieKit
import SwiftUI

/// Rota da busca de mensagens na pilha de uma aba.
struct SearchRoute: Hashable {}

/// Busca de mensagens nos servidores e nas conversas diretas.
struct SearchView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    /// Abre a conversa na mesma pilha: voltar traz de novo os resultados.
    let open: (Channel) -> Void

    enum Filter: Hashable { case all, direct, servers }

    @State private var query = ""
    @State private var filter: Filter = .all
    /// O texto dos resultados na tela.
    @State private var searched = ""
    @State private var direct: [DirectMessageHit] = []
    @State private var messages: [MessageHit] = []
    @State private var directCursor: String?
    @State private var cursor: String?
    @State private var searching = false
    @State private var loadingMore = false
    @State private var error: String?
    @State private var opening = false
    @FocusState private var focused: Bool

    private var term: String { String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100)) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                filters
                if let error {
                    EmptyNote(text: error)
                } else if searched.isEmpty {
                    if searching { loading } else { EmptyNote(text: "Busque uma palavra nas suas conversas e nos seus servidores.") }
                } else {
                    results
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.immediately)
        .withCallBar()
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    PillSearchField(placeholder: "Buscar em tudo", text: $query).focused($focused)
                    Button { dismiss() } label: {
                        SettingsText("Cancelar")
                            .font(.system(size: 17))
                            .foregroundStyle(Theme.brand)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
                .background(Theme.sunken.ignoresSafeArea(edges: .top))
                ConnectionBanner()
            }
        }
        .glassScreen()
        .task(id: term) { await search() }
        .onAppear { if query.isEmpty { focused = true } }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("Tudo", .all)
                chip("Conversas diretas", .direct)
                chip("Servidores", .servers)
            }
            .padding(.vertical, 6)
        }
    }

    private func chip(_ title: String, _ value: Filter) -> some View {
        let on = filter == value
        return Button { filter = value } label: {
            SettingsText(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .foregroundStyle(on ? Theme.onBrand : .white)
                .background(on ? Theme.brand : Theme.fill, in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var loading: some View {
        ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
    }

    @ViewBuilder
    private var results: some View {
        let showsDirect = filter != .servers && !direct.isEmpty
        let showsServers = filter != .direct && !messages.isEmpty
        if showsDirect {
            GroupHeader("Conversas diretas")
            CardList(data: direct) { hit in
                row(title: hit.user.name, place: settingsString("Conversa direta", locale: locale), date: hit.createdAt,
                    author: hit.author, content: hit.content, mentions: hit.mentions) {
                    AvatarView(user: hit.user, size: 40)
                } action: {
                    show(hit)
                }
            }
            if directCursor != nil { more("Mais conversas diretas", direct: true) }
        }
        if showsServers {
            GroupHeader("Servidores")
            CardList(data: messages) { hit in
                row(title: "#\(hit.channelName)", place: hit.serverName, date: hit.createdAt,
                    author: hit.author, content: hit.content, mentions: hit.mentions) {
                    if let server = app.servers.first(where: { $0.id == hit.serverId }) {
                        ServerIcon(server: server, size: 40)
                    } else {
                        Image(systemName: "text.bubble").frame(width: 40, height: 40).foregroundStyle(Theme.inkSubtle)
                    }
                } action: {
                    show(hit)
                }
            }
            if cursor != nil { more("Mais mensagens dos servidores", direct: false) }
        }
        if !showsDirect, !showsServers {
            EmptyNote(text: "Nada encontrado para essa busca.")
        }
        if filter != .servers {
            SettingsText("Conversas diretas aparecem só para quem participa delas.")
                .font(.footnote)
                .foregroundStyle(Theme.inkSubtle)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, 20)
        }
    }

    private func row(title: String, place: String, date: Date, author: User, content: String, mentions: [User]?,
                     @ViewBuilder icon: () -> some View, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                icon()
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(ShortTime.format(date, locale: locale)).font(.footnote).foregroundStyle(Theme.inkSubtle)
                    }
                    Text(place).font(.footnote).foregroundStyle(Theme.inkSubtle).lineLimit(1)
                    excerpt(author: author, content: Mentions.render(content, mentions: mentions ?? []))
                        .font(.subheadline)
                        .foregroundStyle(Theme.inkMuted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(CardRowStyle())
        .disabled(opening)
    }

    /// "Ana: o trecho", com o termo da busca marcado.
    private func excerpt(author: User, content: String) -> Text {
        let name = author.id == app.me?.id ? settingsString("Você", locale: locale) : author.name.firstWord
        return SearchExcerpt.pieces(content, query: searched).reduce(Text(verbatim: "\(name): ")) { text, piece in
            text + (piece.match
                ? Text(verbatim: piece.text).bold().foregroundColor(Theme.brand)
                : Text(verbatim: piece.text))
        }
    }

    private func more(_ title: String, direct: Bool) -> some View {
        Button { Task { await loadMore(direct: direct) } } label: {
            Group {
                if loadingMore { ProgressView() } else { SettingsText(title).font(.subheadline.weight(.semibold)) }
            }
            .foregroundStyle(Theme.brand)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(loadingMore)
    }

    // MARK: - Dados

    private func search() async {
        let term = term
        // Voltou da conversa: os resultados continuam na tela.
        guard term != searched || error != nil else { return }
        guard !term.isEmpty else {
            clear()
            return
        }
        searching = true
        defer { if !Task.isCancelled { searching = false } }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        do {
            let found = try await app.api.search(term)
            guard !Task.isCancelled else { return }
            direct = found.directMessages
            directCursor = found.nextDirectCursor
            messages = found.messages
            cursor = found.nextCursor
            searched = term
            error = nil
        } catch {
            await fail(error)
        }
    }

    private func clear() {
        direct = []
        messages = []
        directCursor = nil
        cursor = nil
        searched = ""
        searching = false
        error = nil
    }

    private func loadMore(direct wantsDirect: Bool) async {
        guard !loadingMore, let page = wantsDirect ? directCursor : cursor else { return }
        let term = searched
        loadingMore = true
        defer { loadingMore = false }
        guard let found = await app.attempt({
            try await app.api.search(term, before: wantsDirect ? nil : page, beforeDirect: wantsDirect ? page : nil)
        }), term == searched else { return }
        if wantsDirect {
            let known = Set(direct.map(\.id))
            direct += found.directMessages.filter { !known.contains($0.id) }
            directCursor = found.nextDirectCursor
        } else {
            let known = Set(messages.map(\.id))
            messages += found.messages.filter { !known.contains($0.id) }
            cursor = found.nextCursor
        }
    }

    private func fail(_ failure: Error) async {
        guard !Task.isCancelled, !(failure is CancellationError) else { return }
        if case APIError.unauthorized = failure { return await app.endSession() }
        clear()
        error = failure.localizedDescription
    }

    private func show(_ hit: DirectMessageHit) {
        let channel = app.conversations.first { $0.channel.id == hit.channelId }?.channel
            ?? Channel(id: hit.channelId, serverId: nil, name: hit.user.name, type: .dm)
        app.prepare(channel, focus: hit.id)
        open(channel)
    }

    private func show(_ hit: MessageHit) {
        guard !opening else { return }
        opening = true
        Task {
            let channel = await app.channel(id: hit.channelId, serverId: hit.serverId, name: hit.channelName)
            app.prepare(channel, focus: hit.id)
            open(channel)
            opening = false
        }
    }
}
