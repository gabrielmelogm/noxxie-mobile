import SwiftUI

@main
struct NoxxieApp: App {
    /// Token do APNs e notificações com o app aberto (`PushNotifications`).
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .environment(app.voice)
                .environment(\.locale, app.language.locale)
                .tint(Theme.brand)
                .preferredColorScheme(.dark)
        }
    }
}
