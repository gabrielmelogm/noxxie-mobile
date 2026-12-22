import AuthenticationServices
import NoxxieKit
import SwiftUI

struct LoginView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    /// Do pedido em andamento à Apple; a API confere com o do token.
    @State private var appleNonce = ""

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 28) {
                Spacer()
                NoxxieLogo(size: 88)
                VStack(spacing: 8) {
                    Text("Noxxie").font(.largeTitle.bold())
                    SettingsText("Converse com seus amigos e servidores.")
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                }
                Spacer()
                VStack(spacing: 12) {
                    if app.appleLoginEnabled { appleButton }
                    Button {
                        Task { await app.signIn(with: .google) }
                    } label: {
                        Label(settingsString("Entrar com Google", locale: locale), systemImage: "globe")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(Theme.onBrand)

                    if app.discordLoginEnabled {
                        Button {
                            Task { await app.signIn(with: .discord) }
                        } label: {
                            Label(settingsString("Entrar com Discord", locale: locale), systemImage: "gamecontroller")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .controlSize(.large)
                .disabled(app.signingIn)

                if app.signingIn {
                    ProgressView { SettingsText("Entrando…") }
                }
                if let error = app.signInError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }
                LegalLinks()
            }
            .padding(24)
        }
    }

    /// O botão oficial, que o iOS traduz, com a altura dos outros.
    private var appleButton: some View {
        SignInWithAppleButton(.continue) { request in
            appleNonce = PKCE.random(32)
            request.requestedScopes = [.fullName, .email]
            request.nonce = AppleLogin.hashed(appleNonce)
        } onCompletion: { result in
            finish(result)
        }
        .signInWithAppleButtonStyle(.white)
        .frame(height: 50)
        .clipShape(.rect(cornerRadius: 12))
        .id(locale)
    }

    private func finish(_ result: Result<ASAuthorization, any Error>) {
        app.signInError = nil
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let login = AppleLogin(identityToken: credential.identityToken, authorizationCode: credential.authorizationCode,
                                         nonce: appleNonce, name: credential.fullName)
            else { return fail() }
            Task { await app.signIn(withApple: login) }
        case .failure(let error):
            // A pessoa fechou a folha.
            if (error as? ASAuthorizationError)?.code == .canceled { return }
            fail()
        }
    }

    private func fail() {
        app.signInError = settingsString("Não foi possível entrar com a Apple. Tente de novo.", locale: locale)
    }
}
