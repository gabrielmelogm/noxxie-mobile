import NoxxieKit
import SwiftUI
import UIKit

// Folhas de vidro (referência: PhoneJoinServer, PhoneAddFriend e PhoneInvite
// em "Noxxie — telas do app").

/// Moldura das folhas: fechar à esquerda, título no meio e o conteúdo rolando.
struct GlassSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0, content: content)
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            GlassNavBar {
                GlassIconButton(symbol: "xmark", label: "Fechar") { dismiss() }
            } center: {
                Text(settingsString(title, locale: locale))
                    .font(.headline)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
            } trailing: {
                Color.clear.frame(width: 44, height: 44)
            }
            .padding(.top, 12)
        }
        .background(Theme.sunken.ignoresSafeArea())
        .foregroundStyle(.white)
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.sunken)
    }
}

/// Botão largo da marca (`.btn-fill.glass-tint`); apagado quando não dá.
struct FilledButton: View {
    @Environment(\.locale) private var locale
    let title: String
    var symbol: String?
    var enabled = true
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy {
                    ProgressView().tint(Theme.onBrand)
                } else if let symbol {
                    Image(systemName: symbol)
                }
                Text(settingsString(title, locale: locale))
            }
            .font(.system(size: 17, weight: .semibold))
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modifier(FilledStyle(enabled: enabled))
        .disabled(!enabled || busy)
    }
}

private struct FilledStyle: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled {
            content.brandGlass(in: Capsule())
        } else {
            content.foregroundStyle(Theme.inkSubtle).glass(in: Capsule(), interactive: false)
        }
    }
}

/// Texto pequeno abaixo de um grupo (`.gfoot`).
struct GroupFooter: View {
    @Environment(\.locale) private var locale
    let text: String
    var color: Color = Theme.inkSubtle

    var body: some View {
        Text(settingsString(text, locale: locale))
            .font(.footnote)
            .foregroundStyle(color)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Linha de um cartão com um campo de texto.
struct CardField: View {
    @Environment(\.locale) private var locale
    var symbol: String?
    var prefix: String?
    let placeholder: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    var submit: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            if let symbol {
                Image(systemName: symbol).foregroundStyle(Theme.inkSubtle).accessibilityHidden(true)
            }
            if let prefix {
                Text(prefix).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.inkSubtle)
            }
            TextField(settingsString(placeholder, locale: locale), text: $text)
                .keyboardType(keyboard)
                .textInputAutocapitalization(keyboard == .URL ? .never : .sentences)
                .autocorrectionDisabled(keyboard == .URL)
                .submitLabel(.done)
                .onSubmit { submit?() }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.inkSubtle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(settingsString("Limpar", locale: locale)))
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .background(Theme.card, in: .rect(cornerRadius: 26, style: .continuous))
    }
}

// MARK: - Adicionar servidor

