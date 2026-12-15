import SwiftUI

@main
struct NoxxieApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .environment(app.voice)
                .tint(Theme.brand)
                .preferredColorScheme(.dark)
        }
    }
}
