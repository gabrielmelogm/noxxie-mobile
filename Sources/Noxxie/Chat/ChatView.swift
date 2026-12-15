import NoxxieKit
import SwiftUI
import UIKit

struct ChatView: View {
    @Environment(AppModel.self) private var app
    @Bindable var chat: ChatModel
    var title: String?

    @State private var draft = ""
    @State private var editing: Message?
    @State private var editText = ""
    @State private var confirmDelete: Message?
    @State private var showingGifPicker = false
    @FocusState private var composerFocused: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if chat.loaded && chat.hasMore {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding()
                            .onAppear { loadOlder(proxy) }
                    } else if chat.loaded {
                        ChannelStart(title: displayTitle, isDM: chat.channel.type == .dm)
                    }
                    ForEach(Array(chat.messages.enumerated()), id: \.element.id) { index, message in
                        MessageRow(
                            message: message,
                            grouped: index > 0 && continues(chat.messages[index - 1], message),
                            chat: chat,
                            onEdit: { editText = $0.content; editing = $0 },
                            onDelete: { confirmDelete = $0 },
                            onReply: { chat.replyingTo = $0; composerFocused = true }
                        )
                        .id(message.id)
                    }
                    ForEach(chat.pending) { item in
                        PendingRow(item: item, chat: chat)
                            .id(item.id)
                    }
                    Color.clear.frame(height: 4).id(Self.bottom)
                }
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: chat.messages.last?.id) { scrollToBottom(proxy) }
            .onChange(of: chat.pending.count) { scrollToBottom(proxy) }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    TypingIndicator(typists: chat.typists)
                    Composer(chat: chat, draft: $draft, focused: $composerFocused) {
                        composerFocused = false
                        showingGifPicker = true
                    }
                }
            }
        }
        .overlay { if !chat.loaded { ProgressView() } }
        .safeAreaInset(edge: .top, spacing: 0) { ConnectionBanner() }
        .navigationTitle(displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task { await chat.loadInitial() }
        .onAppear {
            app.activeChannel = chat.channel.id
            chat.markRead()
        }
        .onDisappear {
            if app.activeChannel == chat.channel.id { app.activeChannel = nil }
        }
        .alert("Editar mensagem", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("Mensagem", text: $editText)
            Button("Salvar") { if let editing { chat.edit(editing, to: editText) } }
            Button("Cancelar", role: .cancel) {}
        }
        .confirmationDialog("Apagar esta mensagem?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
            Button("Apagar", role: .destructive) { if let confirmDelete { chat.delete(confirmDelete) } }
        }
        .sheet(isPresented: $showingGifPicker) {
            GifPicker(onPick: chat.sendGif)
        }
    }

    private static let bottom = "bottom"

    private var displayTitle: String {
        title ?? (chat.channel.type == .dm ? chat.channel.name : "#\(chat.channel.name)")
    }

    /// Mesma pessoa, menos de 5 minutos depois e sem resposta: sem cabeçalho.
    private func continues(_ previous: Message, _ message: Message) -> Bool {
        previous.author.id == message.author.id
            && message.replyTo == nil
            && message.kind == nil && previous.kind == nil
            && message.createdAt.timeIntervalSince(previous.createdAt) < 5 * 60
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.bottom, anchor: .bottom) }
    }

    /// Carrega a página anterior e mantém a mensagem que estava no topo.
    private func loadOlder(_ proxy: ScrollViewProxy) {
        let anchor = chat.messages.first?.id
        Task {
            await chat.loadOlder()
            if let anchor { proxy.scrollTo(anchor, anchor: .top) }
        }
    }
}

private struct ChannelStart: View {
    let title: String
    let isDM: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(isDM ? title : "Bem-vindo a \(title)")
                .font(.title2.bold())
            Text(isDM ? "Este é o começo da conversa." : "Este é o começo do canal.")
                .foregroundStyle(Theme.muted)
        }
        .padding()
    }
}

struct MessageRow: View {
    @Environment(AppModel.self) private var app
    let message: Message
    let grouped: Bool
    let chat: ChatModel
    let onEdit: (Message) -> Void
    let onDelete: (Message) -> Void
    let onReply: (Message) -> Void

    private static let quickReactions = ["👍", "❤️", "😂", "😮", "😢", "🔥"]

    private var mine: Bool { message.author.id == app.me?.id }

