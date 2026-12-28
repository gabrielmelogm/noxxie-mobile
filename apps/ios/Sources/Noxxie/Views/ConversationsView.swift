import NoxxieKit
import SwiftUI

struct ConversationsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var path = NavigationPath()
    @State private var query = ""

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    LargeTitle(title: "Mensagens")
                    PillSearchField(placeholder: "Encontrar conversa", text: $query)
                        .padding(.bottom, 16)
                    if !filtered.isEmpty {
                        CardList(data: filtered, separatorInset: 72) { conversation in
                            NavigationLink(value: conversation.channel) {
                                ConversationRow(conversation: conversation)
                            }
                            .buttonStyle(CardRowStyle())
                        }
                    } else if !app.conversations.isEmpty {
                        EmptyNote(text: "Nenhuma conversa com esse nome.")
                    } else {
                        EmptyNote(text: "Abra uma conversa pela aba Amigos.")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await app.reloadConversations() }
            .withCallBar()
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    GlassNavBar {
                        Spacer()
                    } trailing: {
                        GlassIconButton(symbol: "magnifyingglass", label: "Buscar mensagens") { path.append(SearchRoute()) }
                        GlassIconButton(symbol: "square.and.pencil", label: "Nova mensagem") {
                            app.tab = .friends
                        }
                    }
                    ConnectionBanner()
                }
            }
            .glassScreen()
            .navigationDestination(for: SearchRoute.self) { _ in SearchView { path.append($0) } }
            .navigationDestination(for: Channel.self) { channel in
                ChatView(chat: app.chat(for: channel), title: title(of: channel))
            }
            .onAppear { app.watch(serverId: nil) }
        }
    }

    private var filtered: [Conversation] {
        app.conversations.filter { searchMatches($0.user.name, query) }
    }

    private func title(of channel: Channel) -> String {
        app.conversations.first { $0.channel.id == channel.id }?.user.name ?? channel.name
    }
}

private struct ConversationRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    let conversation: Conversation

    var body: some View {
        let unread = app.unreadCount(channelId: conversation.channel.id)
        HStack(spacing: 12) {
            AvatarView(user: conversation.user, size: 44, status: status)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(conversation.user.name)
                        .font(.system(size: 17, weight: unread > 0 ? .bold : .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let last = conversation.lastMessage {
                        Text(ShortTime.format(last.createdAt, locale: locale))
                            .font(.footnote)
                            .foregroundStyle(unread > 0 ? Theme.brand : Theme.inkSubtle)
                    }
                }
                HStack(spacing: 8) {
                    Text(preview)
                        .font(.subheadline)
                        .foregroundStyle(unread > 0 ? .white : Theme.inkSubtle)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    CountBadge(count: unread)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 72)
    }

    private var status: PresenceStatus? {
        app.friends.friends.first { $0.user.id == conversation.user.id }?.status
    }

    private var preview: String {
        guard let last = conversation.lastMessage else { return settingsString("Diga oi!", locale: locale) }
        let content = last.content.isEmpty ? settingsString("Anexo", locale: locale) : Mentions.render(last.content, mentions: [])
        return last.authorId == app.me?.id ? String(format: settingsString("Você: %@", locale: locale), content) : content
    }
}

/// Horário curto das listas e mensagens: "10:40", "Ontem", "Seg", "12/03".
enum ShortTime {
    static func format(_ date: Date, locale: Locale, calendar: Calendar = .current, now: Date = .now) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(.dateTime.hour().minute().locale(locale))
        }
        if calendar.isDateInYesterday(date) { return settingsString("Ontem", locale: locale) }
        if let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day,
           days < 7 {
            return date.formatted(.dateTime.weekday(.abbreviated).locale(locale)).capitalized(with: locale)
        }
        return date.formatted(.dateTime.day().month(.twoDigits).locale(locale))
    }
}
