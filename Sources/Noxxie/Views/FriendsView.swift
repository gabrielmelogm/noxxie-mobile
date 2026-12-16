import NoxxieKit
import SwiftUI

struct FriendsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var path = NavigationPath()
    @State private var filter: Filter = .online
    @State private var adding = false

    enum Filter: Hashable { case online, all, requests }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    LargeTitle(title: "Amigos")
                    SettingsSegments(options: [
                        (.online, String(format: settingsString("Online · %lld", locale: locale), locale: locale, online.count)),
                        (.all, String(format: settingsString("Todos · %lld", locale: locale), locale: locale, app.friends.friends.count)),
                        (.requests, pending > 0
                            ? String(format: settingsString("Pedidos · %lld", locale: locale), locale: locale, pending)
                            : settingsString("Pedidos", locale: locale)),
                    ], selection: $filter)
                    if filter == .requests {
                        requests
                    } else {
                        friendList
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .refreshable { await app.reloadFriends() }
            .withCallBar()
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    GlassNavBar {
                        Spacer()
                    } trailing: {
                        GlassIconButton(symbol: "person.badge.plus", label: "Adicionar amigo") { adding = true }
                    }
                    ConnectionBanner()
                }
            }
            .glassScreen()
            .sheet(isPresented: $adding) { AddFriendSheet() }
            .navigationDestination(for: Channel.self) { channel in
                ChatView(chat: app.chat(for: channel), title: app.conversations.first { $0.channel.id == channel.id }?.user.name)
            }
        }
    }

    @ViewBuilder
    private var friendList: some View {
        let list = filter == .online ? online : sorted
        if list.isEmpty {
            EmptyNote(text: filter == .online ? "Ninguém online agora." : "Você ainda não tem amigos por aqui.")
        } else {
            GroupHeader(filter == .online ? "Online agora" : "Todos os amigos")
            CardList(data: list, separatorInset: 72) { friend in
                FriendRow(friend: friend) { open(friend.user) }
            }
        }
    }

    @ViewBuilder
    private var requests: some View {
        if !app.friends.incoming.isEmpty {
            GroupHeader("Recebidos")
            CardList(data: app.friends.incoming, separatorInset: 72) { request in
                RequestRow(user: request.user, note: settingsString("Quer ser seu amigo", locale: locale)) {
                    GlassIconButton(symbol: "checkmark", label: "Aceitar", size: 40, tinted: true) {
                        respond { try await app.api.acceptFriend(userId: request.user.id) }
                    }
                    GlassIconButton(symbol: "xmark", label: "Recusar", size: 40) {
                        respond { try await app.api.removeFriend(userId: request.user.id) }
                    }
                }
            }
        }
        if !app.friends.outgoing.isEmpty {
            GroupHeader("Enviados")
            CardList(data: app.friends.outgoing, separatorInset: 72) { request in
                RequestRow(user: request.user, note: settingsString("Pedido enviado", locale: locale)) {
                    GlassCapsuleButton(title: "Cancelar") {
                        respond { try await app.api.removeFriend(userId: request.user.id) }
                    }
                }
            }
        }
        if pending == 0 {
            EmptyNote(text: "Nenhum pedido de amizade por enquanto.")
            GlassCapsuleButton(title: "Adicionar amigo", tinted: true) { adding = true }
                .frame(maxWidth: .infinity)
                .padding(.top, 16)
        }
    }

    private var pending: Int { app.friends.incoming.count + app.friends.outgoing.count }

    private var online: [Friend] { sorted.filter { $0.status != .offline } }

    /// Online primeiro, depois por nome.
    private var sorted: [Friend] {
        app.friends.friends.sorted {
            ($0.status == .offline ? 1 : 0, $0.user.name.lowercased()) < ($1.status == .offline ? 1 : 0, $1.user.name.lowercased())
        }
    }

    private func open(_ user: User) {
        Task {
            if let conversation = await app.openConversation(with: user) {
                path.append(conversation.channel)
            }
        }
    }

    private func respond(_ operation: @escaping @Sendable () async throws -> Void) {
        Task {
            _ = await app.attempt(operation)
            await app.reloadFriends()
        }
    }
}

private struct FriendRow: View {
    @Environment(AppModel.self) private var app
    @Environment(VoiceModel.self) private var voice
    @Environment(\.locale) private var locale
    let friend: Friend
    let message: () -> Void

    var body: some View {
        let room = voiceRoom
        HStack(spacing: 12) {
            AvatarView(user: friend.user, size: 44, status: friend.status)
            VStack(alignment: .leading, spacing: 1) {
                Text(friend.user.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                Group {
                    if let room {
                        Text(String(format: settingsString("Em %@", locale: locale), room.name))
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.successText)
                    } else {
                        SettingsText(Theme.statusLabel(friend.status)).foregroundStyle(Theme.inkSubtle)
                    }
                }
                .font(.footnote)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            GlassIconButton(symbol: "bubble.left", label: String(format: settingsString("Mensagem para %@", locale: locale), friend.user.name),
                            size: 40, action: message)
            if let room, room.id != voice.channel?.id {
                GlassIconButton(symbol: "headphones", label: String(format: settingsString("Entrar na sala de %@", locale: locale), friend.user.name),
                                size: 40) {
                    Task { await voice.join(room) }
                }
            } else if voice.inCall, room == nil {
                GlassIconButton(symbol: "phone.arrow.up.right", label: String(format: settingsString("Chamar %@ para a sala", locale: locale), friend.user.name),
                                size: 40) {
                    voice.ring(friend.user)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 68)
    }

    /// A sala de voz em que a pessoa está, se o app conhece o canal.
    private var voiceRoom: Channel? {
        guard let id = voice.room(of: friend.user.id) else { return nil }
        return app.channels.values.lazy.flatMap { $0 }.first { $0.id == id }
    }
}

private struct RequestRow<Actions: View>: View {
    let user: User
    let note: String
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(user: user, size: 44)
            VStack(alignment: .leading, spacing: 1) {
                Text(user.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                Text(note).font(.footnote).foregroundStyle(Theme.inkSubtle).lineLimit(1)
            }
            Spacer(minLength: 8)
            actions()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 72)
    }
}
