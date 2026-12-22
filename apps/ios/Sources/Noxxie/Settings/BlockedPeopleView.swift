import NoxxieKit
import SwiftUI

/// Quem a pessoa bloqueou, com o desbloqueio.
struct BlockedPeopleView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var busy: String?

    var body: some View {
        SettingsPage("Pessoas bloqueadas") {
            if app.blocked.isEmpty {
                SettingsText("Você não bloqueou ninguém.").foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
            } else {
                SettingsGroup {
                    ForEach(app.blocked) { person in
                        HStack(spacing: 12) {
                            AvatarView(user: person.user, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(person.user.name).font(.callout.weight(.semibold)).lineLimit(1)
                                Text(String(format: settingsString("Desde %@", locale: locale),
                                            person.createdAt.formatted(.dateTime.day().month().year().locale(locale))))
                                    .font(.caption).foregroundStyle(Theme.muted)
                            }
                            Spacer(minLength: 6)
                            Button { unblock(person.user) } label: {
                                if busy == person.id { ProgressView() } else { SettingsPill(title: "Desbloquear") }
                            }
                            .buttonStyle(.plain)
                            .disabled(busy != nil)
                            .accessibilityLabel(Text(String(format: settingsString("Desbloquear %@", locale: locale), person.user.name)))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        if person.id != app.blocked.last?.id { SettingsDivider(inset: 66) }
                    }
                }
            }
        }
        .task { await app.reloadBlocked() }
    }

    private func unblock(_ user: User) {
        busy = user.id
        Task {
            await app.setBlocked(user, false)
            busy = nil
        }
    }
}

/// Botão de bloquear, com confirmação, ou de desbloquear.
struct BlockAction: View {
    let user: User

    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var confirming = false
    @State private var busy = false

    var body: some View {
        let blocked = app.isBlocked(user.id)
        PersonAction(blocked ? "Desbloquear" : "Bloquear", icon: blocked ? "person.badge.shield.checkmark" : "nosign") {
            if blocked { set(false) } else { confirming = true }
        }
        .disabled(busy)
        .confirmationDialog(String(format: settingsString("Bloquear %@?", locale: locale), user.name),
                            isPresented: $confirming, titleVisibility: .visible) {
            Button(settingsString("Bloquear", locale: locale), role: .destructive) { set(true) }
        } message: {
            SettingsText(BlockText.explanation)
        }
    }

    private func set(_ blocked: Bool) {
        busy = true
        Task {
            await app.setBlocked(user, blocked)
            busy = false
        }
    }
}

enum BlockText {
    static let explanation = "Vocês deixam de ser amigos e não podem trocar mensagens diretas, pedir amizade nem se chamar. As mensagens dessa pessoa ficam ocultas nos canais. Ela não é avisada."
}

/// No lugar do campo de mensagem, na conversa com quem foi bloqueado.
struct BlockedNotice: View {
    let user: User

    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var busy = false

    var body: some View {
        VStack(spacing: 8) {
            Text(String(format: settingsString("Você bloqueou %@. Desbloqueie para conversar.", locale: locale), user.name))
                .font(.footnote)
                .foregroundStyle(Theme.inkSubtle)
                .multilineTextAlignment(.center)
            GlassCapsuleButton(title: "Desbloquear") {
                guard !busy else { return }
                busy = true
                Task {
                    await app.setBlocked(user, false)
                    busy = false
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding()
    }
}

/// Uma linha no lugar da mensagem de quem foi bloqueado, até a pessoa pedir para ver.
struct HiddenMessageRow: View {
    let onShow: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "eye.slash").accessibilityHidden(true)
            SettingsText("Mensagem de alguém que você bloqueou.")
            Button(action: onShow) { SettingsText("Mostrar").fontWeight(.semibold).foregroundStyle(Theme.brand) }
                .buttonStyle(.plain)
        }
        .font(.footnote)
        .foregroundStyle(Theme.muted)
        .padding(.horizontal)
        .padding(.vertical, 6)
    }
}
