import NoxxieKit
import SwiftUI
import UIKit

struct ChatView: View {
    @Environment(AppModel.self) private var app
    @Environment(VoiceModel.self) private var voice
    @Environment(\.locale) private var locale
    @Bindable var chat: ChatModel
    var title: String?

    @State private var draft = ""
    @State private var editing: Message?
    @State private var editText = ""
    @State private var confirmDelete: Message?
    @State private var showingMedia = false
    @State private var showingAttachments = false
    @State private var chatHeight: CGFloat = 520
    @State private var composerHeight: CGFloat = 60
    @State private var actionMessage: Message?
    @State private var pendingAction: (MessageAction, String)?
    @State private var person: User?
    @State private var report: ReportTarget?
    @State private var forwarding: Message?
    /// Mensagens de quem foi bloqueado que a pessoa pediu para ver.
    @State private var revealed: Set<String> = []
    /// A folha da pessoa fecha antes de abrir a da denúncia.
    @State private var pendingReport: ReportTarget?
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewport = ChatViewport()
    /// A lista já está no lugar em que abriu; antes disso nada conta como lido.
    @State private var positioned = false
    /// Uma rolagem do app em andamento.
    @State private var moving = false
    @State private var away = false
    @State private var unreadSide: UnreadBatch.Side = .visible
    @FocusState private var composerFocused: Bool

