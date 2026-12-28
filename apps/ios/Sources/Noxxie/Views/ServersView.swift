import NoxxieKit
import SwiftUI

struct ServersView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var path = NavigationPath()
    @State private var query = ""
    @State private var adding = false

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    LargeTitle(title: "Servidores")
                    PillSearchField(placeholder: "Buscar servidores", text: $query)
                        .padding(.bottom, 4)
                    if !filtered.isEmpty {
                        GroupHeader(instance)
                        CardList(data: filtered, separatorInset: 80) { server in
                            NavigationLink(value: server) { ServerRow(server: server) }
                                .buttonStyle(CardRowStyle())
                        }
                    } else if !app.servers.isEmpty {
                        EmptyNote(text: "Nenhum servidor com esse nome.")
                    } else {
                        EmptyNote(text: "Você ainda não está em nenhum servidor.")
                    }
                    Button { adding = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "plus")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(Theme.onBrand)
                                .frame(width: 30, height: 30)
                                .background(Theme.brand, in: .rect(cornerRadius: 8, style: .continuous))
                            SettingsText("Entrar ou criar servidor")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Theme.brand)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 52)
                    }
                    .buttonStyle(CardRowStyle())
                    .background(Theme.card)
                    .clipShape(.rect(cornerRadius: 26, style: .continuous))
                    .padding(.top, 28)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await app.reload() }
            .withCallBar()
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    GlassNavBar {
                        Spacer()
                    } trailing: {
                        GlassIconButton(symbol: "magnifyingglass", label: "Buscar mensagens") { path.append(SearchRoute()) }
                        GlassIconButton(symbol: "plus", label: "Entrar ou criar servidor") { adding = true }
                    }
                    ConnectionBanner()
                }
            }
            .glassScreen()
            .sheet(isPresented: $adding) {
                AddServerSheet { server in path.append(server) }
            }
            .navigationDestination(for: Server.self) { ChannelsView(server: $0) }
            .navigationDestination(for: SearchRoute.self) { _ in SearchView { path.append($0) } }
            .navigationDestination(for: Channel.self) { ChatView(chat: app.chat(for: $0)) }
        }
        .onChange(of: app.openingServer) { _, server in
            // Tocou numa notificação de sala de voz: abre o servidor dela.
            guard let server else { return }
            path = NavigationPath([server])
            app.openingServer = nil
        }
    }

    private var filtered: [Server] {
        app.servers.filter { searchMatches($0.name, query) }
    }

    private var instance: String { instanceName }
}

/// O endereço da instância, como "noxxie.io".
var instanceName: String {
    let host = APIClient.production.host() ?? "noxxie.io"
    return host.hasPrefix("api.") ? String(host.dropFirst(4)) : host
}

private struct ServerRow: View {
    @Environment(AppModel.self) private var app
    @Environment(VoiceModel.self) private var voice
    @Environment(\.locale) private var locale
    let server: Server

    var body: some View {
        let unread = app.unreadCount(serverId: server.id)
        HStack(spacing: 14) {
            ServerIcon(server: server, size: 50, highlighted: unread > 0)
            VStack(alignment: .leading, spacing: 2) {
                Text(server.name)
                    .font(.system(size: 17, weight: unread > 0 ? .bold : .semibold))
                    .lineLimit(1)
                if let live {
                    HStack(spacing: 6) {
                        Circle().fill(Theme.brand).frame(width: 8, height: 8)
                        Text(live).lineLimit(1)
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.successText)
                } else if unread > 0, let news {
                    Text(news)
                        .font(.footnote)
                        .foregroundStyle(Theme.inkSubtle)
                        .lineLimit(1)
                } else if let online = server.onlineCount, let members = server.memberCount {
                    Text(String(format: settingsString("%lld online · %lld membros", locale: locale), locale: locale, online, members))
                        .font(.footnote)
                        .foregroundStyle(Theme.inkSubtle)
                }
            }
            Spacer(minLength: 8)
            CountBadge(count: unread)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.bold))
                .foregroundStyle(Theme.inkSubtle)
                .accessibilityHidden(true)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 76)
    }

    /// "4 novas em leituras-do-mês": o canal com mais mensagens novas.
    private var news: String? {
        let channels = app.channels[server.id] ?? []
        let counts = channels.filter { $0.mute == nil }.map { ($0, app.unreadCount(channelId: $0.id)) }.filter { $0.1 > 0 }
        guard let (channel, count) = counts.max(by: { $0.1 < $1.1 }) else { return nil }
        return String(format: settingsString(count == 1 ? "%lld nova em %@" : "%lld novas em %@", locale: locale), locale: locale, count, channel.name)
    }

    /// "Sala de reunião · 3 na sala", quando há gente numa sala de voz.
    private var live: String? {
        guard let room = voice.liveRooms(serverId: server.id).first else { return nil }
        let name = app.channels[server.id]?.first { $0.id == room.channelId }?.name
            ?? settingsString("Sala de voz", locale: locale)
        return String(format: settingsString("%@ · %lld na sala", locale: locale), locale: locale, name, room.people.count)
    }
}

