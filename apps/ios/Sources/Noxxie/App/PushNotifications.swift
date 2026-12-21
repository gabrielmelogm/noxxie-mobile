import NoxxieKit
import AudioToolbox
import UIKit
import UserNotifications

/// Notificações push: o mesmo aviso do desktop quando alguém entra numa sala
/// de voz de um servidor em comum. Quem decide quem recebe é a API (só quem
/// vê a sala e não está numa chamada, em "não perturbe" ou com o canal
/// silenciado); o app registra o token e mostra o aviso, aberto ou fechado.
@MainActor
final class PushNotifications {
    static let shared = PushNotifications()

    /// Preferência deste aparelho, como `voiceJoin` nas configurações do desktop.
    static let voiceJoinKey = "notifications.voiceJoin"
    static let allowedKey = "notifications.allowed"
    static let messageSoundKey = "notifications.messageSound"
    private static let tokenKey = "notifications.deviceToken"

    private weak var app: AppModel?
    private var token = UserDefaults.standard.string(forKey: tokenKey)
    private var update: Task<Void, Never>?

    private var wantsVoicePush: Bool {
        (UserDefaults.standard.object(forKey: Self.allowedKey) as? Bool ?? true)
            && (UserDefaults.standard.object(forKey: Self.voiceJoinKey) as? Bool ?? true)
    }

    func attach(_ app: AppModel) { self.app = app }

    func sync(requestPermission: Bool = true) async {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        if wantsVoicePush, requestPermission, status == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
        let allowed = await Self.systemAllowsPush()
        if wantsVoicePush && allowed {
            UIApplication.shared.registerForRemoteNotifications()
        }
        await syncToken()
    }

    /// O iOS deu (ou renovou) o token: registra na API com a sessão atual.
    /// Roda a cada abertura do app; a API só atualiza a linha do aparelho.
    func received(token: String) {
        self.token = token
        UserDefaults.standard.set(token, forKey: Self.tokenKey)
        Task { await syncToken() }
    }

    private func syncToken() async {
        let previous = update
        let next = Task { [weak self] in
            await previous?.value
            guard let self, let token, let app, app.phase == .signedIn else { return }
            let allowed = await Self.systemAllowsPush()
            guard app.phase == .signedIn else { return }
            do {
                if wantsVoicePush && allowed {
                    let environment = PushEnvironment.from(provisioningProfile: Self.provisioningProfile)
                    try await app.api.registerPushDevice(token: token, environment: environment)
                } else {
                    try await app.api.unregisterPushDevice(token: token)
                }
            } catch {
                print("Não foi possível atualizar as notificações push: \(error)")
            }
        }
        update = next
        await next.value
    }

    static func systemAllowsPush() async -> Bool {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        return status == .authorized || status == .provisional || status == .ephemeral
    }

    func playMessageSound() {
        guard UIApplication.shared.applicationState == .active,
              UserDefaults.standard.object(forKey: Self.messageSoundKey) as? Bool ?? true
        else { return }
        AudioServicesPlaySystemSound(1057)
    }

    /// Se o aviso aparece com o app aberto: não durante uma chamada, como no
    /// desktop (a pessoa pode ter entrado numa sala depois do push sair).
    func shouldPresent() -> Bool {
        wantsVoicePush && !(app?.voice.inCall ?? false)
    }

    /// Tocar no aviso abre o servidor da sala, com quem está nela.
    func open(_ push: VoiceArrivalPush) {
        app?.openServer(id: push.serverId)
    }

    private static var provisioningProfile: Data? {
        Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
            .flatMap { try? Data(contentsOf: $0) }
    }
}

/// Recebe o token do APNs e os avisos com o app aberto.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushNotifications.shared.received(token: PushToken.hex(deviceToken))
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Sem o entitlement `aps-environment` (Apple ID gratuito) o iOS recusa aqui.
        print("O iOS não deu um token de notificação: \(error.localizedDescription)")
    }

    /// Com o app aberto o iOS não mostra o aviso sozinho: mostra como banner.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        await MainActor.run { PushNotifications.shared.shouldPresent() } ? [.banner, .list, .sound] : []
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard let push = VoiceArrivalPush(userInfo: response.notification.request.content.userInfo) else { return }
        await MainActor.run { PushNotifications.shared.open(push) }
    }
}