    var body: some View {
        let divider = chat.firstUnread?.id
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if chat.loaded && chat.hasMore {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding()
                                .onAppear {
                                    viewport.topEdge = true
                                    loadOlder(proxy)
                                }
                                .onDisappear { viewport.topEdge = false }
                        } else if chat.loaded {
                            ChannelStart(title: displayTitle, dmUser: dmUser)
                        }
                        ForEach(Array(chat.messages.enumerated()), id: \.element.id) { index, message in
                            let previous = index > 0 ? chat.messages[index - 1] : nil
                            if previous.map({ !Calendar.current.isDate($0.createdAt, inSameDayAs: message.createdAt) }) ?? !chat.hasMore {
                                DaySeparator(date: message.createdAt, pill: chat.channel.type != .dm)
                            }
                            if message.id == divider {
                                NewMessagesSeparator().id(Self.unread)
                            }
                            if app.isBlocked(message.author.id), message.kind == nil, !revealed.contains(message.id) {
                                HiddenMessageRow { revealed.insert(message.id) }
                                    .modifier(tracked(message))
                                    .id(message.id)
                            } else {
                                MessageRow(
                                    message: message,
                                    grouped: index > 0 && !app.isBlocked(message.author.id) && continues(chat.messages[index - 1], message),
                                    chat: chat,
                                    onActions: {
                                        dismissInput()
                                        actionMessage = message
                                    },
                                    onPerson: {
                                        dismissInput()
                                        person = message.author
                                    }
                                )
                                .modifier(tracked(message))
                                .id(message.id)
                            }
                        }
                        if chat.hasNewer {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding()
                                .onAppear {
                                    viewport.bottomEdge = true
                                    loadNewer(proxy)
                                }
                                .onDisappear { viewport.bottomEdge = false }
                        }
                        ForEach(chat.hasNewer ? [] : chat.pending) { item in
                            PendingRow(item: item, chat: chat)
                                .id(item.id)
                        }
                        Color.clear.frame(height: 4).id(Self.bottom)
                    }
                    .onGeometryChange(for: EndPlace.self, of: { EndPlace($0) }) { place in
                        away = place.away
                        // Uma mensagem nova afasta o final por um instante, até a lista acompanhar.
                        viewport.atEnd = place.atEnd
                        if place.atEnd || !moving { chat.atEnd = place.atEnd }
                        if place.atEnd, positioned, !moving { reportSeen() }
                    }
                }
                .opacity(positioned ? 1 : 0)
                .defaultScrollAnchor(.bottom)
                .scrollDismissesKeyboard(.never)
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded { dismissInput() })
                .onChange(of: chat.landing) { _, landing in
                    if let landing { Task { await land(landing, proxy) } }
                }
                .onChange(of: chat.followTick) { follow(proxy) }
                .onChange(of: chat.batch) { updateSide() }
                .overlay(alignment: .top) { if guide == .top { unreadGuide(.top) } }
                .overlay(alignment: .bottom) { if guide == .bottom { unreadGuide(.bottom) } }
                .overlay(alignment: .bottomTrailing) {
                    if positioned, away || chat.hasNewer {
                        GoToEndButton { Task { await chat.goToEnd() } }
                            .transition(.opacity.combined(with: .scale(scale: 0.8)))
                    }
                }
                .animation(.easeOut(duration: 0.18), value: away || chat.hasNewer)
                .animation(.easeOut(duration: 0.18), value: guide)

                VStack(spacing: 0) {
                    TypingIndicator(typists: chat.typists)
                    if let user = dmUser, app.isBlocked(user.id) {
                        BlockedNotice(user: user)
                    } else if let ownTimeout {
                        TimedOutNotice(timeout: ownTimeout)
                    } else {
                        if let match = chat.refusal { RefusedNotice(match: match, serverId: chat.channel.serverId) }
                        Composer(chat: chat, draft: $draft, focused: $composerFocused, showingMedia: mediaVisible, toggleMedia: toggleMedia) {
                            dismissInput()
                            showingAttachments = true
                        }
                    }
                }
                .background(Theme.chat)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { composerHeight = $0 }

                if mediaVisible {
                    ComposerMediaDrawer(availableHeight: max(0, chatHeight - composerHeight)) { emoji in
                        draft.append(emoji)
                    } onGif: { gif in
                        showingMedia = false
                        chat.sendGif(gif)
                    }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { chatHeight = $0 }
        .onChange(of: composerFocused) { _, focused in
            if focused { showingMedia = false }
        }
        .onChange(of: chat.channel.readOnly) { _, readOnly in
            if readOnly == true { showingMedia = false }
        }
        .overlay { if !chat.loaded { ProgressView().allowsHitTesting(false) } }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                GlassNavBar(background: Theme.chat) {
                    GlassBackButton()
                } center: {
                    navTitle
                } trailing: {
                    if let user = dmUser, voice.inCall, !app.isBlocked(user.id), !voice.participants.contains(where: { $0.user.id == user.id }) {
                        GlassIconButton(symbol: "phone.arrow.up.right",
                                        label: String(format: settingsString("Chamar %@ para a sala", locale: locale), user.name)) {
                            voice.ring(user)
                        }
                    }
                }
                // No chat a barra fica no topo: embaixo ela cobriria o campo de mensagem.
                CallBar().padding(.top, -4)
                ConnectionBanner()
            }
        }
        .navigationTitle(displayTitle)
        .glassScreen(background: Theme.chat)
        .toolbar(.hidden, for: .tabBar)
        .task {
            if let serverId = chat.channel.serverId, app.moderation.servers[serverId] == nil { await app.moderation.load(serverId: serverId) }
        }
        .onChange(of: ownTimeout == nil) { _, free in if !free { dismissInput() } }
        .onChange(of: chat.refusedId, initial: true) { _, id in
            // Se a pessoa já começou outra mensagem, a recusada fica na lista com o motivo.
            if id != nil, draft.isEmpty, let text = chat.takeBackRefused() { draft = text }
        }
        .onChange(of: chat.refusedEdit) { _, refused in
            guard let refused else { return }
            editText = refused.text
            editing = refused.message
        }
        .task { await chat.open(fresh: !positioned) }
        .task(id: chat.highlighted) {
            guard chat.highlighted != nil else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { chat.highlighted = nil }
        }
        .onAppear {
            app.activeChannel = chat.channel.id
            chat.atEnd = viewport.atEnd
            if positioned { reportSeen() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { reportSeen() }
        }
        .onDisappear {
            chat.atEnd = false
            if app.activeChannel == chat.channel.id { app.activeChannel = nil }
        }
        .alert(settingsString("Editar mensagem", locale: locale), isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField(settingsString("Mensagem", locale: locale), text: $editText)
            Button(settingsString("Salvar", locale: locale)) { if let editing { chat.edit(editing, to: editText) } }
            Button(settingsString("Cancelar", locale: locale), role: .cancel) {}
        } message: {
            if let refused = chat.refusedEdit, refused.message.id == editing?.id {
                Text(RefusalText.edit(refused.match, server: serverName, locale: locale))
            }
        }
        .confirmationDialog(settingsString("Apagar esta mensagem?", locale: locale), isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
            Button(settingsString("Apagar", locale: locale), role: .destructive) { if let confirmDelete { chat.delete(confirmDelete) } }
        }
        .sheet(item: $actionMessage, onDismiss: performMessageAction) { selected in
            if let message = chat.messages.first(where: { $0.id == selected.id }) {
                MessageActionsDrawer(message: message, me: app.me?.id, canReply: chat.channel.readOnly != true && ownTimeout == nil,
                                     canEdit: ownTimeout == nil) { action in
                    pendingAction = (action, message.id)
                    actionMessage = nil
                }
            } else {
                Color.clear.task { actionMessage = nil }
            }
        }
        .sheet(item: $person, onDismiss: {
            report = pendingReport
            pendingReport = nil
        }) { user in
            PersonSheet(user: user, serverId: chat.channel.serverId) {
                pendingReport = ReportTarget(user: user)
                person = nil
            }
        }
        .sheet(item: $report) { ReportSheet(target: $0) }
        .sheet(item: $forwarding) { ForwardSheet(message: $0, channel: chat.channel) }
        .modifier(AttachmentFlow(isPresented: $showingAttachments, tray: chat.tray))
    }

    private static let bottom = "bottom"
    private static let unread = "unread"

    /// Meu castigo no servidor deste canal.
    private var ownTimeout: OwnTimeout? { app.moderation.ownTimeout(serverId: chat.channel.serverId) }

    private var serverName: String { app.servers.first { $0.id == chat.channel.serverId }?.name ?? "" }

    private var mediaVisible: Bool { showingMedia && chat.channel.readOnly != true && ownTimeout == nil && dmUser.map { app.isBlocked($0.id) } != true }

    private func dismissInput() {
        composerFocused = false
        showingMedia = false
    }

    private func toggleMedia() {
        if showingMedia {
            showingMedia = false
            composerFocused = true
        } else {
            composerFocused = false
            showingMedia = true
        }
    }

    private var displayTitle: String {
        title ?? dmUser?.name ?? (chat.channel.type == .dm ? chat.channel.name : "#\(chat.channel.name)")
    }

    /// A outra pessoa, numa conversa direta.
    private var dmUser: User? {
        guard chat.channel.type == .dm else { return nil }
        return app.conversations.first { $0.channel.id == chat.channel.id }?.user
    }

    @ViewBuilder
    private var navTitle: some View {
        if let user = dmUser {
            let status = app.friends.friends.first { $0.user.id == user.id }?.status
            GlassNavTitle(title: user.name, subtitle: status.map { settingsString(Theme.statusLabel($0), locale: locale) }) {
                AvatarView(user: user, size: 32, status: status)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                dismissInput()
                person = user
            }
            .accessibilityAddTraits(.isButton)
        } else {
            let server = app.servers.first { $0.id == chat.channel.serverId }
            GlassNavTitle(title: chat.channel.name, subtitle: server.map { server in
                server.memberCount.map {
                    String(format: settingsString("%@ · %lld pessoas", locale: locale), locale: locale, server.name, $0)
                } ?? server.name
            }) {
                Image(systemName: chat.channel.isPrivate == true ? "lock" : "text.bubble")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.brand)
                    .frame(width: 24)
            }
        }
    }

    private func performMessageAction() {
        guard let (action, id) = pendingAction else { return }
        pendingAction = nil
        guard let message = chat.messages.first(where: { $0.id == id }) else { return }
        switch action {
        case .react(let emoji):
            chat.toggleReaction(emoji, on: message)
        case .reply:
            chat.replyingTo = message
            composerFocused = true
        case .forward:
            forwarding = message
        case .copy:
            UIPasteboard.general.string = message.copyableText
        case .edit:
            chat.refusedEdit = nil
            editText = message.ownContent
            editing = message
        case .delete:
            confirmDelete = message
        case .report:
            report = ReportTarget(user: message.author, message: message)
        }
    }

    /// Mesma pessoa, menos de 5 minutos depois e sem resposta: sem cabeçalho.
    private func continues(_ previous: Message, _ message: Message) -> Bool {
        previous.author.id == message.author.id
            && message.replyTo == nil
            && message.kind == nil && previous.kind == nil
            && message.createdAt.timeIntervalSince(previous.createdAt) < 5 * 60
    }

    // MARK: - Rolagem

    /// Uma mensagem nova chegou com a pessoa no final, ou ela enviou uma.
    private func follow(_ proxy: ScrollViewProxy) {
        guard positioned else { return }
        chat.atEnd = true
        moving = true
        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.bottom, anchor: .bottom) }
        settle(after: 350)
    }

    private func settle(after milliseconds: Int) {
        let tick = chat.followTick
        Task {
            try? await Task.sleep(for: .milliseconds(milliseconds))
            guard tick == chat.followTick else { return }
            chat.atEnd = viewport.atEnd
            moving = false
            reportSeen()
        }
    }

    /// Para a lista no destino. As linhas têm altura estimada até aparecerem:
    /// o segundo passo acerta a posição com elas montadas.
    private func land(_ landing: ChatLanding, _ proxy: ScrollViewProxy) async {
        moving = true
        let steps = landing.animated ? [350, 120] : [60, 60, 60]
        for (index, pause) in steps.enumerated() {
            guard landing == chat.landing else { return }
            if landing.animated, index == 0 {
                withAnimation(.easeOut(duration: 0.3)) { jump(landing.target, proxy, first: true) }
            } else {
                jump(landing.target, proxy, first: index == 0)
            }
            try? await Task.sleep(for: .milliseconds(pause))
        }
        guard landing == chat.landing else { return }
        if case .message(let id) = landing.target { chat.highlighted = id }
        chat.atEnd = viewport.atEnd
        moving = false
        positioned = true
        reportSeen()
        // As bordas que já estavam na tela não avisam de novo.
        if viewport.topEdge { loadOlder(proxy) }
        if viewport.bottomEdge { loadNewer(proxy) }
    }

    private func jump(_ target: ChatLanding.Target, _ proxy: ScrollViewProxy, first: Bool) {
        switch target {
        case .end:
            proxy.scrollTo(Self.bottom, anchor: .bottom)
        case .unread:
            guard let message = chat.firstUnread else { return proxy.scrollTo(Self.bottom, anchor: .bottom) }
            // A linha só existe para o ScrollView depois que a mensagem dela é montada.
            if first {
                proxy.scrollTo(message.id, anchor: Self.readingSpot)
            } else {
                proxy.scrollTo(Self.unread, anchor: Self.readingSpot)
            }
        case .message(let id):
            proxy.scrollTo(id, anchor: .center)
        }
    }

    /// Perto do topo, com um pouco do que veio antes.
    private static let readingSpot = UnitPoint(x: 0.5, y: 0.12)

    private func tracked(_ message: Message) -> TrackedRow {
        TrackedRow(id: message.sequence, highlighted: chat.highlighted == message.id, viewport: viewport) { reportSeen() }
    }

    /// Marca como lido o que já passou pela tela, com o app em uso.
    private func reportSeen() {
        guard positioned, !moving, scenePhase == .active else { return }
        updateSide()
        if chat.following { return chat.reachedEnd() }
        if let id = viewport.readUpTo { chat.read(upTo: id) }
    }

    private func updateSide() {
        guard let batch = chat.batch else { return }
        let side = batch.side(firstUnread: chat.firstUnread?.sequence, startsAbove: chat.unreadStartsAbove, visible: viewport.visible)
        if side != unreadSide { unreadSide = side }
    }

    private var guide: UnreadBatch.Guide? { positioned ? chat.batch?.guide(at: unreadSide) : nil }

    private func unreadGuide(_ guide: UnreadBatch.Guide) -> some View {
        UnreadGuide(count: chat.batch?.count ?? 0, since: chat.firstUnread?.createdAt, guide: guide) {
            Task { await chat.goToUnread() }
        } markRead: {
            Task {
                if await chat.markAllRead() { voice.notice = settingsString("Marcadas como lidas.", locale: locale) }
            }
        }
        .transition(.opacity)
    }

    /// Carrega a página anterior e mantém a mensagem que estava no topo.
    private func loadOlder(_ proxy: ScrollViewProxy) {
        guard positioned else { return }
        let anchor = chat.messages.first?.id
        Task {
            await chat.loadOlder()
            if let anchor, chat.messages.first?.id != anchor { proxy.scrollTo(anchor, anchor: .top) }
        }
    }

    /// Carrega a página seguinte. Quem estava no fim da lista fica na mesma mensagem.
    private func loadNewer(_ proxy: ScrollViewProxy) {
        guard positioned else { return }
        let anchor = chat.messages.last?.id
        Task {
            let atEdge = viewport.bottomEdge
            await chat.loadNewer()
            if let anchor, atEdge, viewport.bottomEdge, chat.messages.last?.id != anchor { proxy.scrollTo(anchor, anchor: .bottom) }
        }
    }
}

