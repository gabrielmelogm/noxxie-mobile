import NoxxieKit
import SwiftUI

struct ServersView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        NavigationStack {
            List(app.servers) { server in
                NavigationLink(value: server) {
                    HStack(spacing: 12) {
                        ServerIcon(server: server)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(server.name).font(.headline)
                            if let online = server.onlineCount, let members = server.memberCount {
                                Text("\(online) online · \(members) membros")
                                    .font(.caption)
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                        Spacer()
                        UnreadBadge(count: app.unreadCount(serverId: server.id))
                    }
                }
            }
            .overlay {
                if app.servers.isEmpty {
                    ContentUnavailableView("Nenhum servidor", systemImage: "square.grid.2x2",
                                           description: Text("Crie ou entre em servidores pelo app do computador."))
                }
            }
            .navigationTitle("Servidores")
            .navigationDestination(for: Server.self) { ChannelsView(server: $0) }
            .navigationDestination(for: Channel.self) { ChatView(chat: app.chat(for: $0)) }
            .refreshable { await app.reload() }
            .safeAreaInset(edge: .top, spacing: 0) { ConnectionBanner() }
        }
    }
}

struct ChannelsView: View {
    @Environment(AppModel.self) private var app
    let server: Server

    private var channels: [Channel] { app.channels[server.id] ?? [] }

    var body: some View {
        List {
            let text = channels.filter { $0.type == .text }
            let voice = channels.filter { $0.type == .voice }
            if !text.isEmpty {
                Section("Canais de texto") {
                    ForEach(text) { channel in
                        NavigationLink(value: channel) {
                            HStack {
                                Image(systemName: channel.isPrivate == true ? "lock" : "number")
                                    .foregroundStyle(Theme.muted)
                                Text(channel.name)
                                    .fontWeight(app.unreadCount(channelId: channel.id) > 0 ? .semibold : .regular)
                                Spacer()
                                if channel.mute != nil {
                                    Image(systemName: "bell.slash").foregroundStyle(Theme.muted)
                                }
                                UnreadBadge(count: app.unreadCount(channelId: channel.id))
                            }
                        }
                    }
                }
            }
            if !voice.isEmpty {
                Section {
                    ForEach(voice) { channel in
                        Label(channel.name, systemImage: "speaker.wave.2")
                            .foregroundStyle(Theme.muted)
                    }
                } header: {
                    Text("Canais de voz")
                } footer: {
                    Text("Chamadas de voz e compartilhamento de tela ainda não chegaram ao iPhone.")
                }
            }
        }
        .overlay {
            if channels.isEmpty { ProgressView() }
        }
        .navigationTitle(server.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            app.watch(serverId: server.id)
            await app.loadChannels(serverId: server.id)
        }
        .refreshable { await app.loadChannels(serverId: server.id) }
    }
}

struct UnreadBadge: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text(count >= 100 ? "99+" : "\(count)")
                .font(.caption2.bold())
                .foregroundStyle(Theme.onBrand)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(Theme.brand))
        }
    }
}
