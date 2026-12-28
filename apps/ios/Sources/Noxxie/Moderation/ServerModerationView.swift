import NoxxieKit
import SwiftUI

/// Moderação do servidor: o filtro de palavras e os castigos, para quem tem as permissões.
struct ServerModerationView: View {
    let server: Server

    enum Page: Hashable { case filter, timeouts }

    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var page: Page?

    var body: some View {
        let moderation = app.moderation
        let pages: [(Page, String)] = (moderation.canManageFilter(serverId: server.id) ? [(.filter, "Filtro")] : [])
            + (moderation.canTimeout(serverId: server.id) ? [(.timeouts, "Castigos")] : [])
        let shown = pages.first { $0.0 == page }?.0 ?? pages.first?.0
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LargeTitle(title: "Moderação")
                if pages.count > 1, let shown {
                    SettingsSegments(options: pages, selection: Binding(get: { shown }, set: { page = $0 }))
                        .padding(.vertical, 8)
                }
                // As duas ficam montadas: trocar de aba não perde o que falta salvar.
                if moderation.canManageFilter(serverId: server.id) {
                    FilterSection(server: server, visible: shown == .filter)
                }
                if shown == .timeouts { TimeoutsSection(server: server) }
                // Perdeu as permissões com a tela aberta.
                if pages.isEmpty { EmptyNote(text: "Você não tem permissão para moderar este servidor.") }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .withCallBar()
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                GlassNavBar { GlassBackButton() } center: { GlassNavTitle(title: server.name) { EmptyView() } } trailing: { EmptyView() }
                ConnectionBanner()
            }
        }
        .glassScreen()
        .task { await app.moderation.load(serverId: server.id) }
    }
}

/// Um cartão com um botão no fim de cada linha.
private struct ModerationCard<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: 26, style: .continuous))
    }
}

/// Cargos como etiquetas que ligam e desligam.
private struct RoleToggles: View {
    let roles: [Role]
    let isOn: (Role) -> Bool
    let enabled: (Role) -> Bool
    let toggle: (Role) -> Void

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(roles) { role in
                let on = isOn(role)
                Button { toggle(role) } label: {
                    HStack(spacing: 6) {
                        Circle().fill(role.color.map { Color(hex: $0) } ?? Theme.inkSubtle).frame(width: 8, height: 8)
                        Text(role.name).lineLimit(1)
                        if on { Image(systemName: "checkmark").font(.caption2.bold()).accessibilityHidden(true) }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(on ? Theme.brand : Theme.inkMuted)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 40)
                    .background(on ? Theme.brandSoft : Theme.fill, in: Capsule())
                    .overlay { Capsule().strokeBorder(on ? Theme.brand : .clear) }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!enabled(role))
                .opacity(enabled(role) ? 1 : 0.55)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// Itens em linha que quebram para a próxima.
private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, point) in arrange(subviews, width: bounds.width).points.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
                                  proposal: ProposedViewSize(width: min(bounds.width, subviews[index].sizeThatFits(.unspecified).width), height: nil))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (points: [CGPoint], width: CGFloat, height: CGFloat) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let taken = min(size.width, width)
            if x > 0, x + taken > width {
                x = 0
                y += line + spacing
                line = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += taken + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return (points, widest, y + line)
    }
}

// MARK: - Filtro

/// Nada muda no servidor até salvar.
private struct FilterSection: View {
    let server: Server
    let visible: Bool

    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var saved: ServerFilter?
    @State private var draft = ServerFilter()
    @State private var error: String?
    @State private var busy = false
    @State private var done = false