private struct ChannelStart: View {
    @Environment(\.locale) private var locale
    let title: String
    let dmUser: User?

    var body: some View {
        if let user = dmUser {
            VStack(spacing: 6) {
                AvatarView(user: user, size: 88)
                Text(user.name)
                    .font(.system(size: 26, weight: .bold))
                    .padding(.top, 6)
                (Text(settingsString("Esse é o começo da sua conversa com", locale: locale) + " ")
                    + Text(verbatim: user.name).bold().foregroundColor(.white)
                    + Text(verbatim: "."))
                    .font(.subheadline)
                    .foregroundStyle(Theme.inkMuted)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal)
            .padding(.top, 8)
            .padding(.bottom, 12)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(String(format: settingsString("Bem-vindo a %@", locale: locale), title))
                    .font(.title2.bold())
                SettingsText("Este é o começo do canal.")
                    .foregroundStyle(Theme.inkMuted)
            }
            .padding()
        }
    }
}

/// "Hoje", "Ontem" ou a data, entre as mensagens de dias diferentes.
private struct DaySeparator: View {
    @Environment(\.locale) private var locale
    let date: Date
    /// Cápsula nos canais; linhas nas conversas diretas.
    let pill: Bool

    var body: some View {
        Group {
            if pill {
                Text(label)
                    .font(.caption.bold())
                    .foregroundStyle(Theme.inkMuted)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 2)
                    .background(Theme.fill, in: Capsule())
                    .frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 12) {
                    Rectangle().fill(Theme.line).frame(height: 1)
                    Text(label).font(.caption.weight(.semibold)).foregroundStyle(Theme.inkSubtle).fixedSize()
                    Rectangle().fill(Theme.line).frame(height: 1)
                }
                .padding(.horizontal)
            }
        }
        .padding(.vertical, 8)
        .accessibilityAddTraits(.isHeader)
    }

    private var label: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return settingsString("Hoje", locale: locale) }
        if calendar.isDateInYesterday(date) { return settingsString("Ontem", locale: locale) }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(locale))
    }
}

