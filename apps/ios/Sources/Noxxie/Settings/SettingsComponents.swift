import SwiftUI

func settingsString(_ key: String, locale: Locale) -> String {
    guard let language = locale.language.languageCode?.identifier, language != "pt",
          let url = Bundle.module.url(forResource: language, withExtension: "lproj"),
          let bundle = Bundle(url: url) else { return key }
    return bundle.localizedString(forKey: key, value: key, table: nil)
}

struct SettingsText: View {
    @Environment(\.locale) private var locale
    let key: String

    init(_ key: String) { self.key = key }

    var body: Text { Text(settingsString(key, locale: locale)) }
}

struct SettingsPage<Content: View, Action: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    let title: String
    let close: (() -> Void)?
    let back: (() -> Void)?
    @ViewBuilder let action: () -> Action
    @ViewBuilder let content: () -> Content

    init(_ title: String, close: (() -> Void)? = nil, back: (() -> Void)? = nil,
         @ViewBuilder action: @escaping () -> Action, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.close = close
        self.back = back
        self.action = action
        self.content = content
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        if close == nil { navigationButton }
                        Spacer()
                        action()
                        if close != nil { navigationButton }
                    }
                    SettingsText(title)
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                }
                content()
            }
            .padding(.horizontal, 16)
            .padding(.top, 5)
            .padding(.bottom, 16)
            .frame(maxWidth: 580)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.background.ignoresSafeArea())
        .foregroundStyle(.white)
        .toolbar(.hidden, for: .navigationBar)
    }

    private var navigationButton: some View {
        Button {
            if let navigate = close ?? back { navigate() } else { dismiss() }
        } label: {
            Image(systemName: close == nil ? "chevron.left" : "xmark")
                .font(.system(size: close == nil ? 17 : 14, weight: .semibold))
                .frame(width: 38, height: 38)
                .background(.regularMaterial, in: Circle())
                .overlay { Circle().strokeBorder(.white.opacity(0.13)).allowsHitTesting(false) }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(settingsString(close == nil ? "Voltar" : "Fechar", locale: locale)))
    }
}

extension SettingsPage where Action == EmptyView {
    init(_ title: String, close: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.init(title, close: close, action: { EmptyView() }, content: content)
    }
}

struct SettingsGroup<Content: View>: View {
    let title: String?
    @ViewBuilder let content: () -> Content

    init(_ title: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                SettingsText(title).font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 14)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0, content: content)
            .frame(maxWidth: .infinity)
            .background(Theme.raised, in: .rect(cornerRadius: 23))
        }
    }
}

struct SettingsDivider: View {
    var inset: CGFloat = 14
    var body: some View {
        Divider().overlay(.white.opacity(0.04)).padding(.leading, inset).accessibilityHidden(true)
    }
}

struct SettingsRow<Trailing: View>: View {
    let title: String
    var subtitle: String?
    var icon: String?
    var highlighted = false
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: String, subtitle: String? = nil, icon: String? = nil, highlighted: Bool = false,
         @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.highlighted = highlighted
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 10) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 27, height: 27)
                    .foregroundStyle(highlighted ? Theme.onBrand : .white)
                    .background(highlighted ? Theme.brand : .white.opacity(0.1), in: .rect(cornerRadius: 7))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                SettingsText(title).font(.callout)
                if let subtitle {
                    SettingsText(subtitle).font(.caption).foregroundStyle(Theme.muted)
                }
            }
            Spacer(minLength: 6)
            trailing().font(.callout)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 45)
        .contentShape(Rectangle())
    }
}

struct SettingsChevron: View {
    var symbol: String
    init(_ symbol: String = "chevron.right") { self.symbol = symbol }
    var body: some View {
        Image(systemName: symbol).font(.caption.weight(.semibold))
            .foregroundStyle(Theme.muted).accessibilityHidden(true)
    }
}

struct SettingsNote: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        SettingsText(title).font(.caption).foregroundStyle(Theme.muted).padding(.horizontal, 14)
    }
}

struct SettingsPill: View {
    let title: String
    var symbol: String?

    var body: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
            SettingsText(title)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 12)
        .frame(minHeight: 34)
        .background(.regularMaterial, in: Capsule())
        .overlay { Capsule().strokeBorder(.white.opacity(0.16)).allowsHitTesting(false) }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

struct SettingsSegments<Value: Hashable>: View {
    var options: [(Value, String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, label in
                Button { selection = value } label: {
                    SettingsText(label).font(.caption.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 5).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(selection == value ? .white.opacity(0.14) : .clear, in: Capsule())
                        .overlay { Capsule().strokeBorder(.white.opacity(selection == value ? 0.16 : 0)) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(selection == value ? .white : .white.opacity(0.72))
                .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.raised, in: Capsule())
    }
}