    var body: some View {
        Group {
            if visible {
                VStack(alignment: .leading, spacing: 0) {
                    Text(String(format: settingsString("Mensagens com estas palavras ou links não são enviadas em %@. Vale para mensagens novas e para edições. O filtro geral do Noxxie continua valendo por cima deste.", locale: locale), server.name))
                        .font(.subheadline)
                        .foregroundStyle(Theme.inkMuted)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 8)
                    if let saved {
                        lists(saved)
                    } else if let error {
                        GroupFooter(text: error, color: Theme.dangerText)
                        GlassCapsuleButton(title: "Tentar de novo") { Task { await load() } }.padding(.top, 12)
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                    }
                }
            }
        }
        .task { if saved == nil { await load() } }
        .onChange(of: draft) { if saved.map({ !draft.matches($0) }) == true { done = false } }
    }

    @ViewBuilder
    private func lists(_ saved: ServerFilter) -> some View {
        ModerationCard {
            Toggle(isOn: $draft.enabled) { SettingsText("Filtro ligado").font(.body.weight(.semibold)) }.tint(Theme.brand)
            if !draft.enabled {
                SettingsText("O filtro está desligado. As listas ficam guardadas para quando você ligar de novo.")
                    .font(.footnote)
                    .foregroundStyle(Theme.warningText)
            }
        }
        TermList(title: "Palavras bloqueadas", placeholder: "Digite uma palavra",
                 help: "Pega a palavra inteira, sem diferenciar maiúsculas e acentos: \"otário\" também barra \"OTARIO\".",
                 invalid: "Use pelo menos 2 letras.", keyboard: .default, parse: FilterInput.word, same: FilterInput.same, terms: $draft.words)
        TermList(title: "Links bloqueados", placeholder: "site.com", help: "Bloqueia qualquer link desse site, com ou sem https e www.",
                 invalid: "Digite um endereço como site.com.", keyboard: .URL, parse: FilterInput.site, same: { $0 == $1 }, terms: $draft.links)
        GroupHeader("Quem e onde fica de fora")
        ModerationCard {
            SettingsText("Mensagens destes cargos e destes canais não passam pelo filtro do servidor.")
                .font(.footnote)
                .foregroundStyle(Theme.inkSubtle)
            let roles = app.moderation.servers[server.id]?.roles.filter { !$0.everyone } ?? []
            if roles.isEmpty {
                SettingsText("O servidor ainda não tem cargos.").font(.footnote).foregroundStyle(Theme.inkSubtle)
            } else {
                RoleToggles(roles: roles, isOn: { draft.roles.contains($0.id) }, enabled: { _ in true }) { role in
                    draft.roles = toggled(role.id, in: draft.roles)
                }
            }
            ForEach(app.channels[server.id] ?? []) { channel in
                Toggle(isOn: Binding(get: { draft.channels.contains(channel.id) }, set: { _ in draft.channels = toggled(channel.id, in: draft.channels) })) {
                    Label(channel.name, systemImage: channel.isPrivate == true ? "lock" : channel.type == .voice ? "speaker.wave.2" : "number")
                        .lineLimit(1)
                }
                .tint(Theme.brand)
            }
        }
        FilterTest(serverId: server.id, filter: draft)
        if let error { GroupFooter(text: error, color: Theme.dangerText) }
        if done { GroupFooter(text: "Filtro salvo. Vale para mensagens novas e editadas a partir de agora.", color: Theme.successText) }
        let changed = !draft.matches(saved)
        FilledButton(title: "Salvar alterações", enabled: changed, busy: busy) { Task { await save() } }
            .padding(.top, 24)
        if changed {
            Button { draft = saved } label: {
                SettingsText("Descartar").font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.inkMuted)
            .disabled(busy)
        }
    }

    private func toggled(_ id: String, in list: [String]) -> [String] {
        list.contains(id) ? list.filter { $0 != id } : list + [id]
    }

    private func load() async {
        error = nil
        if app.channels[server.id] == nil { await app.loadChannels(serverId: server.id) }
        do {
            let filter = try await app.api.serverFilter(serverId: server.id)
            draft = filter
            saved = filter
        } catch APIError.unauthorized {
            await app.endSession()
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func save() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            let filter = try await app.api.saveServerFilter(serverId: server.id, draft)
            draft = filter
            saved = filter
            done = true
        } catch APIError.unauthorized {
            await app.endSession()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct TermList: View {
    let title: String
    let placeholder: String
    let help: String
    let invalid: String
    let keyboard: UIKeyboardType
    let parse: (String) -> String?
    let same: (String, String) -> Bool
    @Binding var terms: [String]

    @Environment(\.locale) private var locale
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        GroupHeader(title: title) {
            Spacer()
            Text(verbatim: "\(terms.count)").foregroundStyle(Theme.inkSubtle)
        }
        ModerationCard {
            HStack(spacing: 8) {
                TextField(settingsString(placeholder, locale: locale), text: $text)
                    .keyboardType(keyboard)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(add)
                    .onChange(of: text) { error = nil }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Theme.fill, in: .rect(cornerRadius: 14, style: .continuous))
                    .accessibilityLabel(Text(settingsString(title, locale: locale)))
                GlassCapsuleButton(title: "Adicionar", height: 44, action: add)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text(error ?? settingsString(help, locale: locale))
                .font(.footnote)
                .foregroundStyle(error == nil ? Theme.inkSubtle : Theme.dangerText)
            if !terms.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(terms, id: \.self) { term in
                        Button { terms.removeAll { $0 == term } } label: {
                            HStack(spacing: 6) {
                                Text(term).lineLimit(1)
                                Image(systemName: "xmark").font(.caption2.bold()).foregroundStyle(Theme.inkSubtle)
                            }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 38)
                            .background(Theme.fill, in: Capsule())
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(String(format: settingsString("Remover %@", locale: locale), term)))
                    }
                }
            }
        }
    }

    private func add() {
        guard let term = parse(text) else {
            error = settingsString(invalid, locale: locale)
            return
        }
        if terms.contains(where: { same($0, term) }) {
            error = String(format: settingsString("\"%@\" já está na lista.", locale: locale), term)
        } else if terms.count >= FilterInput.listMax {
            error = String(format: settingsString("A lista já tem o máximo de %lld.", locale: locale), locale: locale, FilterInput.listMax)
        } else {
            terms.append(term)
            text = ""
        }
    }
}

