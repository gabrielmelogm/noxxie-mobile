import NoxxieKit
import SwiftUI

struct ServersView: View {
    @Environment(AppModel.self) private var app
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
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
            .listStyle(.insetGrouped)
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
        .onChange(of: app.openingServer) { _, server in
            // Tocou numa notificação de sala de voz: abre o servidor dela.
            guard let server else { return }
            path = NavigationPath([server])
            app.openingServer = nil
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
                Section("Canais de voz") {
                    ForEach(voice) { channel in
                        VoiceChannelRow(channel: channel)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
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

/// Canal de voz: toque para entrar; mostra quem está dentro.
struct VoiceChannelRow: View {
    @Environment(VoiceModel.self) private var call
    let channel: Channel

    var body: some View {
        let people = call.rooms[channel.id] ?? []
        let here = call.channel?.id == channel.id
        Button {
            Task { await call.join(channel) }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: channel.isPrivate == true ? "lock" : "speaker.wave.2")
                        .foregroundStyle(here ? Theme.brand : Theme.muted)
                    Text(channel.name)
                    Spacer()
                    if here {
                        Text("Na chamada").font(.caption).foregroundStyle(Theme.brand)
                    }
                }
                ForEach(people) { person in
                    HStack(spacing: 8) {
                        AvatarView(user: person.user, size: 22)
                        Text(person.user.name).font(.subheadline).foregroundStyle(Theme.muted)
                        Spacer()
                        Group {
                            if person.muted { Image(systemName: "mic.slash.fill") }
                            if person.deafened { Image(systemName: "speaker.slash.fill") }
                            if person.screen { Image(systemName: "display") }
                            if person.camera == true { Image(systemName: "video.fill") }
                        }
                        .font(.caption2)
                        .foregroundStyle(Theme.muted)
                    }
                    .padding(.leading, 28)
                }
            }
        }
        .foregroundStyle(.primary)
        .accessibilityHint(here ? "Abrir a chamada" : "Entrar na chamada")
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
