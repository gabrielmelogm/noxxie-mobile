import AuthenticationServices
import NoxxieKit
import UIKit

enum SignInError: LocalizedError {
    case notConfigured
    case expired
    case denied(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .notConfigured: "O login com Google não está configurado no servidor."
        case .expired: "O login demorou demais. Tente de novo."
        case .denied(let reason): reason
        case .invalidResponse: "Resposta inválida do login. Tente de novo."
        }
    }
}

/// Login pelo navegador (Google ou Discord), como `google.ts` e
/// `discordLogin.ts` do desktop. Abre a página no `ASWebAuthenticationSession`
/// e recebe o redirect no `LoopbackServer`.
@MainActor
final class BrowserSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let api: APIClient

    init(api: APIClient) {
        self.api = api
    }

    func google() async throws -> AuthSession {
        let config = try await api.googleConfig()
        guard let clientId = config.desktopClientId else { throw SignInError.notConfigured }
        let state = PKCE.random(16)
        let verifier = PKCE.random(48)

        let (redirect, port) = try await browse { port in
            PKCE.googleAuthorizationURL(clientId: clientId, redirectURI: "http://127.0.0.1:\(port)", state: state, verifier: verifier)
        }
        let query = LoopbackRequest.query(redirect)
        if let error = query["error"] {
            throw SignInError.denied(error == "access_denied" ? "Login com Google cancelado." : "O Google recusou o login.")
        }
        guard let code = query["code"], query["state"] == state else { throw SignInError.invalidResponse }
        return try await api.googleLogin(code: code, codeVerifier: verifier, redirectURI: "http://127.0.0.1:\(port)")
    }

    func discord() async throws -> AuthSession {
        let state = PKCE.random(24)
        let (redirect, _) = try await browse { port in
            try await self.api.discordAuthStart(port: port, state: state)
        }
        let query = LoopbackRequest.query(redirect)
        guard query["state"] == state else { throw SignInError.invalidResponse }
        if let error = query["error"] { throw SignInError.denied(error) }
        guard let ticket = query["ticket"] else { throw SignInError.invalidResponse }
        return try await api.discordLogin(ticket: ticket)
    }

    /// Abre o loopback, mostra a página de `authorize(porta)` e devolve o
    /// redirect recebido. Sempre fecha o servidor e a folha do navegador.
    private func browse(_ authorize: @MainActor (UInt16) async throws -> URL) async throws -> (URL, UInt16) {
        let server = LoopbackServer()
        let port = try await server.start()
        defer { server.stop() }

        let url = try await authorize(port)
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: nil) { _, _ in
            // Só chega aqui se a pessoa fechar a folha (o redirect vai para o
            // loopback, nunca para um esquema do app) ou quando a cancelamos.
            Task { @MainActor in server.fail(CancellationError()) }
        }
        session.presentationContextProvider = self
        // Aproveita a conta já conectada no Safari.
        session.prefersEphemeralWebBrowserSession = false
        guard session.start() else { throw SignInError.invalidResponse }
        defer { session.cancel() }

        let timeout = Task { @MainActor in
            try await Task.sleep(for: .seconds(5 * 60))
            server.fail(SignInError.expired)
        }
        defer { timeout.cancel() }

        return try await withTaskCancellationHandler {
            (try await server.redirect(), port)
        } onCancel: {
            Task { @MainActor in server.fail(CancellationError()) }
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first ?? ASPresentationAnchor()
        }
    }
}
