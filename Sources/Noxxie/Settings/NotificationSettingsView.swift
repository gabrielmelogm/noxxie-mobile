import SwiftUI
import UserNotifications

struct NotificationSettingsView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(PushNotifications.allowedKey) private var allowed = true
    @AppStorage(PushNotifications.voiceJoinKey) private var voiceJoin = true
    @AppStorage(PushNotifications.messageSoundKey) private var messageSound = true
    @State private var systemStatus: UNAuthorizationStatus?
    @State private var updating = false

    var body: some View {
        SettingsPage("Notificações") {
            VStack(alignment: .leading, spacing: 8) {
                SettingsGroup {
                    toggle("Permitir notificações", subtitle: "Avisos de salas de voz fora do app", isOn: masterSwitch)
                        .disabled(updating || systemStatus == nil)
                }
                if systemStatus == .denied {
                    SettingsNote("As notificações estão desativadas nos Ajustes do iPhone.")
                    Button {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    } label: {
                        SettingsText("Abrir Ajustes do iPhone").font(.footnote.bold()).padding(.horizontal, 14)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                SettingsGroup("Avisos") {
                    toggle("Sons de mensagem", subtitle: "Toca um som para mensagens diretas e menções com o app aberto.", isOn: $messageSound)
                    SettingsDivider()
                    toggle("Avisar quando alguém entra na sala de voz",
                           subtitle: "Para salas que você pode acessar, quando estiver fora de uma chamada.", isOn: $voiceJoin)
                        .disabled(!allowed || systemStatus == .denied)
                }
                SettingsNote("O estilo dos avisos (banner, tela bloqueada, resumo) é ajustado nos Ajustes do iPhone.")
            }
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await refresh() }
        }
        .onChange(of: voiceJoin) { _, _ in
            Task { await PushNotifications.shared.sync() }
        }
    }

    private var masterSwitch: Binding<Bool> {
        Binding {
            allowed && systemStatus != .denied && systemStatus != .notDetermined
        } set: { enabled in
            if enabled, systemStatus == .denied {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                allowed = true
                return
            }
            allowed = enabled
            updating = true
            Task {
                if enabled, systemStatus == .notDetermined {
                    _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                }
                await PushNotifications.shared.sync()
                await refresh()
                updating = false
            }
        }
    }

    private func refresh() async {
        systemStatus = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private func toggle(_ title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                SettingsText(title).font(.callout)
                SettingsText(subtitle).font(.caption).foregroundStyle(Theme.muted)
            }
        }
        .tint(Theme.brand)
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(minHeight: 55)
    }
}
