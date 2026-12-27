import Foundation

/// De onde vem a imagem do avatar (`avatarSource` da API).
public enum AvatarOrigin: Equatable, Sendable {
    /// Sem foto: aparece a inicial.
    case none
    case upload, gif, discord, google
    /// Uma origem que esta versão do app não conhece.
    case other
}

extension User {
    public var avatarOrigin: AvatarOrigin {
        guard let avatar, !avatar.isEmpty else { return .none }
        return switch avatarSource {
        case "upload": .upload
        case "gif": .gif
        case "discord": .discord
        case "google": .google
        default: .other
        }
    }
}

/// Regras do envio da foto de perfil (`PUT /me/avatar`).
public enum AvatarUpload {
    /// Maior arquivo aceito na escolha da foto. O que sobe é só o recorte.
    public static let maxOriginalBytes = 8 * 1024 * 1024
    /// Lado do quadrado enviado; o servidor reduz para 256 × 256 em WebP.
    public static let side = 512
    /// Lado maior da imagem aberta para recortar: em 3× uma foto 4:3 ainda enche os 512 px.
    public static let maxDecodedSide = 2048
}

/// O recorte da foto de perfil, sem depender da tela: a imagem cobre um círculo
/// de diâmetro 1, e o deslocamento é medido em diâmetros a partir do centro.
public struct AvatarCrop: Equatable, Sendable {
    public static let zoomRange: ClosedRange<Double> = 1...3

    /// Tamanho da imagem em pixels, já na orientação certa.
    public let width: Double
    public let height: Double
    public private(set) var zoom = 1.0
    public private(set) var x = 0.0
    public private(set) var y = 0.0

    public init(width: Int, height: Int) {
        self.width = Double(max(width, 1))
        self.height = Double(max(height, 1))
    }

    /// Diâmetros por pixel. Em zoom 1 o lado menor encosta no círculo.
    private var scale: Double { zoom / min(width, height) }
    /// Tamanho da imagem na tela, em diâmetros.
    public var displayWidth: Double { width * scale }
    public var displayHeight: Double { height * scale }

    /// Arrasta a imagem, sem nunca descobrir o círculo.
    public mutating func pan(x dx: Double, y dy: Double) {
        x += dx
        y += dy
        clamp()
    }

    /// Aproxima em torno do centro do círculo.
    public mutating func setZoom(_ value: Double) {
        guard value.isFinite else { return }
        let next = min(max(value, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        x *= next / zoom
        y *= next / zoom
        zoom = next
        clamp()
    }

    private mutating func clamp() {
        let maxX = max((displayWidth - 1) / 2, 0)
        let maxY = max((displayHeight - 1) / 2, 0)
        x = min(max(x, -maxX), maxX)
        y = min(max(y, -maxY), maxY)
    }

    /// O quadrado da imagem, em pixels inteiros, que fica dentro do círculo.
    public var source: (x: Int, y: Int, side: Int) {
        let side = min(max(Int((1 / scale).rounded()), 1), Int(min(width, height)))
        func origin(_ display: Double, _ offset: Double, _ total: Double) -> Int {
            let start = Int((((display - 1) / 2 - offset) / scale).rounded())
            return min(max(start, 0), Int(total) - side)
        }
        return (origin(displayWidth, x, width), origin(displayHeight, y, height), side)
    }
}

/// `GET /discord`: a conta ligada, se houver.
public struct DiscordStatus: Codable, Equatable, Sendable {
    public struct Account: Codable, Equatable, Sendable {
        public var username: String?
        public var displayName: String?
        public var useAvatar: Bool?

        /// O nome que a pessoa reconhece.
        public var name: String {
            [displayName, username].compactMap { $0 }.first { !$0.isEmpty } ?? "Discord"
        }
    }

    public var enabled: Bool?
    public var account: Account?
}