/// Entrar num servidor com um convite, ou criar um.
struct AddServerSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    /// O servidor em que a pessoa entrou ou que criou, para abrir.
    let onServer: (Server) -> Void

    enum Mode: Hashable { case join, create }
    enum Lookup: Equatable { case idle, loading, found(Invite), failed(String) }

    @State private var mode: Mode = .join
    @State private var link = ""
    @State private var lookup: Lookup = .idle
    @State private var name = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        GlassSheet(title: "Adicionar servidor") {
            SettingsSegments(options: [(.join, "Entrar com convite"), (.create, "Criar servidor")], selection: $mode)
                .padding(.top, 4)
            if mode == .join { join } else { create }
            if let error {
                GroupFooter(text: error, color: Theme.dangerText)
            }
        }
        .onChange(of: mode) { error = nil }
        .task(id: InviteCode.parse(link)) { await preview() }
        .onAppear {
            // Um link de convite copiado já entra preenchido.
            if link.isEmpty, let copied = UIPasteboard.general.string, InviteCode.parse(copied) != nil { link = copied }
        }
    }

    @ViewBuilder
    private var join: some View {
        GroupHeader("Link ou código de convite")
        CardField(symbol: "link", placeholder: "app.noxxie.io/?invite=… ou código", text: $link, keyboard: .URL)
        switch lookup {
        case .idle:
            GroupFooter(text: link.isEmpty || InviteCode.parse(link) != nil
                        ? "Cole o link que te mandaram ou só o código dele."
                        : "Esse texto não parece um convite do noxxie.",
                        color: link.isEmpty || InviteCode.parse(link) != nil ? Theme.inkSubtle : Theme.warningText)
        case .loading:
            ProgressView().frame(maxWidth: .infinity).padding(.top, 24)
        case .failed(let message):
            GroupFooter(text: message, color: Theme.warningText)
        case .found(let invite):
            if let server = invite.server {
                GroupHeader("Convite encontrado")
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 14) {
                        ServerIcon(server: server, size: 56, highlighted: true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(server.name).font(.title3.bold()).lineLimit(2)
                            Text(InviteText.summary(invite, locale: locale))
                                .font(.footnote).foregroundStyle(Theme.inkSubtle)
                        }
                    }
                    let member = app.servers.contains { $0.id == server.id }
                    FilledButton(title: member ? "Abrir servidor" : "Entrar no servidor", busy: busy) {
                        if member { finish(server) } else { Task { await accept(invite) } }
                    }
                }
                .padding(16)
                .background(Theme.card, in: .rect(cornerRadius: 26, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private var create: some View {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        HStack {
            Spacer()
            Text(trimmed.isEmpty ? "?" : User(id: "", name: trimmed).initials)
                .font(.system(size: 28, weight: .heavy))
                .foregroundStyle(Theme.onBrand)
                .frame(width: 84, height: 84)
                .background(Theme.brand, in: .rect(cornerRadius: 26, style: .continuous))
                .accessibilityHidden(true)
            Spacer()
        }
        .padding(.top, 24)
        GroupHeader("Nome do servidor")
        CardField(placeholder: "Ex.: Time de produto", text: $name) {
            if !trimmed.isEmpty { Task { await createServer(trimmed) } }
        }
        GroupFooter(text: "Você pode trocar o nome e criar canais depois, no app do computador.")
        FilledButton(title: trimmed.isEmpty ? "Dê um nome para criar" : "Criar servidor",
                     enabled: !trimmed.isEmpty && trimmed.count <= 100, busy: busy) {
            Task { await createServer(trimmed) }
        }
        .padding(.top, 24)
    }

    private func preview() async {
        error = nil
        guard let code = InviteCode.parse(link) else {
            lookup = .idle
            return
        }
        lookup = .loading
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        do {
            lookup = .found(try await app.api.previewInvite(code: code))
        } catch APIError.server(let status, let message) {
            lookup = .failed(status == 404 ? settingsString("Esse convite não existe. Peça um link novo para quem te convidou.", locale: locale) : message)
        } catch is CancellationError {
        } catch {
            lookup = .failed(error.localizedDescription)
        }
    }

    private func accept(_ invite: Invite) async {
        busy = true
        defer { busy = false }
        do {
            let server = try await app.api.joinInvite(code: invite.code)
            await app.reload()
            finish(server)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func createServer(_ name: String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let invite = try await app.api.createServer(name: name)
            await app.reload()
            if let server = invite.server { finish(server) } else { dismiss() }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func finish(_ server: Server) {
        let opened = app.servers.first { $0.id == server.id } ?? server
        dismiss()
        onServer(opened)
    }
}

/// Validade e usos de um convite, em uma frase.
enum InviteText {
    static func summary(_ invite: Invite, locale: Locale) -> String {
        let expiry: String
        if let date = invite.expiresAt {
            expiry = String(format: settingsString("Expira %@", locale: locale),
                            date.formatted(.relative(presentation: .named).locale(locale)))
        } else {
            expiry = settingsString("Não expira", locale: locale)
        }
        let uses: String
        switch invite.usesLeft {
        case nil: uses = settingsString("sem limite de usos", locale: locale)
        case 1: uses = settingsString("vale para mais 1 pessoa", locale: locale)
        case let left?: uses = String(format: settingsString("vale para mais %lld pessoas", locale: locale), locale: locale, left)
        }
        return "\(expiry), \(uses)."
    }
}

// MARK: - Adicionar amigo

/// Busca pessoas dos seus servidores pelo nome e manda o pedido.
struct AddFriendSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    @State private var query = ""
    @State private var people: [User] = []
    @State private var searching = false
    @State private var sending: String?
    @State private var error: String?
    /// Gente dos seus servidores que ainda não é amiga, com os servidores em comum.
    @State private var suggestions: [(member: ServerMember, servers: [Server])] = []

    var body: some View {
        GlassSheet(title: "Adicionar amigo") {
            SettingsText("Busque pelo nome alguém que está num servidor com você.")
                .font(.subheadline)
                .foregroundStyle(Theme.inkMuted)
                .padding(.horizontal, 4)
                .padding(.bottom, 12)
            PillSearchField(placeholder: "Nome da pessoa", text: $query)
            if let error {
                GroupFooter(text: error, color: Theme.dangerText)
            }
            let trimmed = query.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                GroupFooter(text: "A pessoa recebe o pedido e escolhe se aceita.")
                let shown = suggestions.filter { !known($0.member.user.id) }
                if !shown.isEmpty {
                    GroupHeader("Talvez você conheça")
                    CardList(data: shown.map(\.member), separatorInset: 72) { member in
                        let servers = shown.first { $0.member.id == member.id }?.servers ?? []
                        HStack(spacing: 12) {
                            AvatarView(user: member.user, size: 44, status: member.status)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(member.user.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                                Text(servers.count == 1
                                     ? String(format: settingsString("%@ em comum", locale: locale), servers[0].name)
                                     : String(format: settingsString("%lld servidores em comum", locale: locale), locale: locale, servers.count))
                                    .font(.footnote).foregroundStyle(Theme.inkSubtle).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            action(for: member.user)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .frame(minHeight: 68)
                    }
                    GroupFooter(text: "Pessoas dos seus servidores que ainda não são suas amigas.")
                }
            } else if searching && people.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 24)
            } else if people.isEmpty {
                EmptyNote(text: "Ninguém dos seus servidores com esse nome.")
            } else {
                GroupHeader("Pessoas dos seus servidores")
                CardList(data: people, separatorInset: 72) { person in
                    HStack(spacing: 12) {
                        AvatarView(user: person, size: 44, status: status(of: person))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(person.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                            if let pronouns = person.pronouns, !pronouns.isEmpty {
                                Text(pronouns).font(.footnote).foregroundStyle(Theme.inkSubtle).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        action(for: person)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(minHeight: 68)
                }
            }
        }
        .task(id: query) { await search() }
        .task { await suggest() }
    }

    private func known(_ id: String) -> Bool {
        id == app.me?.id
            || app.friends.friends.contains { $0.user.id == id }
            || app.friends.incoming.contains { $0.user.id == id }
            || app.friends.outgoing.contains { $0.user.id == id }
    }

    /// Lê os membros de alguns servidores e fica com quem aparece em mais deles.
    private func suggest() async {
        let servers = Array(app.servers.prefix(6))
        let api = app.api
        var seen: [String: (member: ServerMember, servers: [Server])] = [:]
        await withTaskGroup(of: (Server, [ServerMember]).self) { group in
            for server in servers {
                group.addTask { (server, (try? await api.members(serverId: server.id)) ?? []) }
            }
            for await (server, members) in group {
                for member in members where !known(member.user.id) {
                    seen[member.user.id, default: (member, [])].servers.append(server)
                }
            }
        }
        suggestions = Array(seen.values.sorted { ($0.servers.count, $1.member.user.name) > ($1.servers.count, $0.member.user.name) }.prefix(5))
    }

    @ViewBuilder
    private func action(for person: User) -> some View {
        if app.friends.friends.contains(where: { $0.user.id == person.id }) {
            SettingsText("Amigos").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkSubtle)
        } else if app.friends.outgoing.contains(where: { $0.user.id == person.id }) {
            SettingsText("Enviado").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkSubtle)
        } else {
            let incoming = app.friends.incoming.contains { $0.user.id == person.id }
            GlassCapsuleButton(title: incoming ? "Aceitar" : "Adicionar", tinted: true) {
                Task { await add(person) }
            }
            .disabled(sending != nil)
            .opacity(sending == person.id ? 0.5 : 1)
        }
    }

    private func status(of person: User) -> PresenceStatus? {
        app.friends.friends.first { $0.user.id == person.id }?.status
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else {
            people = []
            return
        }
        searching = true
        defer { searching = false }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        do {
            let found = try await app.api.searchPeople(String(q.prefix(100)))
            guard !Task.isCancelled else { return }
            people = found.filter { $0.id != app.me?.id }
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func add(_ person: User) async {
        sending = person.id
        defer { sending = nil }
        do {
            _ = try await app.api.requestFriend(userId: person.id)
            error = nil
            await app.reloadFriends()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Convidar

/// O link de convite de um servidor, a validade dele e os amigos para chamar.
struct InviteSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    let server: Server

    @State private var invite: Invite?
    @State private var lifetime: InviteLifetime = .month
    @State private var maxUses = 0
    @State private var loading = true
    @State private var copied = false
    @State private var error: String?
    @State private var members: Set<String> = []
    @State private var query = ""
    @State private var invited: Set<String> = []
    @State private var sending: String?

    var body: some View {
        GlassSheet(title: String(format: settingsString("Convidar para %@", locale: locale), server.name)) {
            SettingsText("Mande o link para quem você quer trazer para o servidor.")
                .font(.subheadline)
                .foregroundStyle(Theme.inkMuted)
                .padding(.horizontal, 4)
                .padding(.bottom, 12)
            linkCard
            if let error {
                GroupFooter(text: error, color: Theme.dangerText)
            }
            GroupHeader("Configurar link")
            VStack(spacing: 0) {
                pickerRow("Expira em", selection: $lifetime, options: [
                    (.hour, "1 hora"), (.day, "1 dia"), (.week, "7 dias"), (.month, "30 dias"), (.never, "Nunca"),
                ])
                Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 16)
                pickerRow("Limite de usos", selection: $maxUses, options: [
                    (0, "Sem limite"), (1, "1 uso"), (10, "10 usos"), (50, "50 usos"), (100, "100 usos"),
                ])
            }
            .background(Theme.card, in: .rect(cornerRadius: 26, style: .continuous))
            GroupFooter(text: "Mudar a validade ou o limite gera um link novo; os antigos continuam valendo.")
            friends
        }
        .task {
            async let link: Void = load { try await app.api.shareInvite(serverId: server.id) }
            async let people = app.attempt { try await app.api.members(serverId: server.id) }
            await link
            members = Set((await people ?? []).map(\.user.id))
        }
        .onChange(of: lifetime) { regenerate() }
        .onChange(of: maxUses) { regenerate() }
    }

    private var linkCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Group {
                    if let invite {
                        Text(Self.display(invite.url)).lineLimit(1).truncationMode(.middle)
                    } else if loading {
                        ProgressView()
                    } else {
                        SettingsText("Sem link").foregroundStyle(Theme.inkSubtle)
                    }
                }
                .font(.system(size: 17, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                GlassCapsuleButton(title: copied ? "Copiado" : "Copiar", height: 40) {
                    guard let invite else { return }
                    UIPasteboard.general.string = invite.url
                    copied = true
                }
                .disabled(invite == nil)
            }
            .padding(.leading, 14)
            .padding(.trailing, 4)
            .frame(minHeight: 48)
            .background(Theme.fill, in: .rect(cornerRadius: 16, style: .continuous))
            if let invite, let url = URL(string: invite.url) {
                ShareLink(item: url, message: Text(String(format: settingsString("Entra no %@ comigo no noxxie", locale: locale), server.name))) {
                    Label(settingsString("Compartilhar link", locale: locale), systemImage: "square.and.arrow.up")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .brandGlass(in: Capsule())
                Text(InviteText.summary(invite, locale: locale))
                    .font(.footnote)
                    .foregroundStyle(Theme.inkSubtle)
            }
        }
        .padding(16)
        .background(Theme.card, in: .rect(cornerRadius: 26, style: .continuous))
    }

    private func pickerRow<Value: Hashable>(_ title: String, selection: Binding<Value>, options: [(Value, String)]) -> some View {
        HStack {
            SettingsText(title).font(.system(size: 17))
            Spacer()
            Picker(settingsString(title, locale: locale), selection: selection) {
                ForEach(options, id: \.0) { value, label in
                    Text(settingsString(label, locale: locale)).tag(value)
                }
            }
            .pickerStyle(.menu)
            .tint(Theme.inkSubtle)
            .disabled(loading)
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(minHeight: 52)
    }

    @ViewBuilder
    private var friends: some View {
        let available = app.friends.friends
            .filter { !members.contains($0.user.id) && searchMatches($0.user.name, query) }
            .sorted { $0.user.name.lowercased() < $1.user.name.lowercased() }
        GroupHeader("Convidar amigos")
        if app.friends.friends.isEmpty {
            GroupFooter(text: "Quando tiver amigos no noxxie, dá para convidar por aqui.")
        } else {
            PillSearchField(placeholder: "Buscar amigos", text: $query)
                .padding(.bottom, 10)
            if available.isEmpty {
                GroupFooter(text: query.isEmpty ? "Todos os seus amigos já estão no servidor." : "Nenhum amigo com esse nome.")
            } else {
                CardList(data: available, separatorInset: 68) { friend in
                    HStack(spacing: 12) {
                        AvatarView(user: friend.user, size: 40, status: friend.status)
                        Text(friend.user.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 8)
                        let done = invited.contains(friend.user.id)
                        GlassCapsuleButton(title: done ? "Convidado" : "Convidar", tinted: !done) {
                            Task { await send(to: friend.user) }
                        }
                        .disabled(done || invite == nil || sending != nil)
                        .opacity(sending == friend.user.id ? 0.5 : 1)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(minHeight: 64)
                }
                GroupFooter(text: "O convite chega como mensagem direta.")
            }
        }
    }

    /// O link sem o "https://", como aparece na tela.
    static func display(_ url: String) -> String {
        url.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
    }

    private func load(_ operation: @escaping @Sendable () async throws -> Invite) async {
        loading = true
        defer { loading = false }
        do {
            invite = try await operation()
            copied = false
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func regenerate() {
        let serverId = server.id, lifetime = lifetime, limit = maxUses == 0 ? nil : maxUses
        let api = app.api
        Task { await load { try await api.createInvite(serverId: serverId, expiresIn: lifetime, maxUses: limit) } }
    }

    /// Manda o link por mensagem direta, como o app do computador.
    private func send(to user: User) async {
        guard let invite else { return }
        sending = user.id
        defer { sending = nil }
        guard let conversation = await app.openConversation(with: user) else { return }
        let channelId = conversation.channel.id, url = invite.url
        if await app.attempt({ try await app.api.sendMessage(channelId: channelId, SendMessageBody(content: url)) }) != nil {
            invited.insert(user.id)
        }
    }
}
