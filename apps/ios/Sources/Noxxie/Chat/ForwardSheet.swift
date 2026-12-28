import NoxxieKit
import SwiftUI

/// Escolhe para onde vai uma mensagem, com um comentário opcional.
struct ForwardSheet: View {
    let message: Message
    let channel: Channel

    @Environment(AppModel.self) private var app
    @Environment(VoiceModel.self) private var voice
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var channels: [Destination]?
    /// Algum servidor não respondeu: a lista está incompleta.
    @State private var partial = false
    @State private var query = ""
    @State private var selection = ForwardSelection()
    @State private var comment = ""
    @State private var sending = false
    @State private var errors: [String] = []
    /// Quantos já receberam, somando as tentativas.
    @State private var delivered = 0

    struct Destination: Identifiable {
        let id: String
        let name: String
        var detail = ""
        var isPrivate = false
        var user: User?
    }

    var body: some View {
        GlassSheet(title: "Encaminhar") {
            source
            PillSearchField(placeholder: "Buscar pessoas e canais", text: $query).padding(.top, 14)
            if !selection.ids.isEmpty { chosen }
            destinations
            GroupFooter(text: "Se a mensagem vier de um canal privado, quem não tem acesso vê só “canal privado” como origem. Até 5 destinos.")
                .padding(.top, 8)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .presentationDetents([.large])
        .interactiveDismissDisabled(sending)
        .task { await load() }
        .onDisappear {
            if delivered > 0 { voice.notice = count("Encaminhada para %@ destino.", "Encaminhada para %@ destinos.", delivered) }
        }
    }

    private var source: some View {
        let shown = message.forwarded?.displayContent ?? message.displayContent
        let author = message.forwarded.map { $0.author } ?? message.author
        return VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: [author?.name, place].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(Theme.inkSubtle)
            Text(verbatim: shown.isEmpty ? settingsString("Mídia", locale: locale) : shown.replacingOccurrences(of: "\n", with: " "))
                .font(.subheadline)
        }
        .lineLimit(1)
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .overlay(alignment: .leading) { Rectangle().fill(Theme.fillHover).frame(width: 3) }
        .clipShape(.rect(cornerRadius: 14))
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
    }

    private var place: String {
        guard channel.type != .dm else { return settingsString("Conversa direta", locale: locale) }
        let server = app.servers.first { $0.id == channel.serverId }?.name
        return ["#\(channel.name)", server].compactMap { $0 }.joined(separator: " · ")
    }

