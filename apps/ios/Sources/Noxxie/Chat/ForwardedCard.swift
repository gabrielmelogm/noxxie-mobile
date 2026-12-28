import NoxxieKit
import SwiftUI

/// A mensagem encaminhada, dentro da que a carrega: origem, autor, texto e mídias.
struct ForwardedCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    let forwarded: ForwardedMessage
    /// O canal aberto: a origem não leva para onde a pessoa já está.
    let currentChannel: String
    @State private var revealed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let channel = forwarded.origin.channel, channel.id != currentChannel {
                NavigationLink(value: channel) { origin(link: true) }
                    .buttonStyle(.plain)
                    .simultaneousGesture(TapGesture().onEnded {
                        if let id = forwarded.origin.messageId { app.prepare(channel, focus: id) }
                    })
                    .accessibilityHint(Text(settingsString("Abre a conversa de origem", locale: locale)))
            } else {
                origin(link: false)
            }
            if let author = forwarded.author, app.isBlocked(author.id), !revealed {
                HiddenMessageRow { revealed = true }.padding(.horizontal, -16)
            } else {
                content
            }
        }
        .padding(.vertical, 10)
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .overlay(alignment: .leading) { Rectangle().fill(Theme.fillHover).frame(width: 3) }
        .clipShape(.rect(cornerRadius: 14))
    }

    private func origin(link: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrowshape.turn.up.right").accessibilityHidden(true)
            Text(verbatim: forwarded.origin.label { settingsString($0, locale: locale) })
                .underline(link)
                .multilineTextAlignment(.leading)
            if forwarded.origin.kind == .privateChannel { Image(systemName: "lock").accessibilityHidden(true) }
        }
        .font(.caption.weight(link ? .semibold : .regular))
        .foregroundStyle(Theme.inkMuted)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var content: some View {
        HStack(spacing: 6) {
            if let author = forwarded.author {
                AvatarView(user: author, size: 20)
                Text(verbatim: author.name).font(.footnote.bold()).lineLimit(1)
            }
            Text(MessageTime.format(forwarded.sentAt, locale: locale)).font(.caption).foregroundStyle(Theme.inkSubtle)
        }
        if !forwarded.content.isEmpty {
            if forwarded.moderated != nil {
                Text(verbatim: forwarded.content).italic().foregroundStyle(Theme.muted)
            } else {
                Text(Linkify.attributed(forwarded.displayContent))
            }
        }
        let files = forwarded.attachments ?? []
        let kept = files.filter { $0.deleted != true }
        if !kept.isEmpty { MessageAttachments(attachments: kept) }
        ForEach(files.filter { $0.deleted == true }) { _ in
            Label(settingsString("Esta mídia foi excluída por quem enviou.", locale: locale), systemImage: "trash")
                .font(.footnote)
                .foregroundStyle(Theme.inkMuted)
                .padding(10)
                .overlay {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.inkSubtle, style: StrokeStyle(lineWidth: 1, dash: [4]))
                }
        }
    }
}
