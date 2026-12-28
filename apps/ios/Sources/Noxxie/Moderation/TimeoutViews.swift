import NoxxieKit
import SwiftUI

/// Textos de prazo e duração dos castigos.
enum TimeoutText {
    /// "hoje às 22:30", "amanhã às 14:30" ou "18/12 às 14:30".
    static func when(_ date: Date, locale: Locale) -> String {
        let time = date.formatted(.dateTime.hour().minute().locale(locale))
        let calendar = Calendar.current
        let day = calendar.isDateInToday(date) ? settingsString("hoje", locale: locale)
            : calendar.isDateInTomorrow(date) ? settingsString("amanhã", locale: locale)
            : date.formatted(.dateTime.day(.twoDigits).month(.twoDigits).locale(locale))
        return String(format: settingsString("%@ às %@", locale: locale), day, time)
    }

    /// "12 min", "3 h 5 min" ou "2 dias e 4 h".
    static func left(_ end: Date, now: Date, locale: Locale) -> String {
        switch TimeLeft(until: end, now: now) {
        case .minutes(let minutes): return "\(minutes) min"
        case .hours(let hours, minutes: 0): return "\(hours) h"
        case .hours(let hours, let minutes): return "\(hours) h \(minutes) min"
        case .days(let days, let hours):
            let text = days == 1 ? settingsString("1 dia", locale: locale)
                : String(format: settingsString("%lld dias", locale: locale), locale: locale, days)
            return hours == 0 ? text : String(format: settingsString("%@ e %lld h", locale: locale), locale: locale, text, hours)
        }
    }

    static func duration(_ seconds: Int, locale: Locale) -> String {
        guard let duration = TimeoutDuration(rawValue: seconds) else { return "\(seconds) s" }
        return settingsString(duration.label, locale: locale)
    }
}

extension TimeoutDuration {
    var label: String {
        switch self {
        case .minute: "60 segundos"
        case .fiveMinutes: "5 minutos"
        case .tenMinutes: "10 minutos"
        case .hour: "1 hora"
        case .day: "1 dia"
        case .week: "1 semana"
        }
    }
}

/// Dar um castigo a alguém: por quanto tempo e por quê.
struct TimeoutSheet: View {
    let user: User
    let serverId: String

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var duration = TimeoutDuration.hour
    @State private var reason = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        GlassSheet(title: String(format: settingsString("Castigo a %@", locale: locale), user.name)) {
            Text(String(format: settingsString("%@ continua no servidor e pode ler, mas não pode mandar mensagens, reagir nem entrar nas salas de voz. Se estiver numa sala, sai dela.", locale: locale), user.name))
                .font(.subheadline)
                .foregroundStyle(Theme.inkMuted)
                .padding(.horizontal, 4)
            GroupHeader("Duração")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(TimeoutDuration.allCases, id: \.self) { option in
                    let chosen = option == duration
                    Button { duration = option } label: {
                        SettingsText(option.label)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .foregroundStyle(chosen ? Theme.brand : .white)
                            .background(chosen ? Theme.brandSoft : Theme.card, in: .rect(cornerRadius: 14, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(chosen ? Theme.brand : .clear, lineWidth: 2) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            TimelineView(.periodic(from: .now, by: 10)) { context in
                GroupFooter(text: String(format: settingsString("Termina %@.", locale: locale),
                                         TimeoutText.when(context.date.addingTimeInterval(Double(duration.rawValue)), locale: locale)))
            }
            GroupHeader("Motivo")
            TextField(settingsString("Ex.: ofensas no #geral", locale: locale), text: $reason, axis: .vertical)
                .lineLimit(3...6)
                .padding(16)
                .background(Theme.card, in: .rect(cornerRadius: 22, style: .continuous))
                .onChange(of: reason) { _, text in
                    if text.unicodeScalars.count > TimeoutReason.max { reason = String(String.UnicodeScalarView(text.unicodeScalars.prefix(TimeoutReason.max))) }
                }
            GroupFooter(text: String(format: settingsString("Obrigatório. %@ vê o motivo no aviso, e ele fica registrado para a moderação.", locale: locale), user.name))
            if let error { GroupFooter(text: error, color: Theme.dangerText) }
            let parsed = TimeoutReason.parse(reason)
            Button {
                if let parsed { give(parsed) }
            } label: {
                HStack(spacing: 8) {
                    if busy { ProgressView().tint(.white) }
                    Text(String(format: settingsString("Dar castigo de %@", locale: locale), TimeoutText.duration(duration.rawValue, locale: locale)))
                }
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(Theme.danger, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(parsed == nil || busy)
            .opacity(parsed == nil ? 0.5 : 1)
            .padding(.top, 24)
        }
    }

    private func give(_ reason: String) {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await app.moderation.give(user, serverId: serverId, duration: duration, reason: reason)
                dismiss()
            } catch APIError.unauthorized {
                await app.endSession()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// No perfil de alguém do servidor, para quem pode dar castigo: o castigo atual
/// e como encerrar, ou o botão de dar. Se a hierarquia impede, ele fica apagado
/// com a explicação.
struct TimeoutActions: View {
    let user: User
    let serverId: String

    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var giving = false
    @State private var ending = false

    var body: some View {
        let moderation = app.moderation
        if let mine = moderation.myAccess(serverId: serverId), mine.can(.timeoutMembers), user.id != app.me?.id,
           let other = moderation.access(user.id, serverId: serverId) {
            let allowed = mine.outranks(other)
            VStack(alignment: .leading, spacing: 0) {
                if let timeout = moderation.timeout(of: user.id, serverId: serverId) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(format: settingsString("De castigo até %@ (faltam %@)", locale: locale),
                                    TimeoutText.when(timeout.expiresAt, locale: locale), TimeoutText.left(timeout.expiresAt, now: moderation.now, locale: locale)))
                            .fontWeight(.semibold)
                        Text(String(format: settingsString("Motivo: %@ · por %@", locale: locale), timeout.reason,
                                    timeout.by?.name ?? settingsString("conta excluída", locale: locale)))
                    }
                    .font(.footnote)
                    .foregroundStyle(Theme.warningText)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.warningText.opacity(0.12), in: .rect(cornerRadius: 18, style: .continuous))
                    .padding(.bottom, 10)
                    row("Encerrar castigo agora", subtitle: "Libera antes do prazo e avisa a pessoa", icon: "clock.arrow.circlepath", color: .white, busy: ending) {
                        ending = true
                        Task {
                            await moderation.end(user, serverId: serverId)
                            ending = false
                        }
                    }
                    .disabled(!allowed || ending)
                } else {
                    row("Dar castigo", subtitle: "Sem mensagens, reações e salas de voz por um tempo", icon: "clock.badge.xmark", color: Theme.dangerText) { giving = true }
                        .disabled(!allowed)
                }
                if !allowed {
                    GroupFooter(text: why(mine, other) + " " + settingsString("Só dá para castigar quem tem cargo abaixo do seu.", locale: locale))
                }
            }
            .padding(.bottom, 14)
            .sheet(isPresented: $giving) { TimeoutSheet(user: user, serverId: serverId) }
        }
    }

    private func row(_ title: String, subtitle: String, icon: String, color: Color, busy: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 22).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    SettingsText(title)
                    SettingsText(subtitle).font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
                if busy { ProgressView() }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(DimmedWhenDisabled())
        .foregroundStyle(color)
        .background(Theme.raised, in: .rect(cornerRadius: 23))
    }

    private func why(_ mine: ServerAccess, _ other: ServerAccess) -> String {
        if other.owner { return String(format: settingsString("%@ é dono do servidor.", locale: locale), user.name) }
        if other.top > mine.top { return String(format: settingsString("%@ tem um cargo acima do seu.", locale: locale), user.name) }
        if let role = other.topRole { return String(format: settingsString("%@ tem o mesmo cargo que você (%@).", locale: locale), user.name, role) }
        return String(format: settingsString("%@ tem o mesmo nível que você.", locale: locale), user.name)
    }
}

private struct DimmedWhenDisabled: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(!enabled ? 0.45 : configuration.isPressed ? 0.7 : 1)
    }
}

