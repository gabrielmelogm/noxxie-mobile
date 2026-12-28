import NoxxieKit
import SwiftUI

/// O que cada linha conta sobre a posição dela na lista.
struct RowPlace: Equatable {
    /// Alguma parte está na tela.
    var visible: Bool
    /// O fim da mensagem já passou pela tela.
    var read: Bool

    init(_ row: GeometryProxy) {
        let screen = row.bounds(of: .scrollView) ?? .zero
        visible = screen.maxY > 0 && screen.minY < row.size.height
        read = !screen.isEmpty && row.size.height <= screen.maxY + 1
    }
}

/// A distância até o final da lista, medida no conteúdo inteiro.
struct EndPlace: Equatable {
    var atEnd: Bool
    var away: Bool

    init(_ content: GeometryProxy) {
        let screen = content.bounds(of: .scrollView) ?? .zero
        let distance = content.size.height - screen.maxY
        atEnd = distance <= ChatScroll.endSlack
        away = ChatScroll.awayFromEnd(distance: distance, screen: screen.height, hasNewer: false)
    }
}

/// As linhas montadas e onde elas estão. Fora da observação do SwiftUI: muda a
/// cada passo da rolagem.
@MainActor
final class ChatViewport {
    private var rows: [Int64: RowPlace] = [:]
    /// Onde a lista está de verdade, mesmo durante uma rolagem do app.
    var atEnd = false
    /// As bordas com mais por carregar que estão na tela.
    var topEdge = false
    var bottomEdge = false

    func set(_ id: Int64, _ place: RowPlace) { rows[id] = place }
    func remove(_ id: Int64) { rows[id] = nil }

    /// A última mensagem que a pessoa já viu inteira.
    var readUpTo: Int64? { rows.filter { $0.value.read }.keys.max() }

    var visible: ClosedRange<Int64>? {
        let ids = rows.filter { $0.value.visible }.keys
        guard let first = ids.min(), let last = ids.max() else { return nil }
        return first...last
    }
}

/// Botão redondo que leva à mensagem mais recente.
struct GoToEndButton: View {
    let action: () -> Void

    var body: some View {
        GlassIconButton(symbol: "arrow.down", label: "Ir para o final", action: action)
            .padding(.trailing, 14)
            .padding(.bottom, 12)
    }
}

/// Guia até a primeira não lida: no topo quando ela ficou acima, embaixo quando
/// chegou enquanto a pessoa lia mais acima.
struct UnreadGuide: View {
    @Environment(\.locale) private var locale
    let count: Int
    /// Hora da primeira não lida, se ela já está carregada.
    let since: Date?
    let guide: UnreadBatch.Guide
    let go: () -> Void
    let markRead: () -> Void

    var body: some View {
        switch guide {
        case .top:
            HStack(spacing: 0) {
                Button(action: go) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.up").font(.footnote.bold()).foregroundStyle(Theme.brand)
                        Text(topLabel).font(.footnote.weight(.semibold)).multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                    }
                    .padding(.leading, 16)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                Button(action: markRead) {
                    SettingsText("Marcar lida")
                        .font(.footnote.bold())
                        .foregroundStyle(Theme.brand)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .glass(in: Capsule(), interactive: false)
            .padding(.horizontal, 14)
            .padding(.top, 4)
        case .bottom:
            Button(action: go) {
                HStack(spacing: 8) {
                    Text(label).font(.footnote.bold())
                    Image(systemName: "arrow.down").font(.footnote.bold())
                }
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .brandGlass(in: Capsule())
            .padding(.bottom, 12)
            // Deixa livre o botão de ir ao final.
            .padding(.horizontal, 66)
        }
    }

    private var label: String {
        count >= UnreadBatch.cap
            ? settingsString("100+ novas mensagens", locale: locale)
            : String(format: settingsString("%lld novas mensagens", locale: locale), locale: locale, count)
    }

    private var topLabel: String {
        guard let since else { return label }
        return String(format: settingsString("%@ desde %@", locale: locale), label, MessageTime.format(since, locale: locale))
    }
}

/// Destaque da mensagem aberta pela busca.
struct FoundHighlight: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        content
            .background(on ? Theme.brandSoft : .clear)
            .overlay(alignment: .leading) {
                if on { Rectangle().fill(Theme.brand).frame(width: 3) }
            }
            .animation(.easeOut(duration: 0.4), value: on)
    }
}

/// Acompanha a posição de uma mensagem na lista e a destaca quando veio da busca.
struct TrackedRow: ViewModifier {
    let id: Int64
    let highlighted: Bool
    let viewport: ChatViewport
    let changed: () -> Void

    func body(content: Content) -> some View {
        content
            .modifier(FoundHighlight(on: highlighted))
            .onGeometryChange(for: RowPlace.self, of: { RowPlace($0) }) { place in
                viewport.set(id, place)
                changed()
            }
            .onDisappear { viewport.remove(id) }
    }
}
