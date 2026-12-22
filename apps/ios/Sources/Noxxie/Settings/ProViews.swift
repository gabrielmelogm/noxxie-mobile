import NoxxieKit
import SwiftUI

// O selo do Noxxie Pro e a tela dele, só para quem já é Pro. O app não vende
// nem anuncia o Pro: a App Store só aceita vendas pela compra dentro do app.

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

// MARK: - Selo

/// "Noxxie Pro" nas configurações de quem é Pro: prévia do selo e onde ele
/// aparece.
struct ProBadgeSettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        SettingsPage("Noxxie Pro") {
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
                    toggle("Mostrar selo Pro", subtitle: "Outras pessoas veem que você é Pro", isOn: Binding(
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
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        SettingsText(title).font(.subheadline.weight(.semibold))
            .foregroundStyle(.white.opacity(0.75))
            .padding(.horizontal, 14)
            .accessibilityAddTraits(.isHeader)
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
