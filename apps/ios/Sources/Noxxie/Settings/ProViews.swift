import NoxxieKit
import SwiftUI

// Telas do noxxie Pro: o paywall (folha de tela cheia) e a tela do selo, só
// para quem é Pro. Os números vêm da configuração remota (`app.config`).

/// Selo "PRO" na cor da marca.
struct ProBadge: View {
    var size: CGFloat = 10

    var body: some View {
        Text(verbatim: "PRO")
            .font(.system(size: size, weight: .heavy))
            .foregroundStyle(Theme.onBrand)
            .padding(.horizontal, size * 0.6)
            .padding(.vertical, size * 0.22)
            .background(Theme.brand, in: Capsule())
            .fixedSize()
            .accessibilityLabel(Text(verbatim: "Pro"))
    }
}

/// Textos do plano traduzidos.
enum ProCopy {
    static func summary(_ limits: PlanLimits, locale: Locale) -> String {
        PlanText.summary(limits, format: settingsString(PlanText.summaryFormat, locale: locale), locale: locale)
    }

    /// "a cada 30 dias".
    static func period(_ pricing: Pricing, locale: Locale) -> String {
        pricing.periodDays == 1
            ? settingsString("a cada dia", locale: locale)
            : String(format: settingsString("a cada %lld dias", locale: locale), Int64(pricing.periodDays))
    }

    static func date(_ date: Date, locale: Locale) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year().locale(locale))
    }

    struct Row: Identifiable {
        let title: String
        let free: String
        let pro: String
        var id: String { title }
    }

    /// Linhas da tabela "O que muda", as mesmas do desktop.
    static func rows(_ plans: Plans, locale: Locale) -> [Row] {
        let upTo = settingsString("Até %lld", locale: locale)
        return [
            Row(title: settingsString("Resolução da tela compartilhada", locale: locale),
                free: "\(plans.free.screenMaxHeight)p", pro: "\(plans.pro.screenMaxHeight)p"),
            Row(title: settingsString("Quadros por segundo ao compartilhar", locale: locale),
                free: "\(plans.free.screenMaxFps) fps", pro: "\(plans.pro.screenMaxFps) fps"),
            Row(title: settingsString("Armazenamento na nuvem", locale: locale),
                free: PlanText.storage(plans.free.storageBytes, locale: locale),
                pro: PlanText.storage(plans.pro.storageBytes, locale: locale)),
            Row(title: settingsString("Pessoas por sala nos servidores que você criou", locale: locale),
                free: "\(plans.free.roomCapacity)", pro: String(format: upTo, Int64(plans.pro.roomCapacity))),
            Row(title: settingsString("Telas compartilhadas ao mesmo tempo por sala", locale: locale),
                free: "\(plans.free.roomScreens)", pro: String(format: upTo, Int64(plans.pro.roomScreens))),
            Row(title: settingsString("Selo Pro no perfil", locale: locale),
                free: "—", pro: settingsString("Sim, se quiser", locale: locale)),
        ]
    }
}

/// "noxxie" com o símbolo, como no topo do paywall.
private struct ProWordmark: View {
    var body: some View {
        HStack(spacing: 10) {
            NoxxieLogo(size: 34)
            Text(verbatim: "noxxie").font(.system(size: 30, weight: .semibold))
            ProBadge(size: 13)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "noxxie Pro"))
    }
}

// MARK: - Paywall