/// Ao lado do nome nas mensagens, para quem pode dar castigo.
struct TimeoutPill: View {
    let userId: String
    let serverId: String?

    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    var body: some View {
        if let timeout = app.moderation.timeout(of: userId, serverId: serverId) {
            Text(String(format: settingsString("de castigo · %@", locale: locale), TimeoutText.left(timeout.expiresAt, now: app.moderation.now, locale: locale)))
                .font(.caption2.weight(.bold))
                .foregroundStyle(Theme.warningText)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Theme.warningText.opacity(0.14), in: Capsule())
                .fixedSize()
        }
    }
}

/// No lugar do campo de mensagem, enquanto a pessoa está de castigo.
struct TimedOutNotice: View {
    let timeout: OwnTimeout

    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "clock.badge.xmark").foregroundStyle(Theme.warningText).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(String(format: settingsString("De castigo até %@", locale: locale), TimeoutText.when(timeout.expiresAt, locale: locale)))
                    .font(.subheadline.bold())
                Text(String(format: settingsString("Faltam %@. Motivo: %@. Até lá você pode ler, mas não pode mandar mensagens, reagir nem entrar nas salas de voz.", locale: locale),
                            TimeoutText.left(timeout.expiresAt, now: app.moderation.now, locale: locale), timeout.reason))
                    .font(.footnote)
                    .foregroundStyle(Theme.inkMuted)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Theme.card, in: .rect(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

/// Por que o servidor recusou uma mensagem.
enum RefusalText {
    static func why(_ match: FilterMatch, server: String, locale: Locale) -> String {
        String(format: settingsString(match.kind == .word ? "\"%@\" está na lista de palavras bloqueadas de %@." : "Links de %@ não são permitidos em %@.", locale: locale),
               match.term, server)
    }

    static func edit(_ match: FilterMatch, server: String, locale: Locale) -> String {
        [settingsString("Não salvamos a edição: foi recusada pelas regras do servidor.", locale: locale), why(match, server: server, locale: locale),
         settingsString("A mensagem continua como estava.", locale: locale)].joined(separator: " ")
    }
}

/// Acima do campo, com o texto recusado de volta nele.
struct RefusedNotice: View {
    let match: FilterMatch
    let serverId: String?

    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.shield").accessibilityHidden(true)
            (Text(settingsString("Mensagem não enviada: foi recusada pelas regras do servidor.", locale: locale)).bold()
                + Text(" " + RefusalText.why(match, server: server, locale: locale) + " " + settingsString("Ajuste o texto e envie de novo.", locale: locale)))
            Spacer(minLength: 0)
        }
        .font(.footnote)
        .foregroundStyle(Theme.dangerText)
        .padding(12)
        .background(Theme.danger.opacity(0.2), in: .rect(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .accessibilityElement(children: .combine)
    }

    private var server: String { app.servers.first { $0.id == serverId }?.name ?? "" }
}
