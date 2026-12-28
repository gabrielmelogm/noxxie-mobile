import NoxxieKit
import SwiftUI

/// O que a pessoa está denunciando: uma mensagem ou alguém.
struct ReportTarget: Identifiable {
    let user: User
    var message: Message?

    var id: String { message?.id ?? user.id }
}

/// Denúncia de mensagem ou pessoa: motivo, descrição opcional e confirmação.
struct ReportSheet: View {
    let target: ReportTarget

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var reason: ReportReason?
    @State private var details = ""
    @State private var sending = false
    @State private var sent = false
    @State private var error: String?

    var body: some View {
        GlassSheet(title: target.message == nil ? "Denunciar pessoa" : "Denunciar mensagem") {
            if sent { confirmation } else { form }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(sending)
    }

    @ViewBuilder
    private var form: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(target.user.name).font(.headline)
            if let message = target.message, !message.content.isEmpty {
                Text(message.displayContent).font(.subheadline).foregroundStyle(Theme.inkMuted).lineLimit(3)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        GroupHeader("Motivo")
        CardList(data: ReportReason.allCases, separatorInset: 16) { option in
            Button { reason = option } label: {
                HStack(spacing: 12) {
                    SettingsText(option.label)
                    Spacer(minLength: 8)
                    if reason == option {
                        Image(systemName: "checkmark").foregroundStyle(Theme.brand).accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(reason == option ? .isSelected : [])
        }
        GroupHeader("Detalhes (opcional)")
        TextField(settingsString("Conte o que aconteceu", locale: locale), text: $details, axis: .vertical)
            .lineLimit(3...8)
            .padding(16)
            .background(Theme.card, in: .rect(cornerRadius: 26, style: .continuous))
            .onChange(of: details) { _, value in
                if value.count > ReportReason.maxDetails { details = String(value.prefix(ReportReason.maxDetails)) }
            }
        GroupFooter(text: "A equipe do Noxxie analisa cada denúncia. A pessoa não fica sabendo quem denunciou.")
        if let error { GroupFooter(text: error, color: Theme.dangerText) }
        FilledButton(title: "Enviar denúncia", enabled: reason != nil, busy: sending, action: send)
            .padding(.top, 20)
    }

    private var confirmation: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 52)).foregroundStyle(Theme.brand)
                .accessibilityHidden(true)
            SettingsText("Denúncia enviada. Obrigado por avisar.").font(.headline).multilineTextAlignment(.center)
            if !app.isBlocked(target.user.id) {
                GroupFooter(text: "Se quiser, bloqueie a pessoa para não receber mais nada dela.")
                SettingsGroup { BlockAction(user: target.user) }
            }
            FilledButton(title: "Concluir") { dismiss() }.padding(.top, 12)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 48)
    }

    private func send() {
        guard let reason, !sending else { return }
        sending = true
        error = nil
        let text = details.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            defer { sending = false }
            do {
                if let message = target.message {
                    try await app.api.reportMessage(channelId: message.channelId, messageId: message.id, reason: reason, details: text)
                } else {
                    try await app.api.reportUser(userId: target.user.id, reason: reason, details: text)
                }
                sent = true
            } catch APIError.unauthorized {
                await app.endSession()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// Quem é a pessoa e o que dá para fazer com ela. Abre pela foto nas
/// mensagens e pelo topo da conversa direta.
struct PersonSheet: View {
    let user: User
    /// O servidor do canal, para dar ou encerrar um castigo.
    var serverId: String?
    let onReport: () -> Void

    @Environment(AppModel.self) private var app

    var body: some View {
        GlassSheet(title: "Perfil") {
            VStack(spacing: 6) {
                AvatarView(user: user, size: 88, status: app.friends.friends.first { $0.user.id == user.id }?.status)
                Text(user.name).font(.title2.bold()).multilineTextAlignment(.center)
                if let pronouns = user.pronouns, !pronouns.isEmpty {
                    Text(pronouns).font(.footnote).foregroundStyle(Theme.inkMuted)
                }
                if let bio = user.bio, !bio.isEmpty {
                    Text(bio).font(.subheadline).foregroundStyle(Theme.inkMuted).multilineTextAlignment(.center).padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            if canAct, let serverId { TimeoutActions(user: user, serverId: serverId) }
            if canAct {
                SettingsGroup {
                    BlockAction(user: user)
                    SettingsDivider(inset: 50)
                    PersonAction("Denunciar pessoa", icon: "flag", action: onReport)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// Não vale para si mesmo, contas apagadas nem autores que só existem no Discord.
    private var canAct: Bool { user.id != app.me?.id && user.removed != true && user.discord == nil }
}

struct PersonAction: View {
    let title: String
    let icon: String
    let action: () -> Void

    init(_ title: String, icon: String, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button(role: .destructive, action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 22)
                SettingsText(title)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.dangerText)
    }
}

extension ReportReason {
    var label: String {
        switch self {
        case .spam: "Spam ou golpe"
        case .harassment: "Assédio ou bullying"
        case .hate: "Discurso de ódio"
        case .sexual: "Conteúdo sexual indesejado"
        case .minors: "Abuso ou exploração de menores"
        case .violence: "Violência ou ameaça"
        case .impersonation: "Fingir ser outra pessoa"
        case .other: "Outro motivo"
        }
    }
}
