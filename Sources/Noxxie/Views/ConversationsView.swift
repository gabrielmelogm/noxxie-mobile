import NoxxieKit
import SwiftUI

struct ConversationsView: View {
    @Environment(AppModel.self) private var app
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            List(app.conversations) { conversation in
                NavigationLink(value: conversation.channel) {
                    HStack(spacing: 12) {
                        AvatarView(user: conversation.user, size: 44, status: status(of: conversation.user))
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(conversation.user.name).font(.headline)
                                Spacer()
                                if let last = conversation.lastMessage {
                                    Text(last.createdAt, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                                        .font(.caption)
                                        .foregroundStyle(Theme.muted)
                                }
                            }
                            HStack {
                                Text(preview(conversation))
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.muted)
                                    .lineLimit(1)
                                Spacer()
                                UnreadBadge(count: app.unreadCount(channelId: conversation.channel.id))
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .overlay {
                if app.conversations.isEmpty {
                    ContentUnavailableView("Nenhuma conversa", systemImage: "bubble.left.and.bubble.right",
                                           description: Text("Abra uma conversa pela aba Amigos."))
                }
            }
            .navigationTitle("Mensagens")
            .navigationDestination(for: Channel.self) { channel in
                ChatView(chat: app.chat(for: channel), title: title(of: channel))
            }
            .refreshable { await app.reloadConversations() }
            .safeAreaInset(edge: .top, spacing: 0) { ConnectionBanner() }
            .onAppear { app.watch(serverId: nil) }
        }
    }

    private func title(of channel: Channel) -> String {
        app.conversations.first { $0.channel.id == channel.id }?.user.name ?? channel.name
    }

    private func status(of user: User) -> PresenceStatus? {
        app.friends.friends.first { $0.user.id == user.id }?.status
    }

    private func preview(_ conversation: Conversation) -> String {
        guard let last = conversation.lastMessage else { return "Diga oi!" }
        let content = last.content.isEmpty ? "Anexo" : Mentions.render(last.content, mentions: [])
        return last.authorId == app.me?.id ? "Você: \(content)" : content
    }
}