/// Linha vermelha antes da primeira mensagem não lida.
private struct NewMessagesSeparator: View {
    var body: some View {
        HStack(spacing: 8) {
            Capsule().fill(Theme.danger).frame(height: 2)
            SettingsText("Novas mensagens")
                .font(.caption.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 2)
                .background(Theme.danger, in: Capsule())
                .fixedSize()
        }
        .padding(.horizontal)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }
}

struct MessageRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    let message: Message
    let grouped: Bool
    let chat: ChatModel
    let onActions: () -> Void
    let onPerson: () -> Void

    var body: some View {
        if message.kind != nil {
            Text("\(message.author.name) \(message.kind == "member_left" ? settingsString("saiu do servidor.", locale: locale) : message.displayContent)")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
                .padding(.horizontal)
                .padding(.vertical, 6)
        } else {
            content
                .padding(.horizontal)
                .padding(.top, grouped ? 2 : 10)
                .padding(.bottom, 2)
                .background(mentionsMe ? Theme.brandSoft.opacity(0.6) : .clear)
                .overlay(alignment: .leading) {
                    if mentionsMe { Rectangle().fill(Theme.brand).frame(width: 3) }
                }
                .contentShape(Rectangle())
                .onLongPressGesture(perform: onActions)
                .accessibilityAction(named: Text(settingsString("Ações da mensagem", locale: locale)), onActions)
        }
    }

    private var mentionsMe: Bool {
        guard let me = app.me else { return false }
        return message.content.contains("<@\(me.id)>") || message.content.contains("<@everyone>")
    }

    private var content: some View {
        HStack(alignment: .top, spacing: 10) {
            if grouped {
                Color.clear.frame(width: 36, height: 1)
            } else {
                Button(action: onPerson) { AvatarView(user: message.author) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(String(format: settingsString("Ver perfil de %@", locale: locale), message.author.name)))
            }
            VStack(alignment: .leading, spacing: 4) {
                if let reply = message.replyTo {
                    ReplyLine(reply: reply)
                }
                if !grouped {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            authorName
                            timestamp
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: 2) {
                            authorName
                            timestamp
                        }
                    }
                }
                if !message.ownContent.isEmpty {
                    (Text(Linkify.attributed(message.displayOwnContent))
                         + Text(message.editedAt != nil ? "  " + settingsString("(editada)", locale: locale) : "")
                            .font(.caption2).foregroundColor(Theme.muted))
                }
                if let forwarded = message.forwarded {
                    ForwardedCard(forwarded: forwarded, currentChannel: chat.channel.id)
                } else if let attachments = message.attachments, !attachments.isEmpty {
                    MessageAttachments(attachments: attachments)
                }
                if let preview = message.linkPreview {
                    LinkPreviewCard(preview: preview, createdAt: message.editedAt ?? message.createdAt)
                }
                if let reactions = message.reactions, !reactions.isEmpty {
                    ReactionsBar(reactions: reactions, me: app.me?.id,
                                 canAdd: app.moderation.ownTimeout(serverId: chat.channel.serverId) == nil) { chat.toggleReaction($0, on: message) }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var authorName: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(message.author.name).font(.subheadline.bold())
            if showsProBadge { ProBadge(size: 9) }
            TimeoutPill(userId: message.author.id, serverId: chat.channel.serverId)
            if message.discordId != nil {
                Text("Discord").font(.caption2).foregroundStyle(Theme.muted)
            }
        }
    }

    /// Selo Pro ao lado do nome. Na própria mensagem vale a escolha da conta.
    private var showsProBadge: Bool {
        if let me = app.me, message.author.id == me.id { return me.showsProBadge(in: .messages) }
        return message.author.showsProBadge(in: .messages)
    }

    private var timestamp: some View {
        Text(MessageTime.format(message.createdAt, locale: locale))
            .font(.caption)
            .foregroundStyle(Theme.inkSubtle)
    }
}

