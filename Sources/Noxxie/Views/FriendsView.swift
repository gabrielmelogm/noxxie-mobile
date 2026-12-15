import NoxxieKit
import SwiftUI

struct FriendsView: View {
    @Environment(AppModel.self) private var app
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if !app.friends.incoming.isEmpty {
                    Section("Pedidos recebidos") {
                        ForEach(app.friends.incoming) { request in
                            HStack(spacing: 12) {
                                AvatarView(user: request.user)
                                Text(request.user.name)
                                Spacer()
                                Button {
                                    Task {
                                        _ = await app.attempt { try await app.api.acceptFriend(userId: request.user.id) }
                                        await app.reloadFriends()
                                    }
                                } label: { Image(systemName: "checkmark.circle.fill").font(.title2) }
                                    .accessibilityLabel("Aceitar")
                                Button {
                                    Task {
                                        _ = await app.attempt { try await app.api.removeFriend(userId: request.user.id) }
                                        await app.reloadFriends()
                                    }
                                } label: { Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(Theme.muted) }
                                    .accessibilityLabel("Recusar")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                Section("Amigos — \(online.count) online") {
                    ForEach(sorted) { friend in
                        Button {
                            Task {
                                if let conversation = await app.openConversation(with: friend.user) {
                                    path.append(conversation.channel)
                                }
                            }
                        } label: {
                            HStack(spacing: 12) {
                                AvatarView(user: friend.user, status: friend.status)
                                VStack(alignment: .leading) {
                                    Text(friend.user.name).foregroundStyle(.primary)
                                    Text(Theme.statusLabel(friend.status))
                                        .font(.caption)
                                        .foregroundStyle(Theme.muted)
                                }
                                Spacer()
                                Image(systemName: "bubble.left").foregroundStyle(Theme.muted)
                            }
                        }
                    }
                }
                if !app.friends.outgoing.isEmpty {
                    Section("Pedidos enviados") {
                        ForEach(app.friends.outgoing) { request in
                            HStack(spacing: 12) {
                                AvatarView(user: request.user)
                                Text(request.user.name)
                            }
                            .swipeActions {
                                Button("Cancelar", role: .destructive) {
                                    Task {
                                        _ = await app.attempt { try await app.api.removeFriend(userId: request.user.id) }
                                        await app.reloadFriends()
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Amigos")
            .navigationDestination(for: Channel.self) { channel in
                ChatView(chat: app.chat(for: channel), title: app.conversations.first { $0.channel.id == channel.id }?.user.name)
            }
            .refreshable { await app.reloadFriends() }
        }
    }

    private var online: [Friend] { app.friends.friends.filter { $0.status != .offline } }

    /// Online primeiro, depois por nome.
    private var sorted: [Friend] {
        app.friends.friends.sorted {
            ($0.status == .offline ? 1 : 0, $0.user.name.lowercased()) < ($1.status == .offline ? 1 : 0, $1.user.name.lowercased())
        }
    }
}
