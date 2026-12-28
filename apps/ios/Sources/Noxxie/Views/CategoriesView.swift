import NoxxieKit
import SwiftUI

// Categorias na tela de canais: a lista por grupos, a ordem e as folhas de
// criar, editar e excluir (referência: PhoneCategories em "Noxxie — telas do app").

/// Os canais nos grupos das categorias, na mesma ordem do computador.
struct CategoryList: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    let layout: ChannelLayout
    /// Quem gerencia os canais vê como encher uma categoria vazia.
    let manages: Bool

    var body: some View {
        ForEach(layout.groups) { group in
            if let category = group.category {
                header(category, channels: group.channels)
                if !category.collapsed {
                    if group.channels.isEmpty {
                        GroupFooter(text: manages ? "Sem canais. Em Editar ordem, arraste um canal para cá." : "Sem canais.")
                    }
                    channels(group.channels)
                }
            } else if !group.channels.isEmpty {
                channels(group.channels).padding(.top, 20)
            }
        }
    }

    private func header(_ category: ChannelCategory, channels: [Channel]) -> some View {
        let unread = channels.contains { $0.mute == nil && app.unreadCount(channelId: $0.id) > 0 }
        return Button { withAnimation(.snappy) { app.setCollapsed(category, !category.collapsed) } } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .rotationEffect(.degrees(category.collapsed ? -90 : 0))
                Text(category.name).lineLimit(1)
                if category.isPrivate { Image(systemName: "lock.fill").font(.caption) }
                if category.collapsed {
                    Text(CategoryText.channels(channels.count, locale: locale)).font(.footnote).foregroundStyle(Theme.inkSubtle)
                    if unread { Circle().fill(.white).frame(width: 8, height: 8) }
                }
                Spacer(minLength: 0)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.inkMuted)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label(category, count: channels.count, unread: unread)))
        .accessibilityValue(Text(settingsString(category.collapsed ? "Recolhida" : "Expandida", locale: locale)))
        .accessibilityAddTraits([.isButton, .isHeader])
    }

    private func label(_ category: ChannelCategory, count: Int, unread: Bool) -> String {
        var parts = [category.name, CategoryText.channels(count, locale: locale)]
        if category.isPrivate { parts.append(settingsString("Categoria privada", locale: locale)) }
        if category.collapsed && unread { parts.append(settingsString("Novas mensagens", locale: locale)) }
        return parts.joined(separator: ", ")
    }

    /// Conversas seguidas formam um cartão; cada sala de voz tem o seu.
    private func channels(_ channels: [Channel]) -> some View {
        VStack(spacing: 10) {
            ForEach(Self.runs(channels), id: \.first?.id) { run in
                if run.first?.type == .voice {
                    ForEach(run) { VoiceRoomCard(channel: $0) }
                } else {
                    CardList(data: run, separatorInset: 52) { channel in
                        NavigationLink(value: channel) { TextChannelRow(channel: channel) }
                            .buttonStyle(CardRowStyle())
                    }
                }
            }
        }
    }

    private static func runs(_ channels: [Channel]) -> [[Channel]] {
        channels.reduce(into: []) { runs, channel in
            if let last = runs.last?.last, (last.type == .voice) == (channel.type == .voice) {
                runs[runs.count - 1].append(channel)
            } else {
                runs.append([channel])
            }
        }
    }
}

enum CategoryText {
    static func channels(_ count: Int, locale: Locale) -> String {
        String(format: settingsString(count == 1 ? "%lld canal" : "%lld canais", locale: locale), locale: locale, count)
    }
}

/// Folhas abertas a partir da tela de canais.
enum CategorySheet: Identifiable {
    case options
    case create
    case actions(ChannelCategory)
    case edit(ChannelCategory)
    case delete(ChannelCategory)

    var id: String {
        switch self {
        case .options: "options"
        case .create: "create"
        case .actions(let category): "actions-\(category.id)"
        case .edit(let category): "edit-\(category.id)"
        case .delete(let category): "delete-\(category.id)"
        }
    }
}

// MARK: - Ordem

