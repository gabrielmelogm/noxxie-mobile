import NoxxieKit
import SwiftUI

struct ProfileView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("presence") private var presence = PresenceStatus.online.rawValue
    @AppStorage(PushNotifications.voiceJoinKey) private var voiceJoin = true
    @State private var confirmSignOut = false

    var body: some View {
        NavigationStack {
            List {
                if let me = app.me {
                    Section {
                        HStack(spacing: 16) {
                            AvatarView(user: me, size: 64, status: PresenceStatus(rawValue: presence))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(me.name).font(.title3.bold())
                                if let pronouns = me.pronouns, !pronouns.isEmpty {
                                    Text(pronouns).foregroundStyle(Theme.muted)
                                }
                                if let email = me.email {
                                    Text(email).font(.caption).foregroundStyle(Theme.muted)
                                }
                            }
                        }
                        .padding(.vertical, 6)
                        if let bio = me.bio, !bio.isEmpty {
                            Text(bio)
                        }
                    }
                }
                Section("Status") {
                    Picker("Status", selection: $presence) {
                        ForEach([PresenceStatus.online, .idle, .dnd], id: \.self) { status in
                            Label {
                                Text(Theme.statusLabel(status))
                            } icon: {
                                Circle().fill(Theme.status(status)).frame(width: 10, height: 10)
                            }
                            .tag(status.rawValue)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section {
                    Toggle("Entradas em salas de voz", isOn: $voiceJoin)
                } header: {
                    Text("Notificações")
                } footer: {
                    Text("Avisa quando alguém de um servidor seu entra numa sala de voz e você não está em uma chamada, mesmo com o app fechado.")
                }
                Section {
                    LabeledContent("Conexão", value: app.connected ? "Conectado" : "Reconectando…")
                    LabeledContent("Versão", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                }
                Section {
                    Button("Sair", role: .destructive) { confirmSignOut = true }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Você")
            .onChange(of: voiceJoin) { _, enabled in
                Task {
                    if enabled { await PushNotifications.shared.enable() } else { await PushNotifications.shared.disable() }
                }
            }
            .onChange(of: presence) { _, value in
                if let status = PresenceStatus(rawValue: value) { app.setPresence(status) }
            }
            .onChange(of: app.connected) { _, connected in
                // O status escolhido vale por conexão: reenviado ao reconectar.
                if connected, let status = PresenceStatus(rawValue: presence), status != .online { app.setPresence(status) }
            }
            .confirmationDialog("Sair da sua conta?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sair", role: .destructive) { Task { await app.signOut() } }
            }
        }
    }
}
