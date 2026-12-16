import Foundation
import Security

/// Guarda o token da sessão no Keychain (o desktop usa o localStorage).
enum SessionStore {
    struct Session: Codable {
        let token: String
        let provider: AppModel.Provider?
    }

    private static let service = "dev.noxxie.ios"
    private static let account = "session"

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func load() -> Session? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        if let session = try? JSONDecoder().decode(Session.self, from: data), session.token.count == 64 {
            return session
        }
        // Versões anteriores guardavam só o token, sem o provedor.
        guard let token = String(data: data, encoding: .utf8), token.count == 64 else { return nil }
        return Session(token: token, provider: nil)
    }

    static func save(_ session: Session) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        if SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess { return }
        var item = query
        item[kSecValueData as String] = data
        // Só neste aparelho, e depois do primeiro desbloqueio (o realtime
        // pode reconectar com o app em segundo plano).
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func clear() {
        SecItemDelete(query as CFDictionary)
    }
}
