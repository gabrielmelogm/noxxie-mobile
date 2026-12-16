import NoxxieKit
import SwiftUI

struct ComposerMediaDrawer: View {
    @Environment(\.locale) private var locale
    let availableHeight: CGFloat
    let onEmoji: (String) -> Void
    let onGif: (GifChoice) -> Void

    private enum Tab: String {
        case emoji = "Emoji"
        case gifs = "GIFs"
    }

    @State private var tab: Tab = .emoji
    @State private var expanded = false
    @GestureState(resetTransaction: Transaction(animation: .snappy)) private var dragOffset: CGFloat = 0

    private var compactHeight: CGFloat { min(330, availableHeight * 0.68) }
    private var expandedHeight: CGFloat { max(compactHeight, availableHeight - 64) }

    private func height(dragging offset: CGFloat) -> CGFloat {
        let restingHeight = expanded ? expandedHeight : compactHeight
        return min(expandedHeight, max(compactHeight, restingHeight - offset))
    }

    var body: some View {
        VStack(spacing: 0) {
            handle
            Picker(settingsString("Conteúdo da gaveta", locale: locale), selection: $tab) {
                Text(Tab.emoji.rawValue).tag(Tab.emoji)
                Text(Tab.gifs.rawValue).tag(Tab.gifs)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            switch tab {
            case .emoji:
                EmojiPicker(onPick: onEmoji)
            case .gifs:
                GifPicker(onPick: onGif)
            }
        }
        .frame(height: height(dragging: dragOffset))
        .animation(.snappy, value: expanded)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 20, topTrailingRadius: 20)
                .fill(Theme.surface)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private var handle: some View {
        Capsule()
            .fill(Theme.muted)
            .frame(width: 32, height: 4)
            .frame(maxWidth: .infinity, minHeight: 24)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .global)
                    .updating($dragOffset) { value, offset, _ in
                        offset = value.translation.height
                    }
                    .onEnded { value in
                        let midpoint = (compactHeight + expandedHeight) / 2
                        expanded = height(dragging: value.predictedEndTranslation.height) > midpoint
                    }
            )
            .onTapGesture { expanded.toggle() }
            .accessibilityLabel(Text(settingsString(expanded ? "Reduzir gaveta" : "Ampliar gaveta", locale: locale)))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { expanded.toggle() }
    }
}

struct PickerSearchField: View {
    @Environment(\.locale) private var locale
    let prompt: String
    @Binding var query: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.muted)
                .accessibilityHidden(true)
            TextField(prompt, text: $query)
                .focused($focused)
                .submitLabel(.search)
                .onSubmit { focused = false }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .frame(minWidth: 32, minHeight: 40)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(settingsString("Limpar busca", locale: locale)))
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 42)
        .background(Theme.raised, in: .rect(cornerRadius: 10))
        .padding(.horizontal, 12)
    }
}
