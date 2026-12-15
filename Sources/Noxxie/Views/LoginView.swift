import NoxxieKit
import SwiftUI

struct LoginView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 28) {
                Spacer()
                NoxxieLogo(size: 88)
                VStack(spacing: 8) {
                    Text("noxxie").font(.largeTitle.bold())
                    Text("Converse com seus amigos e servidores.")
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                }
                Spacer()
                VStack(spacing: 12) {
                    Button {
                        Task { await app.signIn(with: .google) }
                    } label: {
                        Label("Entrar com Google", systemImage: "globe")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(Theme.onBrand)

                    if app.discordLoginEnabled {
                        Button {
                            Task { await app.signIn(with: .discord) }
                        } label: {
                            Label("Entrar com Discord", systemImage: "gamecontroller")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .controlSize(.large)
                .disabled(app.signingIn)

                if app.signingIn {
                    ProgressView("Aguardando o navegador…")
                }
                if let error = app.signInError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(24)
        }
    }
}