/// Arrasta canais e categorias pelas alças; cada mudança vai na hora.
struct ChannelOrderList: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    let server: Server
    let onMove: () -> Void
    let onActions: (ChannelCategory) -> Void

    var body: some View {
        let layout = app.channelLayout(serverId: server.id)
        let rows = layout.rows
        List {
            Section {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    content(row)
                        .listRowBackground(Theme.card)
                        .listRowSeparatorTint(Theme.line)
                        .accessibilityAction(named: Text(settingsString("Mover para cima", locale: locale))) { step(layout, index, -1) }
                        .accessibilityAction(named: Text(settingsString("Mover para baixo", locale: locale))) { step(layout, index, 1) }
                }
                .onMove { source, destination in
                    guard let index = source.first else { return }
                    perform(layout.move(from: index, to: destination))
                }
            } header: {
                SettingsText("Arraste as alças para mudar a ordem. Uma categoria leva os canais junto. Todo mundo vê a nova ordem.")
                    .font(.footnote)
                    .foregroundStyle(Theme.inkMuted)
                    .textCase(nil)
                    .padding(.bottom, 8)
            }
        }
        .environment(\.editMode, .constant(.active))
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private func content(_ row: ChannelLayout.Row) -> some View {
        switch row {
        case let .category(category, count):
            HStack(spacing: 8) {
                Text(category.name).font(.system(size: 15, weight: .bold)).lineLimit(1)
                if category.isPrivate {
                    Image(systemName: "lock.fill").font(.caption)
                        .accessibilityLabel(Text(settingsString("Categoria privada", locale: locale)))
                }
                Text(CategoryText.channels(count, locale: locale)).font(.footnote).foregroundStyle(Theme.inkSubtle)
                Spacer(minLength: 8)
                Button { onActions(category) } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                // Num List em edição, só botões sem borda recebem o toque.
                .buttonStyle(.borderless)
                .accessibilityLabel(Text(String(format: settingsString("Opções da categoria %@", locale: locale), category.name)))
            }
            .foregroundStyle(.white)
        case .channel(let channel):
            HStack(spacing: 12) {
                Image(systemName: channel.isPrivate == true ? "lock" : channel.type == .voice ? "speaker.wave.2" : "text.bubble")
                    .frame(width: 24)
                    .foregroundStyle(Theme.inkSubtle)
                    .accessibilityHidden(true)
                Text(channel.name).foregroundStyle(Theme.inkMuted).lineLimit(1)
            }
            .padding(.leading, channel.categoryId == nil ? 0 : 12)
            .frame(minHeight: 36)
        }
    }

    /// Um passo, pulando posições em que nada mudaria.
    private func step(_ layout: ChannelLayout, _ index: Int, _ direction: Int) {
        let targets = direction < 0 ? Array((0..<index).reversed()) : index + 2 <= layout.rows.count ? Array(index + 2...layout.rows.count) : []
        perform(targets.lazy.compactMap { layout.move(from: index, to: $0) }.first)
    }

    private func perform(_ move: ChannelMove?) {
        guard let move else { return }
        app.moveChannel(serverId: server.id, move)
        onMove()
    }
}

// MARK: - Folhas

/// "Opções do servidor" e as ações de uma categoria.
struct CategoryMenuSheet: View {
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss

    struct Item: Identifiable {
        let title: String
        let subtitle: String
        let symbol: String
        var destructive = false
        let action: () -> Void
        var id: String { title }
    }

    let title: String
    var subtitle: String?
    let items: [Item]

