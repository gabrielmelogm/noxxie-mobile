import NoxxieKit
import SwiftUI

enum MessageAction {
    case react(String)
    case reply
    case forward
    case copy
    case edit
    case delete
    case report
}

struct MessageActionsDrawer: View {
    let message: Message
    let me: String?
    let canReply: Bool
    /// `false` de castigo: apagar continua valendo.
    var canEdit = true
    let onAction: (MessageAction) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var showsReactions = false

    private static let quickReactions = ["👍", "❤️", "😂", "😮", "😢"]
    private var canManage: Bool { message.author.id == me && message.discordId == nil }
    /// Mensagens importadas do Discord não têm conta para denunciar.
    private var canReport: Bool { message.author.id != me && message.discordId == nil && message.author.removed != true }
    private var myReactions: Set<String> {
        guard let me else { return [] }
        return Set((message.reactions ?? []).filter { $0.users.contains(me) }.map(\.emoji))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if showsReactions {
                EmojiPicker(selected: myReactions) { onAction(.react($0)) }
            } else {
                ScrollView {
                    VStack(spacing: 14) {
                        if canReply {
                            quickReactions
                            actionRow("Responder", icon: "arrowshape.turn.up.left", action: .reply)
                                .background(Theme.raised, in: .rect(cornerRadius: 14))
                        }
                        actionRow("Encaminhar", icon: "arrowshape.turn.up.right", action: .forward, detail: "Para um canal ou conversa direta")
                            .background(Theme.raised, in: .rect(cornerRadius: 14))
                        if !message.content.isEmpty || canManage || canReport {
                            otherActions
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .presentationBackground(Theme.surface)
    }

    private var header: some View {
        HStack {
            if showsReactions {
                Button {
                    showsReactions = false
                } label: {
                    Image(systemName: "chevron.backward")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(Text(settingsString("Voltar às ações da mensagem", locale: locale)))
            }
            SettingsText(showsReactions ? "Reagir à mensagem" : "Ações da mensagem")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.muted)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(Text(settingsString("Fechar", locale: locale)))
        }
        .buttonStyle(.plain)
        .padding(.leading, showsReactions ? 6 : 16)
        .padding(.trailing, 8)
        .padding(.top, 12)
    }

    private var quickReactions: some View {
        HStack(spacing: 4) {
            ForEach(Self.quickReactions, id: \.self) { emoji in
                reactionButton(emoji)
            }
            Button {
                showsReactions = true
            } label: {
                Image(systemName: "face.smiling")
                    .font(.title2)
                    .frame(minWidth: 44, maxWidth: .infinity, minHeight: 48)
                    .background(Theme.raised, in: .rect(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(settingsString("Mais reações", locale: locale)))
        }
    }

    private func reactionButton(_ emoji: String) -> some View {
        let selected = myReactions.contains(emoji)
        return Button { onAction(.react(emoji)) } label: {
            Text(emoji)
                .font(.title2)
                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 48)
                .background(selected ? Theme.brandSoft : Theme.raised, in: .rect(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Theme.brand : .clear))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(String(format: settingsString(selected ? "Remover reação %@" : "Reagir com %@", locale: locale), emoji)))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var otherActions: some View {
        VStack(spacing: 0) {
            if !message.content.isEmpty {
                actionRow("Copiar texto", icon: "doc.on.doc", action: .copy)
            }
            if canManage {
                if !message.content.isEmpty { Divider().padding(.leading, 48) }
                if canEdit {
                    actionRow("Editar", icon: "pencil", action: .edit)
                    Divider().padding(.leading, 48)
                }
                actionRow("Apagar", icon: "trash", action: .delete, role: .destructive)
            }
            if canReport {
                if !message.content.isEmpty { Divider().padding(.leading, 48) }
                actionRow("Denunciar mensagem", icon: "flag", action: .report, role: .destructive)
            }
        }
        .background(Theme.raised, in: .rect(cornerRadius: 14))
    }

    private func actionRow(_ title: String, icon: String, action: MessageAction, role: ButtonRole? = nil, detail: String? = nil) -> some View {
        Button(role: role) { onAction(action) } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    SettingsText(title)
                    if let detail { SettingsText(detail).font(.caption).foregroundStyle(Theme.muted) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(role == .destructive ? Color.red : Color.primary)
    }
}