/// Prova uma mensagem contra as listas da tela, salvas ou não.
private struct FilterTest: View {
    let serverId: String
    let filter: ServerFilter

    private struct Trial: Equatable {
        let content: String, enabled: Bool, words: [String], links: [String]
    }

    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var content = ""
    @State private var matches: [FilterMatch]?
    @State private var error: String?

    var body: some View {
        let typed = !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        GroupHeader("Testar uma mensagem")
        ModerationCard {
            TextField(settingsString("Escreva como se fosse mandar no chat", locale: locale), text: $content, axis: .vertical)
                .lineLimit(1...4)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(Theme.fill, in: .rect(cornerRadius: 14, style: .continuous))
            if typed, !filter.enabled {
                result("Passa: o filtro está desligado.", Theme.successText)
            } else if let error {
                result(error, Theme.dangerText)
            } else if let matches {
                if matches.isEmpty {
                    result("Passa no filtro.", Theme.successText)
                } else {
                    result(String(format: settingsString(matches.count == 1 ? "Seria recusada: %@ está na lista." : "Seria recusada: %@ estão na lista.", locale: locale),
                                  matches.map { "\"\($0.term)\"" }.joined(separator: ", ")), Theme.dangerText)
                }
            }
        }
        .task(id: Trial(content: content, enabled: filter.enabled, words: filter.words, links: filter.links)) { await test(typed) }
    }

    private func result(_ text: String, _ color: Color) -> some View {
        SettingsText(text).font(.footnote.weight(.semibold)).foregroundStyle(color)
    }