struct ChannelsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    let server: Server
    @State private var inviting = false
    /// Cargos, pessoas e se dá para gerenciar os canais; `nil` enquanto carrega.
    @State private var management: ChannelManagement?
    @State private var categorySheet: CategorySheet?
    @State private var ordering = false
    @State private var moved = false
    @State private var orderSaved = false
    @State private var moderating = false

    private var channels: [Channel] { app.channels[server.id] ?? [] }
    private var manages: Bool { management?.allowed == true }

    var body: some View {
        Group {
            if ordering && manages { order } else { list }
        }
        .sheet(item: $categorySheet) { sheet in categoryContent(sheet) }
        .task {
            app.watch(serverId: server.id)
            async let access = app.loadChannelManagement(serverId: server.id)
            await app.loadChannels(serverId: server.id)
            management = await access
        }
    }

    private var list: some View {
        let layout = app.channelLayout(serverId: server.id)
        let text = channels.filter { $0.type == .text }
        let voice = channels.filter { $0.type == .voice }
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                if !layout.categories.isEmpty {
                    CategoryList(layout: layout, manages: manages)
                } else {
                    if !text.isEmpty {
                        GroupHeader("Conversas")
                        CardList(data: text, separatorInset: 52) { channel in
                            NavigationLink(value: channel) { TextChannelRow(channel: channel) }
                                .buttonStyle(CardRowStyle())
                        }
                    }
                    if !voice.isEmpty {
                        GroupHeader("Salas de voz")
                        VStack(spacing: 10) {
                            ForEach(voice) { VoiceRoomCard(channel: $0) }
                        }
                    }
                }
                if channels.isEmpty && layout.categories.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .refreshable { await app.loadChannels(serverId: server.id) }
        .withCallBar()
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                GlassNavBar { GlassBackButton() } trailing: {
                    if app.moderation.canManageFilter(serverId: server.id) || app.moderation.canTimeout(serverId: server.id) {
                        GlassIconButton(symbol: "shield", label: "Moderação") { moderating = true }
                    }
                    GlassIconButton(symbol: "person.badge.plus", label: "Convidar pessoas") { inviting = true }
                    if manages {
                        GlassIconButton(symbol: "ellipsis", label: "Opções do servidor") { categorySheet = .options }
                    }
                }
                ConnectionBanner()
            }
        }
        .glassScreen()
        .sheet(isPresented: $inviting) { InviteSheet(server: server) }
        .navigationDestination(isPresented: $moderating) { ServerModerationView(server: server) }
        .task { await app.moderation.load(serverId: server.id) }
        .overlay(alignment: .bottom) {
            if orderSaved {
                SettingsText("Ordem salva. Todo mundo vê os canais nessa ordem, no computador e no celular.")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .glass(in: .rect(cornerRadius: 22, style: .continuous), interactive: false)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
    }

    private var order: some View {
        ChannelOrderList(server: server, onMove: { moved = true }, onActions: { categorySheet = .actions($0) })
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    GlassNavBar { GlassBackButton { finishOrdering() } } center: {
                        SettingsText("Editar ordem").font(.headline).frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
                    } trailing: {
                        GlassCapsuleButton(title: "Concluir", tinted: true, height: 44) { finishOrdering() }
                    }
                    ConnectionBanner()
                }
            }
            .foregroundStyle(.white)
            .glassScreen()
    }

    private func finishOrdering() {
        ordering = false
        guard moved else { return }
        moved = false
        Task {
            await app.channelMoves.last?.value
            // Se algo foi recusado, o alerta já contou.
            guard app.alert == nil else { return }
            withAnimation { orderSaved = true }
            UIAccessibility.post(notification: .announcement,
                                 argument: settingsString("Ordem salva. Todo mundo vê os canais nessa ordem, no computador e no celular.", locale: locale))
            try? await Task.sleep(for: .seconds(4))
            withAnimation { orderSaved = false }
        }
    }

    @ViewBuilder
    private func categoryContent(_ sheet: CategorySheet) -> some View {
        switch sheet {
        case .options:
            CategoryMenuSheet(title: "Opções do servidor", items: [
                .init(title: "Criar categoria", subtitle: "Agrupa canais de texto e de voz", symbol: "folder.badge.plus") { categorySheet = .create },
                .init(title: "Editar ordem e categorias", subtitle: "Arrastar canais, renomear ou excluir categorias", symbol: "arrow.up.arrow.down") {
                    categorySheet = nil
                    ordering = true
                },
            ])
        case .actions(let category):
            CategoryMenuSheet(title: category.name, subtitle: summary(category), items: [
                .init(title: "Editar nome e acesso", subtitle: "Renomear ou deixar privada", symbol: "pencil") { categorySheet = .edit(category) },
                .init(title: "Excluir categoria", subtitle: "Escolha o que fazer com os canais", symbol: "trash", destructive: true) { categorySheet = .delete(category) },
            ])
        case .create:
            if let management { CategoryFormSheet(server: server, management: management) }
        case .edit(let category):
            if let management { CategoryFormSheet(server: server, category: category, management: management) }
        case .delete(let category):
            DeleteCategorySheet(category: category)
        }
    }

    private func summary(_ category: ChannelCategory) -> String {
        let count = CategoryText.channels(channels.filter { $0.categoryId == category.id }.count, locale: locale)
        return category.isPrivate ? count + " · " + settingsString("privada", locale: locale) : count
    }

    private var header: some View {
        HStack(spacing: 14) {
            ServerIcon(server: server, size: 56, highlighted: true)
            VStack(alignment: .leading, spacing: 0) {
                Text(server.name)
                    .font(.system(size: 30, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                if let members = server.memberCount {
                    Text(instanceName + " · " + String(format: settingsString("%lld pessoas · %lld online", locale: locale), locale: locale,
                                members, server.onlineCount ?? 0))
                        .font(.footnote)
                        .foregroundStyle(Theme.inkSubtle)
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }
}

struct TextChannelRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    let channel: Channel

    var body: some View {
        let unread = app.unreadCount(channelId: channel.id)
        let muted = channel.mute != nil
        let bold = unread > 0 && !muted
        HStack(spacing: 12) {
            Image(systemName: channel.isPrivate == true ? "lock" : "text.bubble")
                .font(.system(size: 18))
                .frame(width: 24)
                .foregroundStyle(bold ? .white : Theme.inkSubtle)
                .accessibilityHidden(true)
            Text(channel.name)
                .font(.system(size: 17, weight: bold ? .bold : .regular))
                .foregroundStyle(bold ? .white : Theme.inkMuted)
                .lineLimit(1)
            Spacer(minLength: 8)
            if muted {
                Image(systemName: "bell.slash")
                    .font(.footnote)
                    .foregroundStyle(Theme.inkSubtle)
                    .accessibilityLabel(Text(settingsString("Silenciado", locale: locale)))
                if unread > 0 {
                    Circle().fill(.white).frame(width: 8, height: 8)
                        .accessibilityLabel(Text(settingsString("Novas mensagens", locale: locale)))
                }
            } else {
                CountBadge(count: unread)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
    }
}

/// Sala de voz: quem está dentro e o botão de entrar.
struct VoiceRoomCard: View {
    @Environment(VoiceModel.self) private var voice
    @Environment(\.locale) private var locale
    let channel: Channel

    var body: some View {
        let people = voice.rooms[channel.id] ?? []
        let here = voice.channel?.id == channel.id
        Group {
            if people.count > 1 || here {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        icon
                        Text(channel.name).font(.system(size: 17, weight: .bold)).lineLimit(1)
                        Spacer(minLength: 8)
                        if people.contains(where: \.screen) { LiveBadge() }
                    }
                    HStack(spacing: 10) {
                        AvatarStack(users: people.map(\.user))
                        Text(summary(people, here: here))
                            .font(.footnote)
                            .foregroundStyle(Theme.inkSubtle)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        GlassCapsuleButton(title: here ? "Abrir" : "Entrar", tinted: true, height: 44, action: join)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .strokeBorder(Theme.brand.opacity(0.55), lineWidth: 2)
                        .padding(-14)
                        .allowsHitTesting(false)
                }
            } else {
                HStack(spacing: 10) {
                    icon
                    VStack(alignment: .leading, spacing: 4) {
                        Text(channel.name).font(.system(size: 17, weight: .bold)).lineLimit(1)
                        if let person = people.first {
                            HStack(spacing: 6) {
                                AvatarView(user: person.user, size: 20)
                                Text(person.user.name).lineLimit(1)
                            }
                            .font(.footnote)
                            .foregroundStyle(Theme.inkSubtle)
                        } else {
                            SettingsText("Ninguém por aqui")
                                .font(.footnote)
                                .foregroundStyle(Theme.inkSubtle)
                        }
                    }
                    Spacer(minLength: 8)
                    GlassCapsuleButton(title: "Entrar", action: join)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .background(Theme.card, in: .rect(cornerRadius: 26, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private var icon: some View {
        Image(systemName: channel.isPrivate == true ? "lock" : "speaker.wave.2")
            .font(.system(size: 17))
            .foregroundStyle(Theme.inkMuted)
            .frame(width: 24)
            .accessibilityHidden(true)
    }

    private func join() {
        Task { await voice.join(channel) }
    }

    /// "Ana está falando", "Você está aqui" ou quem está na sala.
    private func summary(_ people: [VoiceParticipant], here: Bool) -> String {
        if here, let speaker = people.first(where: { voice.speaking.contains($0.peerId) && $0.peerId != voice.peerId }) {
            return String(format: settingsString("%@ está falando", locale: locale), speaker.user.name.firstWord)
        }
        if here { return settingsString("Você está aqui", locale: locale) }
        let names = people.prefix(2).map(\.user.name.firstWord)
        switch people.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return String(format: settingsString("%@ e %@", locale: locale), names[0], names[1])
        default:
            return String(format: settingsString("%@ e mais %lld", locale: locale), locale: locale, names[0], people.count - 1)
        }
    }
}

/// Avatares sobrepostos de quem está numa sala.
struct AvatarStack: View {
    let users: [User]
    var size: CGFloat = 32
    var limit = 4

    var body: some View {
        HStack(spacing: -size / 4) {
            ForEach(users.prefix(limit)) { user in
                AvatarView(user: user, size: size)
                    .overlay(Circle().stroke(Theme.card, lineWidth: 2))
            }
            if users.count > limit {
                Text("+\(users.count - limit)")
                    .font(.system(size: size * 0.36, weight: .bold))
                    .frame(width: size, height: size)
                    .background(Theme.fillHover, in: Circle())
                    .overlay(Circle().stroke(Theme.card, lineWidth: 2))
            }
        }
        .accessibilityHidden(true)
    }
}


extension String {
    /// "Ana" de "Ana Souza".
    var firstWord: String { split(separator: " ").first.map(String.init) ?? self }
}