private struct ReplyLine: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    let reply: ReplyPreview

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.turn.up.right").font(.caption2)
            if reply.deleted == true {
                SettingsText("Mensagem apagada").italic()
            } else if let author = reply.author, app.isBlocked(author.id) {
                SettingsText("Mensagem de alguém que você bloqueou.").italic()
            } else {
                Text(reply.author?.name ?? "").bold()
                Text(Mentions.render(reply.content ?? (reply.attachments == true ? settingsString("Anexo", locale: locale) : ""),
                                     mentions: reply.mentions ?? []))
                    .lineLimit(1)
            }
        }
        .font(.caption)
        .foregroundStyle(Theme.muted)
    }
}

private struct ReactionsBar: View {
    let reactions: [Reaction]
    let me: String?
    /// `false` de castigo: só dá para tirar a própria reação.
    let canAdd: Bool
    let toggle: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(reactions, id: \.emoji) { reaction in
                    let mine = me.map { reaction.users.contains($0) } ?? false
                    Button { toggle(reaction.emoji) } label: {
                        Text("\(reaction.emoji) \(reaction.count)")
                            .font(.footnote)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(mine ? Theme.brandSoft : Theme.raised))
                            .overlay(Capsule().stroke(mine ? Theme.brand : .clear, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(!mine && !canAdd)
                }
            }
        }
    }
}

