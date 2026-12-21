import NoxxieKit
import SwiftUI

// Peças das telas de iPhone em Liquid Glass (referência: "Noxxie — telas do app",
// `ios-glass.css`). No iOS 26 usam o vidro do sistema; antes dele, material.

extension View {
    /// Vidro neutro, como `.glass` do protótipo.
    @ViewBuilder
    func glass<S: Shape>(in shape: S, interactive: Bool = true) -> some View {
        if #available(iOS 26, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
                .overlay { shape.stroke(.white.opacity(0.12), lineWidth: 1).allowsHitTesting(false) }
                .shadow(color: .black.opacity(0.35), radius: 10, y: 6)
        }
    }

    /// Vidro tingido com a cor da marca (`.glass-tint`).
    @ViewBuilder
    func brandGlass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.tint(Theme.brand).interactive(), in: shape)
                .foregroundStyle(Theme.onBrand)
        } else {
            background(Theme.brand, in: shape)
                .foregroundStyle(Theme.onBrand)
                .shadow(color: .black.opacity(0.35), radius: 10, y: 6)
        }
    }

    /// Esconde a barra nativa: a tela desenha a sua, de vidro. O gesto de
    /// voltar continua funcionando (veja `SwipeBack.swift`).
    func glassScreen(background: Color = Theme.sunken) -> some View {
        self
            .background(background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
    }
}

/// Botão redondo de vidro da barra de navegação (`.gbtn`).
struct GlassIconButton: View {
    @Environment(\.locale) private var locale
    let symbol: String
    let label: String
    var size: CGFloat = 44
    var tinted = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.4, weight: .semibold))
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(GlassShapeModifier(tinted: tinted, shape: Circle()))
        .accessibilityLabel(Text(settingsString(label, locale: locale)))
    }
}

/// Botão em cápsula ("Entrar", "Cancelar") (`.gcap`).
struct GlassCapsuleButton: View {
    @Environment(\.locale) private var locale
    let title: String
    var tinted = false
    var height: CGFloat = 40
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(settingsString(title, locale: locale))
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18)
                .frame(height: height)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modifier(GlassShapeModifier(tinted: tinted, shape: Capsule()))
    }
}

struct GlassShapeModifier<S: Shape>: ViewModifier {
    let tinted: Bool
    let shape: S

    func body(content: Content) -> some View {
        if tinted {
            content.brandGlass(in: shape)
        } else {
            content.foregroundStyle(.white).glass(in: shape)
        }
    }
}

/// Voltar de vidro. Usa o `dismiss` da pilha de navegação.
struct GlassBackButton: View {
    @Environment(\.dismiss) private var dismiss
    var action: (() -> Void)?

    var body: some View {
        GlassIconButton(symbol: "chevron.left", label: "Voltar") {
            if let action { action() } else { dismiss() }
        }
    }
}

/// Barra de navegação flutuante (`.ios-nav`): os botões ficam sobre o
/// conteúdo, que some num degradê ao passar por baixo.
struct GlassNavBar<Leading: View, Center: View, Trailing: View>: View {
    var background: Color = Theme.sunken
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var center: () -> Center
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            leading()
            // EmptyView não ocupa espaço: o fundo transparente segura o meio.
            ZStack(alignment: .leading) {
                Color.clear.frame(height: 1)
                center()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .background {
            LinearGradient(stops: [
                .init(color: background, location: 0),
                .init(color: background.opacity(0.85), location: 0.6),
                .init(color: background.opacity(0), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
        }
    }
}

extension GlassNavBar where Center == EmptyView {
    init(background: Color = Theme.sunken,
         @ViewBuilder leading: @escaping () -> Leading,
         @ViewBuilder trailing: @escaping () -> Trailing) {
        self.init(background: background, leading: leading, center: { EmptyView() }, trailing: trailing)
    }
}

/// Título em cápsula de vidro no meio da barra (`.navtitle`).
struct GlassNavTitle<Icon: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var icon: () -> Icon

    var body: some View {
        HStack(spacing: 8) {
            icon()
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.subheadline.bold()).lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(Theme.inkSubtle).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 8)
        .padding(.trailing, 16)
        .frame(height: 44)
        .foregroundStyle(.white)
        .glass(in: Capsule(), interactive: false)
        .accessibilityElement(children: .combine)
    }
}

/// Título grande das telas das abas (`.ltitle`).
struct LargeTitle: View {
    let title: String

    var body: some View {
        SettingsText(title)
            .font(.system(size: 34, weight: .bold))
            .padding(.horizontal, 4)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Cabeçalho de seção acima de um grupo (`.ghead`).
struct GroupHeader<Accessory: View>: View {
    @Environment(\.locale) private var locale
    let title: String
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(spacing: 8) {
            Text(settingsString(title, locale: locale))
            accessory()
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Theme.inkMuted)
        .padding(.horizontal, 16)
        .padding(.top, 24)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
    }
}

extension GroupHeader where Accessory == EmptyView {
    init(_ title: String) {
        self.init(title: title, accessory: { EmptyView() })
    }
}

/// Lista agrupada em cartão (`.group`), com separadores recuados.
struct CardList<Data: RandomAccessCollection, Row: View>: View where Data.Element: Identifiable {
    let data: Data
    var separatorInset: CGFloat = 16
    @ViewBuilder let row: (Data.Element) -> Row

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(data.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Rectangle().fill(Theme.line).frame(height: 1)
                        .padding(.leading, separatorInset)
                        .accessibilityHidden(true)
                }
                row(item)
            }
        }
        .background(Theme.card, in: .rect(cornerRadius: 26, style: .continuous))
        .clipShape(.rect(cornerRadius: 26, style: .continuous))
    }
}

/// Linha tocável de um cartão: acende ao tocar, como no iOS.
struct CardRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background(configuration.isPressed ? Theme.fill : .clear)
    }
}

/// Campo de busca em cápsula.
struct PillSearchField: View {
    @Environment(\.locale) private var locale
    let placeholder: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.inkSubtle)
                .accessibilityHidden(true)
            TextField(settingsString(placeholder, locale: locale), text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.inkSubtle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(settingsString("Limpar busca", locale: locale)))
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(Theme.fill, in: Capsule())
    }
}

/// Contador de não lidas (`Vox.Badge count`).
struct CountBadge: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text(count >= 100 ? "99+" : "\(count)")
                .font(.caption2.bold())
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .frame(minWidth: 20, minHeight: 20)
                .background(Theme.danger, in: Capsule())
        }
    }
}

/// "AO VIVO" das salas de voz com gente dentro.
struct LiveBadge: View {
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(.white).frame(width: 5, height: 5)
            SettingsText("AO VIVO")
        }
        .font(.system(size: 10, weight: .heavy))
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .frame(height: 18)
        .background(Theme.danger, in: Capsule())
    }
}

/// Selo neutro ("Moderadora", "Self-hosted").
struct TagBadge: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Theme.inkMuted)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(Theme.fill, in: Capsule())
    }
}

/// Mensagem centralizada quando a lista está vazia ou a busca não achou nada.
struct EmptyNote: View {
    let text: String
    var body: some View {
        SettingsText(text)
            .font(.subheadline)
            .foregroundStyle(Theme.inkSubtle)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
            .padding(.horizontal, 24)
    }
}

/// Busca sem acento e sem maiúsculas.
func searchMatches(_ text: String, _ query: String) -> Bool {
    let q = query.trimmingCharacters(in: .whitespaces)
    guard !q.isEmpty else { return true }
    return text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
}
