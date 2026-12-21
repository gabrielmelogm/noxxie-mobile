import Foundation

/// Qual servidor do APNs conhece o token do aparelho: builds de
/// desenvolvimento (`xtool dev`) recebem tokens do sandbox; TestFlight e
/// App Store, de produção. A API manda o push para o host certo.
public enum PushEnvironment: String, Codable, Sendable {
    case sandbox
    case production

    /// Lê o `aps-environment` do perfil de provisionamento embutido no app
    /// (`embedded.mobileprovision`, um CMS com o plist em texto dentro).
    /// Sem perfil (App Store) ou sem a chave, é produção.
    public static func from(provisioningProfile data: Data?) -> PushEnvironment {
        guard let data, let text = String(data: data, encoding: .isoLatin1),
              let key = text.range(of: "<key>aps-environment</key>")
        else { return .production }
        let rest = text[key.upperBound...]
        guard let open = rest.range(of: "<string>"),
              let close = rest.range(of: "</string>", range: open.upperBound..<rest.endIndex)
        else { return .production }
        let value = rest[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return value == "development" ? .sandbox : .production
    }
}

public enum PushToken {
    /// O token do `didRegisterForRemoteNotificationsWithDeviceToken` em hex,
    /// como a API e o APNs esperam.
    public static func hex(_ token: Data) -> String {
        token.map { String(format: "%02x", $0) }.joined()
    }
}

/// O que o push de "fulano entrou na sala" traz além do alerta.
public struct VoiceArrivalPush: Equatable, Sendable {
    public let serverId: String
    public let channelId: String

    public init?(userInfo: [AnyHashable: Any]) {
        guard userInfo["type"] as? String == "voice.member.joined",
              let serverId = userInfo["serverId"] as? String,
              let channelId = userInfo["channelId"] as? String
        else { return nil }
        self.serverId = serverId
        self.channelId = channelId
    }
}