    var body: some View {
        if message.kind != nil {
            Text("\(message.author.name) \(message.kind == "member_left" ? "saiu do servidor." : message.displayContent)")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
                .padding(.horizontal)
                .padding(.vertical, 6)
        } else {
            content
                .padding(.horizontal)
                .padding(.top, grouped ? 2 : 10)
                .padding(.bottom, 2)
                .background(mentionsMe ? Theme.brandSoft.opacity(0.5) : .clear)
                .contentShape(Rectangle())
                .contextMenu { menu }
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
                AvatarView(user: message.author)
            }
            VStack(alignment: .leading, spacing: 4) {
                if let reply = message.replyTo {
                    ReplyLine(reply: reply)
                }
                if !grouped {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(message.author.name).font(.subheadline.bold())
                        if message.discordId != nil {
                            Text("Discord").font(.caption2).foregroundStyle(Theme.muted)
                        }
                        Text(message.createdAt, format: .dateTime.day().month().hour().minute())
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                    }
                }
                if !message.content.isEmpty {
                    (Text(Linkify.attributed(message.displayContent))
                        + Text(message.editedAt != nil ? "  (editada)" : "").font(.caption2).foregroundColor(Theme.muted))
                        .textSelection(.enabled)
                }
                ForEach(message.attachments ?? []) { attachment in
                    AttachmentView(attachment: attachment)
                }
                if let reactions = message.reactions, !reactions.isEmpty {
                    ReactionsBar(reactions: reactions, me: app.me?.id) { chat.toggleReaction($0, on: message) }
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var menu: some View {
        if chat.channel.readOnly != true {
            Button { onReply(message) } label: { Label("Responder", systemImage: "arrowshape.turn.up.left") }
            Menu {
                ForEach(Self.quickReactions, id: \.self) { emoji in
                    Button(emoji) { chat.toggleReaction(emoji, on: message) }
                }
            } label: {
                Label("Reagir", systemImage: "face.smiling")
            }
        }
        if !message.content.isEmpty {
            Button { UIPasteboard.general.string = message.displayContent } label: { Label("Copiar texto", systemImage: "doc.on.doc") }
        }
        if mine && message.discordId == nil {
            Button { onEdit(message) } label: { Label("Editar", systemImage: "pencil") }
            Button(role: .destructive) { onDelete(message) } label: { Label("Apagar", systemImage: "trash") }
        }
    }
}

private struct ReplyLine: View {
    let reply: ReplyPreview

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.turn.up.right").font(.caption2)
            if reply.deleted == true {
                Text("Mensagem apagada").italic()
            } else {
                Text(reply.author?.name ?? "").bold()
                Text(Mentions.render(reply.content ?? (reply.attachments == true ? "Anexo" : ""), mentions: reply.mentions ?? []))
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
                }
            }
        }
    }
}

struct AttachmentView: View {
    @Environment(AppModel.self) private var app
    let attachment: Attachment

    var body: some View {
        if attachment.deleted == true || attachment.unavailable == true {
            Label("Anexo indisponível", systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
        } else if attachment.provider == "klipy" {
            GifPlayback(url: attachment.url, still: attachment.still, title: attachment.filename,
                        width: attachment.width, height: attachment.height)
        } else if attachment.isImage, let url = app.api.mediaURL(attachment.url) {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Theme.raised.overlay(ProgressView())
                    .aspectRatio(aspect, contentMode: .fit)
            }
            .frame(maxWidth: 260, maxHeight: 260, alignment: .leading)
            .clipShape(RoundedRectangle(cornerRadius: 10))
        } else if let url = app.api.mediaURL(attachment.url) {
            Link(destination: url) {
                HStack {
                    Image(systemName: "doc")
                    VStack(alignment: .leading) {
                        Text(attachment.filename).lineLimit(1)
                        Text(ByteCountFormatter.string(fromByteCount: attachment.size, countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.raised))
            }
        }
    }

    private var aspect: CGFloat {
        guard let width = attachment.width, let height = attachment.height, height > 0 else { return 4 / 3 }
        return CGFloat(width) / CGFloat(height)
    }
}

private struct PendingRow: View {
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
                } else {
                    Text(item.content).foregroundStyle(item.failed ? .red : Theme.muted)
                }
                if item.failed {
                    HStack {
                        Button("Tentar de novo") { chat.retry(item) }
                        Button("Descartar", role: .destructive) { chat.discard(item) }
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
    let typists: [ChatModel.Typist]

    var body: some View {
        if !typists.isEmpty {
            Text(label)
                .font(.caption)
                .foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .padding(.vertical, 4)
                .background(Theme.background)
        }
    }

    private var label: String {
        let names = typists.map(\.user.name)
        switch names.count {
        case 1: return "\(names[0]) está digitando…"
        case 2: return "\(names[0]) e \(names[1]) estão digitando…"
        default: return "Várias pessoas estão digitando…"
        }
    }
}

private struct Composer: View {
    @Bindable var chat: ChatModel
    @Binding var draft: String
    var focused: FocusState<Bool>.Binding
    let openGifs: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let reply = chat.replyingTo {
                HStack {
                    (Text("Respondendo a ") + Text(verbatim: reply.author.name).bold()).font(.caption)
                    Spacer()
                    Button { chat.replyingTo = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel("Cancelar resposta")
                }
                .foregroundStyle(Theme.muted)
                .padding(.horizontal)
                .padding(.vertical, 6)
            }
            if chat.channel.readOnly == true {
                Text("Este canal é somente leitura.")
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity)
                    .padding()
            } else {
                HStack(alignment: .bottom, spacing: 8) {
                    Button(action: openGifs) {
                        Text("GIF")
                            .font(.caption.bold())
                            .frame(minWidth: 44, minHeight: 36)
                            .background(Theme.raised, in: .rect(cornerRadius: 10))
                    }
                    .accessibilityLabel("Buscar e enviar GIFs")
                    TextField(placeholder, text: $draft, axis: .vertical)
                        .lineLimit(1...5)
                        .focused(focused)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 18).fill(Theme.raised))
                        .onChange(of: draft) { _, text in if !text.isEmpty { chat.userIsTyping() } }
                    Button {
                        chat.send(draft)
                        draft = ""
                    } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
                    }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Enviar")
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
            }
        }
        .background(.bar)
    }

    private var placeholder: String {
        chat.channel.type == .dm ? "Mensagem" : "Conversar em #\(chat.channel.name)"
    }
}