    var body: some View {
        GlassSheet(title: title) {
            if let subtitle {
                Text(subtitle).font(.footnote).foregroundStyle(Theme.inkSubtle)
                    .frame(maxWidth: .infinity).padding(.bottom, 12)
            }
            CardList(data: items, separatorInset: 56) { item in
                Button(action: item.action) {
                    HStack(spacing: 14) {
                        Image(systemName: item.symbol).font(.system(size: 18)).frame(width: 26).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            SettingsText(item.title).font(.system(size: 17, weight: .semibold))
                            SettingsText(item.subtitle).font(.footnote).foregroundStyle(Theme.inkSubtle)
                        }
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(item.destructive ? Theme.dangerText : .white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(minHeight: 60)
                }
                .buttonStyle(CardRowStyle())
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Cria uma categoria, ou muda o nome e quem vê.
struct CategoryFormSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    let server: Server
    /// A que está sendo editada; `nil` ao criar.
    var category: ChannelCategory?
    let management: ChannelManagement

    @State private var name = ""
    @State private var access = CategoryAccess()
    /// Quem via ao abrir; `nil` enquanto carrega.
    @State private var saved: CategoryAccess?
    @State private var query = ""
    @State private var busy = false
    @State private var error: String?

    /// Mais que isso, só buscando.
    private static let shownPeople = 50

    var body: some View {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        GlassSheet(title: category == nil ? "Criar categoria" : "Editar categoria") {
            GroupHeader("Nome da categoria")
            CardField(placeholder: "Ex.: Projetos", text: $name)
            GroupFooter(text: "Aparece como título acima dos canais dela. Até 40 caracteres.")
            if let saved {
                visibility
                if access.isPrivate { audience }
                if category != nil, !access.matches(saved) {
                    GroupFooter(text: "Os canais desta categoria passam a seguir este acesso.", color: Theme.warningText)
                }
            } else if error == nil {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 24)
            }
            if let error { GroupFooter(text: error, color: Theme.dangerText) }
            FilledButton(title: category != nil ? "Salvar alterações" : access.isPrivate ? "Criar categoria privada" : "Criar categoria",
                         enabled: !trimmed.isEmpty && saved != nil, busy: busy) {
                Task { await save(trimmed) }
            }
            .padding(.top, 24)
        }
        .interactiveDismissDisabled(busy)
        .onChange(of: name) { if name.count > ChannelCategory.nameLimit { name = String(name.prefix(ChannelCategory.nameLimit)) } }
        .task {
            guard saved == nil else { return }
            guard let category else { saved = access; return }
            name = category.name
            do {
                let found = try await app.api.categoryAccess(id: category.id)
                access = found
                saved = found
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
    }

    private var visibility: some View {
        Toggle(isOn: $access.isPrivate) {
            VStack(alignment: .leading, spacing: 2) {
                SettingsText("Categoria privada").font(.system(size: 17, weight: .semibold))
                SettingsText("Só os cargos e pessoas que você escolher. Os canais dela seguem esse acesso.")
                    .font(.footnote).foregroundStyle(Theme.inkSubtle)
            }
        }
        .tint(Theme.brand)
        .padding(16)
        .background(Theme.card, in: .rect(cornerRadius: 26, style: .continuous))
        .padding(.top, 20)
    }

    @ViewBuilder
    private var audience: some View {
        if !management.roles.isEmpty {
            GroupHeader("Cargos com acesso")
            ChipFlow(spacing: 8) {
                ForEach(management.roles) { role in
                    let chosen = access.roles.contains(role.id)
                    Button { toggle(role.id, in: \.roles) } label: {
                        HStack(spacing: 6) {
                            if chosen { Image(systemName: "checkmark").font(.caption.bold()) }
                            Text(role.name).lineLimit(1)
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(chosen ? Theme.onBrand : .white)
                        .padding(.horizontal, 14)
                        .frame(height: 40)
                        .background(chosen ? Theme.brand : Theme.fill, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
        }
        GroupHeader("Pessoas com acesso")
        PillSearchField(placeholder: "Buscar pessoas", text: $query).padding(.bottom, 10)
        let found = people
        if found.isEmpty {
            GroupFooter(text: "Ninguém com esse nome.")
        } else {
            CardList(data: Array(found.prefix(Self.shownPeople)), separatorInset: 68) { member in
                let always = member.owner || (category == nil && member.id == app.me?.id)
                let chosen = always || access.members.contains(member.id)
                Button { toggle(member.id, in: \.members) } label: {
                    HStack(spacing: 12) {
                        AvatarView(user: member.user, size: 40)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(member.user.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                            if always {
                                SettingsText(member.owner ? "Dono do servidor · sempre tem acesso" : "Você sempre tem acesso")
                                    .font(.footnote).foregroundStyle(Theme.inkSubtle)
                            }
                        }
                        Spacer(minLength: 8)
                        Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(chosen ? Theme.brand : Theme.inkSubtle)
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 60)
                }
                .buttonStyle(CardRowStyle())
                .disabled(always)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
            if found.count > Self.shownPeople { GroupFooter(text: "Busque pelo nome para ver mais pessoas.") }
        }
        let count = access.audience(management.members, creator: category == nil ? app.me?.id : nil)
        GroupFooter(text: String(format: settingsString(count == 1 ? "%lld pessoa vai ver esta categoria e os canais dela."
                                                        : "%lld pessoas vão ver esta categoria e os canais dela.", locale: locale), locale: locale, count))
    }

    /// Quem já tem acesso primeiro, na ordem em que estava ao abrir.
    private var people: [ServerMember] {
        let first = Set(saved?.members ?? [])
        func rank(_ member: ServerMember) -> Int { member.owner ? 0 : first.contains(member.id) ? 1 : 2 }
        return management.members.filter { searchMatches($0.user.name, query) }
            .sorted { (rank($0), $0.user.name.lowercased()) < (rank($1), $1.user.name.lowercased()) }
    }

    private func toggle(_ id: String, in list: WritableKeyPath<CategoryAccess, [String]>) {
        if let index = access[keyPath: list].firstIndex(of: id) { access[keyPath: list].remove(at: index) } else { access[keyPath: list].append(id) }
    }

    private func save(_ name: String) async {
        guard !busy, let saved else { return }
        busy = true
        defer { busy = false }
        do {
            if let category {
                // O acesso só vai quando muda: ele troca o de cada canal da categoria.
                let renamed = name != category.name, reopened = !access.matches(saved)
                if renamed || reopened {
                    _ = try await app.api.updateCategory(id: category.id, name: renamed ? name : nil, access: reopened ? access : nil)
                }
            } else {
                _ = try await app.api.createCategory(serverId: server.id, name: name, access: access)
            }
            dismiss()
            await app.loadChannels(serverId: server.id)
        } catch { self.error = error.localizedDescription }
    }
}

/// Pergunta se os canais da categoria vão junto.
struct DeleteCategorySheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    let category: ChannelCategory
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        let channels = (app.channels[category.serverId] ?? []).filter { $0.categoryId == category.id }
        GlassSheet(title: String(format: settingsString("Excluir %@?", locale: locale), category.name)) {
            Text(summary(channels))
                .font(.subheadline)
                .foregroundStyle(Theme.inkMuted)
                .padding(.horizontal, 4)
                .padding(.bottom, 16)
            VStack(spacing: 10) {
                option("Excluir só a categoria", channels.isEmpty ? nil : "Os canais ficam sem categoria, no topo da lista, na mesma ordem.", danger: false) {
                    await delete(channels: false)
                }
                if !channels.isEmpty {
                    option("Excluir a categoria e os canais", "Apaga os canais e todas as mensagens deles. Não dá para desfazer.", danger: true) {
                        await delete(channels: true)
                    }
                }
            }
            .disabled(busy)
            .opacity(busy ? 0.5 : 1)
            if let error { GroupFooter(text: error, color: Theme.dangerText) }
            HStack {
                Spacer()
                GlassCapsuleButton(title: "Cancelar", height: 44) { dismiss() }.disabled(busy)
                Spacer()
            }
            .padding(.top, 20)
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(busy)
    }

    private func summary(_ channels: [Channel]) -> String {
        guard !channels.isEmpty else { return settingsString("Ela está vazia. Nenhum canal é apagado.", locale: locale) }
        return String(format: settingsString("Ela tem %@: %@. O que fazer com eles?", locale: locale),
                      CategoryText.channels(channels.count, locale: locale), channels.map(\.name).joined(separator: ", "))
    }

    private func option(_ title: String, _ subtitle: String?, danger: Bool, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            VStack(alignment: .leading, spacing: 3) {
                SettingsText(title).font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(danger ? Theme.dangerText : .white)
                if let subtitle { SettingsText(subtitle).font(.footnote).foregroundStyle(Theme.inkSubtle) }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(16)
        }
        .buttonStyle(CardRowStyle())
        .background(Theme.card)
        .clipShape(.rect(cornerRadius: 26, style: .continuous))
    }

    private func delete(channels: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await app.api.deleteCategory(id: category.id, channels: channels)
            dismiss()
            await app.loadChannels(serverId: category.serverId)
        } catch { self.error = error.localizedDescription }
    }
}

/// Etiquetas lado a lado, quebrando a linha quando não cabem.
private struct ChipFlow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, place) in zip(subviews, arrange(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        return subviews.map { view in
            var size = view.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            defer { x += size.width + spacing; line = max(line, size.height) }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}