    private func test(_ typed: Bool) async {
        matches = nil
        error = nil
        guard typed, filter.enabled else { return }
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        do {
            let found = try await app.api.testServerFilter(serverId: serverId, content: String(content.prefix(4000)), words: filter.words, links: filter.links)
            if !Task.isCancelled { matches = found }
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

// MARK: - Castigos

private struct TimeoutsSection: View {
    let server: Server

    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var busy: String?

    var body: some View {
        let moderation = app.moderation
        SettingsText("Quem está de castigo pode ler, mas não manda mensagens, não reage e não entra nas salas de voz até o fim do prazo. Para dar um castigo, abra o perfil da pessoa no chat.")
            .font(.subheadline)
            .foregroundStyle(Theme.inkMuted)
            .padding(.horizontal, 4)
            .padding(.vertical, 8)
        if let list = moderation.servers[server.id]?.timeouts {
            let active = moderation.activeTimeouts(serverId: server.id)
            GroupHeader(title: "Agora") {
                Spacer()
                if !active.isEmpty {
                    Text(String(format: settingsString("%lld de castigo", locale: locale), locale: locale, active.count)).foregroundStyle(Theme.inkSubtle)
                }
            }
            if active.isEmpty {
                ModerationCard { SettingsText("Ninguém está de castigo agora.").foregroundStyle(Theme.inkSubtle) }
            } else {
                CardList(data: active, separatorInset: 68) { row($0, active: true) }
            }
            GroupHeader("Histórico")
            if list.history.isEmpty {
                ModerationCard { SettingsText("Nenhum castigo terminou ainda.").foregroundStyle(Theme.inkSubtle) }
            } else {
                CardList(data: list.history, separatorInset: 68) { row($0, active: false) }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
        }
        GroupHeader("Quem pode dar castigo")
        ModerationCard {
            SettingsText("Cargos com a permissão Dar castigo. Só vale para quem tem cargo abaixo de quem aplica; o dono sempre pode.")
                .font(.footnote)
                .foregroundStyle(Theme.inkSubtle)
            let roles = moderation.servers[server.id]?.roles.filter { !$0.everyone } ?? []
            if roles.isEmpty {
                SettingsText("O servidor ainda não tem cargos.").font(.footnote).foregroundStyle(Theme.inkSubtle)
            } else {
                RoleToggles(roles: roles, isOn: { $0.permissions.contains(.timeoutMembers) },
                            enabled: { busy == nil && moderation.myAccess(serverId: server.id)?.canToggleTimeouts(of: $0) == true }) { role in
                    run(role.id) { await moderation.toggleTimeouts(of: role, serverId: server.id) }
                }
            }
        }
    }

    private func row(_ item: ServerTimeout, active: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            AvatarView(user: item.user, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.user.name).font(.callout.weight(.semibold)).lineLimit(1)
                Group {
                    if active {
                        Text(String(format: settingsString("Termina %@ · faltam %@", locale: locale), TimeoutText.when(item.expiresAt, locale: locale),
                                    TimeoutText.left(item.expiresAt, now: app.moderation.now, locale: locale)))
                            .foregroundStyle(Theme.warningText)
                    }
                    Text(String(format: settingsString("%@ · %@ · por %@", locale: locale), item.reason,
                                TimeoutText.duration(item.durationSeconds, locale: locale), name(item.by)))
                    if !active {
                        Text(item.createdAt.formatted(.dateTime.day().month().year().locale(locale)) + " · "
                             + (item.endedAt == nil ? settingsString("Terminou no prazo", locale: locale)
                                : String(format: settingsString("Encerrado antes por %@", locale: locale), name(item.endedBy))))
                    }
                }
                .font(.footnote)
                .foregroundStyle(Theme.inkSubtle)
                if active {
                    Button { run(item.id) { await app.moderation.end(item.user, serverId: server.id) } } label: {
                        if busy == item.id { ProgressView().frame(minHeight: 44) } else { SettingsPill(title: "Encerrar agora") }
                    }
                    .buttonStyle(.plain)
                    .disabled(busy != nil || !canEnd(item))
                    .opacity(canEnd(item) ? 1 : 0.5)
                    .accessibilityLabel(Text(String(format: settingsString("Encerrar agora o castigo de %@", locale: locale), item.user.name)))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    /// Quem saiu do servidor não está mais na hierarquia: a API decide.
    private func canEnd(_ item: ServerTimeout) -> Bool {
        guard let mine = app.moderation.myAccess(serverId: server.id) else { return false }
        return app.moderation.access(item.user.id, serverId: server.id).map(mine.outranks) ?? true
    }

    private func name(_ user: User?) -> String { user?.name ?? settingsString("conta excluída", locale: locale) }

    private func run(_ id: String, _ work: @escaping @MainActor () async -> Void) {
        busy = id
        Task {
            await work()
            busy = nil
        }
    }
}
