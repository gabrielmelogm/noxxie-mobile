import NoxxieKit
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            switch app.phase {
            case .loading:
                ZStack {
                    Theme.background.ignoresSafeArea()
                    NoxxieLogo(size: 72)
                }
            case .signedOut:
                LoginView()
            case .signedIn:
                MainTabs()
            case .offline(let reason):
                OfflineView(reason: reason)
            }
        }
        .alert("Algo deu errado", isPresented: Binding(get: { app.alert != nil }, set: { if !$0 { app.alert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(app.alert ?? "")
        }
    }
}

struct MainTabs: View {
    @Environment(AppModel.self) private var app
    @Environment(VoiceModel.self) private var voice
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        tabs
            .overlay(alignment: .top) { NoticeBanner() }
            .sheet(isPresented: Binding(
                get: { voice.showingCall && voice.inCall },
                set: { voice.showingCall = $0 }
            )) {
                CallView()
            }
            .alert(
                "Chamada",
                isPresented: Binding(get: { voice.ring != nil }, set: { _ in }),
                presenting: voice.ring
            ) { _ in
                Button("Entrar") { voice.acceptRing() }
                Button("Recusar", role: .cancel) { voice.declineRing() }
            } message: { ring in
                Text("\(ring.caller.name) está chamando você para \(ring.channelName) em \(ring.serverName).")
            }
            .onChange(of: scenePhase) { _, phase in
                // O iOS derruba o WebSocket em segundo plano; ao voltar, atualiza.
                if phase == .active { Task { await app.reload() } }
            }
    }

    @ViewBuilder
    private var tabs: some View {
        @Bindable var app = app
        if #available(iOS 18, *) {
            TabView(selection: $app.tab) {
                Tab("Servidores", systemImage: "square.grid.2x2.fill", value: .servers) {
                    ServersView().withCallBar()
                }
                Tab("Mensagens", systemImage: "bubble.left.and.bubble.right.fill", value: .conversations) {
                    ConversationsView().withCallBar()
                }
                .badge(unreadMessages)
                Tab("Amigos", systemImage: "person.2.fill", value: .friends) {
                    FriendsView().withCallBar()
                }
                .badge(app.friends.incoming.count)
                Tab("Você", systemImage: "person.crop.circle.fill", value: .profile) {
                    ProfileView().withCallBar()
                }
            }
        } else {
            TabView(selection: $app.tab) {
                ServersView()
                    .withCallBar()
                    .tabItem { Label("Servidores", systemImage: "square.grid.2x2") }
                    .tag(AppModel.Tab.servers)
                ConversationsView()
                    .withCallBar()
                    .tabItem { Label("Mensagens", systemImage: "bubble.left.and.bubble.right") }
                    .badge(unreadMessages)
                    .tag(AppModel.Tab.conversations)
                FriendsView()
                    .withCallBar()
                    .tabItem { Label("Amigos", systemImage: "person.2") }
                    .badge(app.friends.incoming.count)
                    .tag(AppModel.Tab.friends)
                ProfileView()
                    .withCallBar()
                    .tabItem { Label("Você", systemImage: "person.crop.circle") }
                    .tag(AppModel.Tab.profile)
            }
        }
    }

    private var unreadMessages: Int {
        app.conversations.reduce(0) { $0 + app.unreadCount(channelId: $1.channel.id) }
    }
}

struct OfflineView: View {
    @Environment(AppModel.self) private var app
    let reason: String

    var body: some View {
        ContentUnavailableView {
            Label("Sem conexão", systemImage: "wifi.slash")
        } description: {
            Text(reason)
        } actions: {
            Button("Tentar de novo") { Task { await app.bootstrap() } }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Theme.onBrand)
        }
    }
}

extension View {
    /// A barra da chamada em andamento, acima das abas.
    func withCallBar() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { CallBar() }
    }
}

/// Aviso fino no topo quando o realtime caiu.
struct ConnectionBanner: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if !app.connected {
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini)
                Text("Reconectando…").font(.footnote)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(Theme.raised)
        }
    }
}
