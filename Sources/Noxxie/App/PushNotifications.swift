import NoxxieKit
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

    private weak var app: AppModel?
    /// O token que o iOS deu nesta execução.
    private var token: String?

    var voiceJoinEnabled: Bool {
        UserDefaults.standard.object(forKey: Self.voiceJoinKey) as? Bool ?? true
    }

    func attach(_ app: AppModel) { self.app = app }

    /// Com a sessão aberta: pede a permissão (só pergunta na primeira vez) e
    /// o token ao APNs. O token chega em `received(token:)`.
    func enable() async {
        guard voiceJoinEnabled else { return }
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        guard granted else { return }
        UIApplication.shared.registerForRemoteNotifications()
    }

    /// A pessoa desligou as notificações de voz neste iPhone.
    func disable() async {
        guard let token, let app else { return }
        _ = await app.attempt { try await app.api.unregisterPushDevice(token: token) }
    }

    /// O iOS deu (ou renovou) o token: registra na API com a sessão atual.
    /// Roda a cada abertura do app; a API só atualiza a linha do aparelho.
    func received(token: String) {
        self.token = token
        guard let app, app.phase == .signedIn, voiceJoinEnabled else { return }
        let environment = PushEnvironment.from(provisioningProfile: Self.provisioningProfile)
        Task {
            do {
                try await app.api.registerPushDevice(token: token, environment: environment)
            } catch {
                // Sem alerta: a próxima abertura do app tenta de novo.
                print("Não foi possível registrar as notificações push: \(error)")
            }
        }
    }

    /// Se o aviso aparece com o app aberto: não durante uma chamada, como no
    /// desktop (a pessoa pode ter entrado numa sala depois do push sair).
    func shouldPresent() -> Bool {
        !(app?.voice.inCall ?? false)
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
