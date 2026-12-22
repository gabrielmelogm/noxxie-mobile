import Foundation

/// O que o iOS devolve do "Continuar com a Apple", pronto para a API.
public struct AppleLogin: Encodable, Equatable, Sendable {
    public let identityToken: String
    public let authorizationCode: String
    /// O nonce original; a Apple recebe só o SHA-256 dele.
    public let nonce: String
    /// A Apple só diz o nome no primeiro login.
    public let name: String?

    public init?(identityToken: Data?, authorizationCode: Data?, nonce: String, name: PersonNameComponents?) {
        guard let token = identityToken.flatMap({ String(data: $0, encoding: .utf8) }),
              let code = authorizationCode.flatMap({ String(data: $0, encoding: .utf8) })
        else { return nil }
        self.identityToken = token
        self.authorizationCode = code
        self.nonce = nonce
        let full = [name?.givenName, name?.familyName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        self.name = full.isEmpty ? nil : full
    }

    /// O valor de `ASAuthorizationAppleIDRequest.nonce`: SHA-256 em hexadecimal.
    public static func hashed(_ nonce: String) -> String {
        SHA256.hash(Array(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