    private var chosen: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Text(verbatim: String(format: settingsString("%@ de %@", locale: locale), "\(selection.ids.count)", "\(ForwardSelection.limit)"))
                    .font(.caption).monospacedDigit().foregroundStyle(Theme.inkSubtle)
                ForEach(all.filter { selection.contains($0.id) }) { item in
                    Button { selection.toggle(item.id) } label: {
                        HStack(spacing: 6) {
                            Text(verbatim: item.user == nil ? "#\(item.name)" : item.name).lineLimit(1)
                            Image(systemName: "xmark").font(.caption2.bold())
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.brand)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(Theme.brandSoft, in: Capsule())
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .disabled(sending)
                    .accessibilityLabel(Text(verbatim: String(format: settingsString("Tirar %@", locale: locale), item.name)))
                }
            }
            .padding(.horizontal, 4)
        }
        .padding(.top, 6)
    }

    private var people: [Destination] {
        app.conversations.filter { !app.isBlocked($0.user.id) }
            .map { Destination(id: $0.channel.id, name: $0.user.name, detail: settingsString("Conversa direta", locale: locale), user: $0.user) }
    }

    private var all: [Destination] { people + (channels ?? []) }

    private func matches(_ item: Destination) -> Bool {
        let text = query.trimmingCharacters(in: .whitespaces)
        let name = text.hasPrefix("#") ? String(text.dropFirst()) : text
        return searchMatches(item.name, name) || (item.user == nil && searchMatches(item.detail, name))
    }

    @ViewBuilder
    private var destinations: some View {
        let foundPeople = people.filter(matches)
        let foundChannels = (channels ?? []).filter(matches)
        if !foundPeople.isEmpty {
            GroupHeader("Conversas diretas")
            CardList(data: foundPeople, separatorInset: 64, row: row)
        }
        if !foundChannels.isEmpty {
            GroupHeader("Canais")
            CardList(data: foundChannels, separatorInset: 64, row: row)
        }
        if channels == nil {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 24)
        } else if foundPeople.isEmpty && foundChannels.isEmpty {
            EmptyNote(text: "Nenhum destino com esse nome.")
        }
        if partial {
            GroupFooter(text: "Alguns servidores não carregaram.")
            GlassCapsuleButton(title: "Tentar de novo") { Task { await load() } }.padding(.top, 8)
        }
    }

    private func row(_ item: Destination) -> some View {
        let selected = selection.contains(item.id)
        return Button { selection.toggle(item.id) } label: {
            HStack(spacing: 12) {
                if let user = item.user {
                    AvatarView(user: user, size: 36)
                } else {
                    Image(systemName: item.isPrivate ? "lock" : "number")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.inkMuted)
                        .frame(width: 36, height: 36)
                        .background(Theme.fill, in: .rect(cornerRadius: 12))
                        .accessibilityLabel(Text(settingsString(item.isPrivate ? "Canal privado" : "Canal", locale: locale)))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: item.name).font(.body.weight(.semibold)).lineLimit(1)
                    Text(verbatim: item.detail).font(.caption).foregroundStyle(Theme.inkSubtle).lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Theme.brand : Theme.inkSubtle)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 56)
        }
        .buttonStyle(CardRowStyle())
        .disabled(sending || (selection.isFull && !selected))
        .opacity(selection.isFull && !selected ? 0.45 : 1)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var bottomBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(errors, id: \.self) { error in
                Text(verbatim: error).font(.footnote).foregroundStyle(Theme.dangerText)
            }
            TextField(settingsString("Adicionar um comentário", locale: locale), text: $comment, axis: .vertical)
                .lineLimit(1...3)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(Theme.fill, in: .rect(cornerRadius: 22, style: .continuous))
                .disabled(sending)
                .onChange(of: comment) { _, value in
                    if value.unicodeScalars.count > ForwardSelection.maxComment { comment = ForwardSelection.comment(value) }
                }
            FilledButton(title: selection.ids.isEmpty ? "Escolha um destino"
                            : count("Encaminhar para %@ destino", "Encaminhar para %@ destinos", selection.ids.count),
                         symbol: "arrowshape.turn.up.right", enabled: !selection.ids.isEmpty, busy: sending, action: send)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Theme.sunken)
    }

    private func count(_ one: String, _ many: String, _ value: Int) -> String {
        String(format: settingsString(value == 1 ? one : many, locale: locale), "\(value)")
    }

    /// Os canais de texto de todos os servidores. Os que falham ficam de fora, com um aviso.
    private func load() async {
        let servers = app.servers
        let api = app.api
        let lists = await withTaskGroup(of: (String, [Channel]?).self) { group in
            for server in servers {
                group.addTask { (server.id, try? await api.channels(serverId: server.id)) }
            }
            var found: [String: [Channel]] = [:]
            for await (id, list) in group { found[id] = list }
            return found
        }
        guard !Task.isCancelled else { return }
        partial = lists.count < servers.count
        channels = servers.flatMap { server in
            (lists[server.id] ?? app.channels[server.id] ?? [])
                .filter { $0.type == .text && $0.readOnly != true }
                .map { Destination(id: $0.id, name: $0.name, detail: server.name, isPrivate: $0.isPrivate == true) }
        }
    }

    private func send() {
        guard !sending, !selection.ids.isEmpty else { return }
        sending = true
        errors = []
        let text = ForwardSelection.comment(comment)
        let targets = selection.targets(comment: text)
        Task {
            defer { sending = false }
            do {
                let results = try await app.api.forwardMessage(channelId: message.channelId, messageId: message.id, to: targets, comment: text)
                let names = Dictionary(all.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
                delivered += selection.settle(results)
                errors = results.compactMap { result in
                    result.error.map { String(format: settingsString("Não foi para %@: %@", locale: locale), names[result.channelId] ?? "", $0) }
                }
                if errors.isEmpty { dismiss() }
            } catch APIError.unauthorized {
                await app.endSession()
            } catch {
                errors = [error.localizedDescription]
            }
        }
    }
}