/// Um anexo fora da grade: GIF, documento ou o que não existe mais.
struct AttachmentView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    let attachment: Attachment

    var body: some View {
        if attachment.deleted == true || attachment.unavailable == true {
            Label(settingsString("Anexo indisponível", locale: locale), systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
        } else if attachment.provider == "klipy" {
            GifPlayback(url: attachment.url, still: attachment.still, title: attachment.filename,
                        width: attachment.width, height: attachment.height)
        } else if let url = app.api.mediaURL(attachment.url) {
            DocumentCard(attachment: attachment, url: url)
        }
    }
}

private struct PendingRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    let item: ChatModel.Pending
    let chat: ChatModel

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Color.clear.frame(width: 36, height: 1)
            VStack(alignment: .leading, spacing: 4) {
                if let gif = item.gif {
                    GifArtwork(path: gif.still ?? gif.url, fallback: gif.url)
                        .aspectRatio(4 / 3, contentMode: .fit)
                        .frame(maxWidth: 96)
                        .clipShape(.rect(cornerRadius: 8))
                        .accessibilityHidden(true)
                    Label(gif.title.isEmpty ? "GIF" : gif.title, systemImage: "photo")
                        .foregroundStyle(item.failed ? .red : Theme.muted)
                } else if !item.content.isEmpty {
                    Text(item.content).foregroundStyle(item.failed ? .red : Theme.muted)
                }
                if !item.files.isEmpty { PendingAttachments(item: item) }
                if !item.failed, item.uploads.next != nil {
                    Button(settingsString("Cancelar envio", locale: locale), role: .destructive) { chat.discard(item) }
                        .font(.caption)
                }
                if let match = item.refused {
                    Text(RefusalText.why(match, server: app.servers.first { $0.id == chat.channel.serverId }?.name ?? "", locale: locale))
                        .font(.caption)
                        .foregroundStyle(Theme.dangerText)
                }
                if item.failed {
                    HStack {
                        Button(settingsString("Tentar de novo", locale: locale)) { chat.retry(item) }
                        Button(settingsString("Descartar", locale: locale), role: .destructive) { chat.discard(item) }
                    }
                    .font(.caption)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal)
        .padding(.vertical, 2)
    }
}