struct ProPaywallView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    /// Quem já é Pro vai para a tela do selo.
    var onShowBadge: (() -> Void)?
    @State private var comingSoon = false
    @State private var startingTrial = false
    @State private var trialError: String?

    var body: some View {
        let plans = app.config.plans
        ScrollView {
            VStack(spacing: 0) {
                ProWordmark().padding(.top, 8)
                SettingsText("Sua tela em alta, suas salas maiores")
                    .font(.system(size: 28, weight: .medium))
                    .multilineTextAlignment(.center)
                    .padding(.top, 18)
                    .accessibilityAddTraits(.isHeader)
                Text(ProCopy.summary(plans.pro, locale: locale))
                    .font(.subheadline)
                    .foregroundStyle(Theme.inkSubtle)
                    .multilineTextAlignment(.center)
                    .padding(.top, 10)
                    .padding(.horizontal, 8)

                GroupHeader("O que muda").padding(.top, 14)
                ComparisonTable(rows: ProCopy.rows(plans, locale: locale))
                Text(String(format: settingsString("Sem o Pro, toda tela compartilhada fica em até %lldp e fixa em %lld fps.", locale: locale),
                                    Int64(plans.free.screenMaxHeight), Int64(plans.free.screenMaxFps)))
                    .font(.footnote)
                    .foregroundStyle(Theme.inkSubtle)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: 580)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            GlassNavBar(background: Theme.background) {
                GlassIconButton(symbol: "xmark", label: "Fechar") { dismiss() }
            } trailing: {
                GlassCapsuleButton(title: "Restaurar compra", height: 44) { comingSoon = true }
            }
            .padding(.top, 8)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .background(Theme.background.ignoresSafeArea())
        .foregroundStyle(.white)
        .task { await app.loadConfig() }
        .alert(settingsString("noxxie Pro", locale: locale), isPresented: $comingSoon) {
            Button("OK", role: .cancel) {}
        } message: {
            SettingsText("A assinatura chega em breve.")
        }
        .alert(settingsString("noxxie Pro", locale: locale), isPresented: Binding(
            get: { trialError != nil },
            set: { if !$0 { trialError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(trialError ?? "")
        }
    }

    /// Ativa o Pro grátis do beta e, dando certo, mostra a tela do selo.
    private func startTrial() {
        guard !startingTrial else { return }
        startingTrial = true
        Task {
            defer { startingTrial = false }
            do {
                try await app.startProTrial()
                if let onShowBadge { onShowBadge() } else { dismiss() }
            } catch is CancellationError {
            } catch APIError.unauthorized {
                dismiss()
            } catch {
                trialError = error.localizedDescription
            }
        }
    }

    private var footer: some View {
        let pricing = app.config.pricing
        return VStack(alignment: .leading, spacing: 10) {
            if app.me.isPro {
                FilledButton(title: "Você já assina o noxxie Pro", symbol: "checkmark.seal.fill") {
                    if let onShowBadge { onShowBadge() } else { dismiss() }
                }
            } else if pricing.betaFree {
                VStack(alignment: .leading, spacing: 4) {
                    SettingsText("O noxxie Pro fica grátis enquanto durar a versão beta do app.")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(String(format: settingsString("Depois do beta, %@ %@.", locale: locale),
                                pricing.formattedPrice(locale: locale), ProCopy.period(pricing, locale: locale)))
                        .font(.caption)
                        .foregroundStyle(Theme.inkSubtle)
                }
                .padding(.horizontal, 4)
                FilledButton(title: "Experimente grátis", busy: startingTrial) { startTrial() }
            } else {
                (Text(verbatim: pricing.formattedPrice(locale: locale)).font(.title3.bold()).foregroundColor(.white)
                 + Text(verbatim: " " + ProCopy.period(pricing, locale: locale) + " · " + settingsString("cancele quando quiser", locale: locale))
                    .font(.subheadline).foregroundColor(Theme.inkSubtle))
                    .padding(.horizontal, 4)
                // Sem StoreKit por ora: o botão só avisa que a assinatura vem aí.
                FilledButton(title: "Assinar noxxie Pro") { comingSoon = true }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: 580)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(stops: [
                .init(color: Theme.background.opacity(0), location: 0),
                .init(color: Theme.background, location: 0.25),
            ], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea(edges: .bottom)
        }
    }
}

private extension Optional where Wrapped == User {
    var isPro: Bool { self?.isPro ?? false }
}

/// Tabela Recurso | Grátis | Pro, com a coluna Pro destacada.
private struct ComparisonTable: View {
    @Environment(\.locale) private var locale
    let rows: [ProCopy.Row]
    private let freeWidth: CGFloat = 82
    private let proWidth: CGFloat = 76

    var body: some View {
        VStack(spacing: 0) {
            line(SettingsText("Recurso").foregroundStyle(Theme.inkSubtle),
                 SettingsText("Grátis").fontWeight(.bold).foregroundStyle(Theme.inkMuted),
                 SettingsText("Pro").fontWeight(.bold).foregroundStyle(Theme.brand),
                 font: .caption, minHeight: 40)
            ForEach(rows) { row in
                separator
                line(Text(row.title).foregroundStyle(.white),
                     Text(row.free).foregroundStyle(Theme.inkSubtle),
                     Text(row.pro).fontWeight(.bold).foregroundStyle(.white),
                     font: .subheadline, minHeight: 58)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: "\(row.title): \(settingsString("Grátis", locale: locale)) \(row.free), Pro \(row.pro)"))
            }
        }
        .background(alignment: .trailing) {
            // A coluna Pro corre a tabela inteira, sem os separadores.
            Theme.brandSoft.frame(width: proWidth)
        }
        .background(Theme.card)
        .clipShape(.rect(cornerRadius: 26, style: .continuous))
    }

    private func line(_ title: some View, _ free: some View, _ pro: some View, font: Font, minHeight: CGFloat) -> some View {
        HStack(spacing: 0) {
            title.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 16).padding(.trailing, 6)
            free.frame(width: freeWidth, alignment: .trailing).padding(.trailing, 12)
            pro.frame(width: proWidth)
        }
        .font(font)
        .multilineTextAlignment(.leading)
        .padding(.vertical, 8)
        .frame(minHeight: minHeight)
    }

    private var separator: some View {
        HStack(spacing: 0) {
            Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 16)
            Color.clear.frame(width: proWidth, height: 1)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Selo

/// "noxxie Pro" nas configurações de quem assina: prévia do selo, onde ele
/// aparece e a assinatura.
struct ProBadgeSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var showingPaywall = false
    @State private var comingSoon = false

    var body: some View {
        SettingsPage("noxxie Pro") {
            if let me = app.me {
                VStack(alignment: .leading, spacing: 7) {
                    sectionTitle("Como os outros veem você")
                    ProfilePreview(user: me, showBadge: me.showsProBadge(in: .profile), status: app.presence)
                    MessagePreview(user: me, status: app.presence,
                                   inMessages: me.showsProBadge(in: .messages),
                                   inMembers: me.showsProBadge(in: .members))
                        .padding(.top, 5)
                }

                SettingsGroup("Selo Pro") {
                    toggle("Mostrar selo Pro", subtitle: "Outras pessoas veem que você assina", isOn: Binding(
                        get: { me.showProBadge != false },
                        set: { app.setProBadge(show: $0) }
                    ))
                }

                SettingsGroup("Onde aparece") {
                    placeToggle("No perfil", .profile, me)
                    SettingsDivider()
                    placeToggle("Ao lado do nome nas mensagens", .messages, me)
                    SettingsDivider()
                    placeToggle("Na lista de pessoas", .members, me)
                }
                .disabled(me.showProBadge == false)
                .opacity(me.showProBadge == false ? 0.5 : 1)

                VStack(alignment: .leading, spacing: 8) {
                    SettingsGroup("Assinatura") {
                        SettingsRow("Plano") {
                            if me.hasBetaPro {
                                SettingsText("Grátis durante o beta").foregroundStyle(Theme.muted)
                            } else {
                                Text(verbatim: app.config.pricing.formattedPrice(locale: locale) + " "
                                     + ProCopy.period(app.config.pricing, locale: locale))
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                        SettingsDivider()
                        // O Pro do beta não tem assinatura para gerenciar.
                        if !me.hasBetaPro {
                            Button { comingSoon = true } label: {
                                SettingsRow("Gerenciar assinatura") {
                                    SettingsText("Em breve").foregroundStyle(Theme.muted)
                                }
                            }
                            .buttonStyle(.plain)
                            SettingsDivider()
                        }
                        Button { showingPaywall = true } label: {
                            SettingsRow("Ver o que o Pro inclui") { SettingsChevron() }
                                .foregroundStyle(Theme.brand)
                        }
                        .buttonStyle(.plain)
                    }
                    Text(dates(me))
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                        .padding(.horizontal, 14)
                }
            }
        }
        .fullScreenCover(isPresented: $showingPaywall) {
            ProPaywallView(onShowBadge: { showingPaywall = false })
        }
        .alert(settingsString("noxxie Pro", locale: locale), isPresented: $comingSoon) {
            Button("OK", role: .cancel) {}
        } message: {
            SettingsText("A assinatura chega em breve.")
        }
        .task { await app.loadConfig() }
    }

    private func sectionTitle(_ title: String) -> some View {
        SettingsText(title).font(.subheadline.weight(.semibold))
            .foregroundStyle(.white.opacity(0.75))
            .padding(.horizontal, 14)
            .accessibilityAddTraits(.isHeader)
    }

    /// "Assinado em … · renova em … (30 dias após a contratação). Se cancelar, …"
    private func dates(_ me: User) -> String {
        if me.hasBetaPro {
            let free = settingsString("Grátis enquanto durar a versão beta do app.", locale: locale)
            guard let since = me.proSince else { return free }
            return String(format: settingsString("Ativado em %@.", locale: locale), ProCopy.date(since, locale: locale)) + " " + free
        }
        var parts: [String] = []
        if let since = me.proSince {
            parts.append(String(format: settingsString("Assinado em %@", locale: locale), ProCopy.date(since, locale: locale)))
        }
        if let until = me.proUntil {
            parts.append(String(format: settingsString("renova em %@ (%lld dias após a contratação). Se cancelar, você continua Pro até lá.", locale: locale),
                                ProCopy.date(until, locale: locale), Int64(app.config.pricing.periodDays)))
        } else {
            parts.append(settingsString("Sem data para acabar.", locale: locale))
        }
        var text = parts.joined(separator: " · ")
        if let first = text.first, me.proSince == nil { text = first.uppercased() + text.dropFirst() }
        return text
    }

    private func placeToggle(_ title: String, _ place: ProBadgePlace, _ me: User) -> some View {
        toggle(title, isOn: Binding(
            get: { me.badgePlaces.contains(place) },
            set: { on in
                var places = me.badgePlaces.filter { $0 != place }
                if on { places.append(place) }
                app.setProBadge(places: places)
            }
        ))
    }

    private func toggle(_ title: String, subtitle: String? = nil, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                SettingsText(title).font(.callout)
                if let subtitle { SettingsText(subtitle).font(.caption).foregroundStyle(Theme.muted) }
            }
        }
        .tint(Theme.brand)
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(minHeight: subtitle == nil ? 45 : 55)
    }
}

/// Cartão de perfil como os outros veem: banner, avatar, nome e o selo.
private struct ProfilePreview: View {
    let user: User
    let showBadge: Bool
    let status: PresenceStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            (EditProfileView.colors.first(where: { $0.key == user.banner })?.color ?? Theme.brand)
                .frame(height: 96)
            VStack(alignment: .leading, spacing: 4) {
                AvatarView(user: user, size: 76, status: status)
                    .padding(4).background(Theme.raised, in: Circle()).padding(.top, -40)
                HStack(spacing: 8) {
                    Text(user.name).font(.title3.bold()).lineLimit(1)
                    if showBadge { ProBadge(size: 11) }
                }
                if let pronouns = user.pronouns, !pronouns.isEmpty {
                    Text(pronouns).font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 14)
        }
        .background(Theme.raised)
        .clipShape(.rect(cornerRadius: 23))
        .accessibilityElement(children: .combine)
    }
}

/// Uma mensagem de exemplo e uma linha da lista de pessoas.
private struct MessagePreview: View {
    @Environment(\.locale) private var locale
    let user: User
    let status: PresenceStatus
    let inMessages: Bool
    let inMembers: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                AvatarView(user: user, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(user.name).font(.subheadline.bold()).lineLimit(1)
                        if inMessages { ProBadge(size: 9) }
                        Text(MessageTime.format(sample, locale: locale)).font(.caption).foregroundStyle(Theme.inkSubtle)
                    }
                    SettingsText("Bom dia! Entro na sala às 10h.").font(.subheadline)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            SettingsDivider()
            HStack(spacing: 10) {
                AvatarView(user: user, size: 30, status: status)
                Text(user.name).font(.subheadline.bold()).lineLimit(1)
                if inMembers { ProBadge(size: 9) }
                Spacer(minLength: 6)
                SettingsText("Lista de pessoas").font(.caption).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .background(Theme.raised, in: .rect(cornerRadius: 23))
        .accessibilityElement(children: .combine)
    }

    /// 09:25 de hoje, como no exemplo do desktop.
    private var sample: Date {
        Calendar.current.date(bySettingHour: 9, minute: 25, second: 0, of: Date()) ?? Date()
    }
}
