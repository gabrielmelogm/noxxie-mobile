import NoxxieKit
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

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
                if app.me?.termsPending == true { TermsView() } else { MainTabs() }
            case .offline(let reason):
                OfflineView(reason: reason)
            }
        }
        .alert(settingsString("Algo deu errado", locale: locale),
               isPresented: Binding(get: { app.alert != nil }, set: { if !$0 { app.alert = nil } })) {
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
    @Environment(\.locale) private var locale
    @State private var showingSettings = false
    @State private var tabBeforeSettings: AppModel.Tab = .servers

    var body: some View {
        tabs
            .overlay(alignment: .top) { NoticeBanner() }
            .fullScreenCover(isPresented: $showingSettings, onDismiss: restoreTabAfterSettings) {
                SettingsView {
                    restoreTabAfterSettings()
                    showingSettings = false
                }
            }
            .onChange(of: app.tab, initial: true) { previous, selected in
                guard selected == .profile else { return }
                if previous != .profile { tabBeforeSettings = previous }
                showingSettings = true
            }
            .sheet(isPresented: Binding(
                get: { voice.showingCall && voice.inCall },
                set: { voice.showingCall = $0 }
            )) {
                CallView()
            }
            .alert(
                settingsString("Chamada", locale: locale),
                isPresented: Binding(get: { voice.ring != nil }, set: { _ in }),
                presenting: voice.ring
            ) { _ in
                Button(settingsString("Entrar", locale: locale)) { voice.acceptRing() }
                Button(settingsString("Recusar", locale: locale), role: .cancel) { voice.declineRing() }
            } message: { ring in
                Text(String(format: settingsString("%@ está chamando você para %@ em %@.", locale: locale),
                            ring.caller.name, ring.channelName, ring.serverName))
            }
            .onChange(of: scenePhase) { _, phase in
                // O iOS derruba o WebSocket em segundo plano; ao voltar, atualiza.
                if phase == .active {
                    Task { await app.reload() }
                    Task { await PushNotifications.shared.sync(requestPermission: false) }
                }
                if phase == .background { voice.suspendCamera() }
            }
    }

    @ViewBuilder
    private var tabs: some View {
        @Bindable var app = app
        if #available(iOS 18, *) {
            TabView(selection: $app.tab) {
                Tab(settingsString("Servidores", locale: locale), systemImage: "square.grid.2x2.fill", value: .servers) {
                    ServersView()
                }
                Tab(settingsString("Mensagens", locale: locale), systemImage: "bubble.left.and.bubble.right.fill", value: .conversations) {
                    ConversationsView()
                }
                .badge(unreadMessages)
                Tab(settingsString("Amigos", locale: locale), systemImage: "person.2.fill", value: .friends) {
                    FriendsView()
                }
                .badge(app.friends.incoming.count)
                Tab(settingsString("Você", locale: locale), systemImage: "person.crop.circle.fill", value: .profile) {
                    Color.clear
                }
            }
        } else {
            TabView(selection: $app.tab) {
                ServersView()
                    .tabItem { Label { SettingsText("Servidores") } icon: { Image(systemName: "square.grid.2x2") } }
                    .tag(AppModel.Tab.servers)
                ConversationsView()
                    .tabItem { Label { SettingsText("Mensagens") } icon: { Image(systemName: "bubble.left.and.bubble.right") } }
                    .badge(unreadMessages)
                    .tag(AppModel.Tab.conversations)
                FriendsView()
                    .tabItem { Label { SettingsText("Amigos") } icon: { Image(systemName: "person.2") } }
                    .badge(app.friends.incoming.count)
                    .tag(AppModel.Tab.friends)
                Color.clear
                    .tabItem { Label { SettingsText("Você") } icon: { Image(systemName: "person.crop.circle") } }
                    .tag(AppModel.Tab.profile)
            }
        }
    }

    private func restoreTabAfterSettings() {
        if app.tab == .profile { app.tab = tabBeforeSettings }
    }

    private var unreadMessages: Int {
        app.conversations.reduce(0) { $0 + app.unreadCount(channelId: $1.channel.id) }
    }
}

struct OfflineView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    let reason: String

    var body: some View {
        ContentUnavailableView {
            Label(settingsString("Sem conexão", locale: locale), systemImage: "wifi.slash")
        } description: {
            Text(reason)
        } actions: {
            Button(settingsString("Tentar de novo", locale: locale)) { Task { await app.bootstrap() } }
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
                SettingsText("Reconectando…").font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, 14)
            .frame(height: 30)
            .glass(in: Capsule(), interactive: false)
            .padding(.bottom, 6)
        }
    }
}