private struct TypingIndicator: View {
    @Environment(\.locale) private var locale
    let typists: [ChatModel.Typist]

    var body: some View {
        if !typists.isEmpty {
            label
                .font(.caption)
                .foregroundStyle(Theme.inkSubtle)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.top, 4)
        }
    }

    private var label: Text {
        let names = typists.map(\.user.name)
        switch names.count {
        case 1: return Self.bold(settingsString("%@ está digitando…", locale: locale), [names[0]])
        case 2: return Self.bold(settingsString("%@ e %@ estão digitando…", locale: locale), [names[0], names[1]])
        default: return Text(settingsString("Várias pessoas estão digitando…", locale: locale))
        }
    }

    /// Troca cada `%@` do texto por um nome em negrito.
    private static func bold(_ format: String, _ names: [String]) -> Text {
        var result = Text("")
        var rest = Substring(format)
        for name in names {
            guard let range = rest.range(of: "%@") else { break }
            result = result + Text(String(rest[..<range.lowerBound]))
                + Text(name).fontWeight(.semibold).foregroundColor(Theme.inkMuted)
            rest = rest[range.upperBound...]
        }
        return result + Text(String(rest))
    }
}

private struct Composer: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @Bindable var chat: ChatModel
    @Binding var draft: String
    var focused: FocusState<Bool>.Binding
    let showingMedia: Bool
    let toggleMedia: () -> Void
    let openAttachments: () -> Void

    @State private var link = LinkDraft()
    /// `nil` sem link, enquanto busca ou se a busca falhou.
    @State private var preview: LinkPreview?

    var body: some View {
        VStack(spacing: 0) {
            if let reply = chat.replyingTo {
                HStack {
                    (Text(settingsString("Respondendo a", locale: locale) + " ") + Text(verbatim: reply.author.name).bold())
                        .font(.caption)
                    Spacer()
                    Button { chat.replyingTo = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel(Text(settingsString("Cancelar resposta", locale: locale)))
                }
                .foregroundStyle(Theme.muted)
                .padding(.horizontal)
                .padding(.vertical, 6)
            }
            if chat.channel.readOnly == true {
                SettingsText("Este canal é somente leitura.")
                    .font(.footnote)
                    .foregroundStyle(Theme.inkSubtle)
                    .frame(maxWidth: .infinity)
                    .padding()
            } else {
                AttachmentTray(tray: chat.tray)
                if let preview, link.url != nil {
                    DraftLinkPreview(preview: preview, removed: link.removed) { link.setRemoved($0) }
                }
                HStack(alignment: .bottom, spacing: 8) {
                    GlassIconButton(symbol: "plus", label: "Anexar foto, vídeo ou documento", size: 48, action: openAttachments)
                    HStack(alignment: .bottom, spacing: 4) {
                        TextField(placeholder, text: $draft, axis: .vertical)
                            .lineLimit(1...5)
                            .focused(focused)
                            .padding(.leading, 16)
                            .padding(.vertical, 13)
                            .frame(minHeight: 48)
                            .onChange(of: draft, initial: true) { old, text in
                                link.update(text)
                                if !text.isEmpty, text != old { chat.userIsTyping() }
                            }
                        Button(action: toggleMedia) {
                            Image(systemName: showingMedia ? "keyboard" : "face.smiling")
                                .font(.system(size: 21))
                                .foregroundStyle(Theme.inkMuted)
                                .frame(width: 40, height: 40)
                        }
                        .buttonStyle(.plain)
                        .padding(.vertical, 4)
                        .padding(.trailing, canSend ? 0 : 4)
                        .accessibilityLabel(Text(settingsString(showingMedia ? "Voltar ao teclado" : "Abrir emojis e GIFs", locale: locale)))
                        if canSend {
                            GlassIconButton(symbol: "arrow.up", label: sendLabel, size: 40, tinted: true, action: send)
                                .disabled(chat.tray.preparing > 0)
                                .opacity(chat.tray.preparing > 0 ? 0.5 : 1)
                                .padding(.vertical, 4)
                                .padding(.trailing, 4)
                        }
                    }
                    .glass(in: .rect(cornerRadius: 24, style: .continuous), interactive: false)
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .padding(.bottom, 8)
                .task(id: link.url) { await loadPreview() }
            }
        }
    }

    private var canSend: Bool {
        chat.tray.count > 0 || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        link.update(draft)
        chat.send(draft, linkPreview: link.sendFlag)
        draft = ""
    }

    /// Espera a pessoa parar de digitar o link. Qualquer erro, inclusive de um
    /// servidor sem a rota, deixa o rascunho sem prévia.
    private func loadPreview() async {
        preview = nil
        guard let url = link.url else { return }
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled, let found = try? await app.api.linkPreview(url: url), !Task.isCancelled, found.kind != .loading else { return }
        preview = found
    }

    private var sendLabel: String {
        let count = chat.tray.count
        guard count > 0 else { return "Enviar" }
        return count == 1
            ? settingsString("Enviar com 1 anexo", locale: locale)
            : String(format: settingsString("Enviar com %lld anexos", locale: locale), locale: locale, Int64(count))
    }

    private var placeholder: String {
        if chat.tray.count > 0 { return settingsString("Adicionar legenda", locale: locale) }
        return chat.channel.type == .dm
            ? String(format: settingsString("Escrever para %@", locale: locale),
                     app.conversations.first { $0.channel.id == chat.channel.id }?.user.name ?? chat.channel.name)
            : String(format: settingsString("Escrever em %@", locale: locale), chat.channel.name)
    }
}

/// Horário das mensagens: "09:12" hoje, "Ontem às 17:48", "12/03 às 08:00".
enum MessageTime {
    static func format(_ date: Date, locale: Locale) -> String {
        let time = date.formatted(.dateTime.hour().minute().locale(locale))
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return time }
        let day = calendar.isDateInYesterday(date)
            ? settingsString("Ontem", locale: locale)
            : date.formatted(.dateTime.day().month(.twoDigits).locale(locale))
        return String(format: settingsString("%@ às %@", locale: locale), day, time)
    }
}
