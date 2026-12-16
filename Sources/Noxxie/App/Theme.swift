import SwiftUI
import NoxxieKit

/// Cores do design system do desktop (`apps/desktop/src/styles`), tema escuro.
enum Theme {
    static let brand = Color(hex: 0xD4F542)
    static let brandSoft = Color(hex: 0x2E3315)
    /// Texto sobre a cor da marca.
    static let onBrand = Color(hex: 0x1B1B1B)
    static let background = Color(hex: 0x1B1B1B)
    static let surface = Color(hex: 0x242424)
    static let raised = Color(hex: 0x2A2A2A)
    static let muted = Color.white.opacity(0.55)

    // Tokens do Volt Lime usados nas telas de vidro do iPhone.
    /// Fundo das telas com abas (atrás das listas agrupadas).
    static let sunken = Color(hex: 0x1A1A1A)
    /// Fundo das conversas.
    static let chat = Color(hex: 0x1E1E1E)
    /// Cartões e listas agrupadas.
    static let card = Color(hex: 0x292929)
    static let fill = Color(hex: 0x303030)
    static let fillHover = Color(hex: 0x404040)
    static let line = Color(hex: 0x383838)
    static let inkMuted = Color(hex: 0xC7C7C7)
    static let inkSubtle = Color(hex: 0xA3A3A3)
    static let danger = Color(hex: 0xC62836)
    static let dangerText = Color(hex: 0xFF8A8F)
    static let successText = Color(hex: 0x5DD38E)
    static let warningText = Color(hex: 0xF0B232)

    static func status(_ status: PresenceStatus) -> Color {
        switch status {
        case .online: Color(hex: 0x3BA55D)
        case .idle: Color(hex: 0xF0B232)
        case .dnd: Color(hex: 0xED4245)
        case .offline: Color(hex: 0x80848E)
        }
    }

    static func statusLabel(_ status: PresenceStatus) -> String {
        switch status {
        case .online: "Disponível"
        case .idle: "Ausente"
        case .dnd: "Não perturbe"
        case .offline: "Offline"
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// O símbolo do noxxie: duas setas que se encontram no centro.
struct NoxxieLogo: View {
    var size: CGFloat = 64

    var body: some View {
        Canvas { context, canvas in
            let s = canvas.width / 100
            func chevron(_ points: [CGPoint]) -> Path {
                var path = Path()
                path.addLines(points.map { CGPoint(x: $0.x * s, y: $0.y * s) })
                return path
            }
            let style = StrokeStyle(lineWidth: 16 * s, lineCap: .round, lineJoin: .round)
            context.stroke(chevron([.init(x: 22, y: 22), .init(x: 50, y: 50), .init(x: 22, y: 78)]), with: .color(.white), style: style)
            context.stroke(chevron([.init(x: 78, y: 22), .init(x: 50, y: 50), .init(x: 78, y: 78)]), with: .color(Theme.brand), style: style)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("noxxie")
    }
}

