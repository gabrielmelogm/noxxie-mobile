import NoxxieKit
import SwiftUI

struct AccountSettingsView: View {
    let onEdit: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var showsEmail = false
    @State private var confirmingDelete = false
    @State private var confirmingSignOut = false
    @State private var deleting = false
    @State private var error: String?

    var body: some View {
        SettingsPage("Conta") {
            if let me = app.me {
                VStack(spacing: 7) {
                    AvatarView(user: me, size: 70, status: app.presence)
                    Text(me.name).font(.title3.bold())
                    if let pronouns = me.pronouns, !pronouns.isEmpty {
                        Text(pronouns).font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 6)
                SettingsGroup("Informações") {
                    Button(action: onEdit) {
                        SettingsRow("Nome de exibição") {
                            Text(me.name).foregroundStyle(Theme.muted)
                            SettingsChevron()
                        }
                    }
                    .buttonStyle(.plain)
                    SettingsDivider()
                    emailRow(me.email)
                    SettingsDivider()
                    SettingsRow("Login", subtitle: app.provider?.label, icon: "person.crop.circle.badge.checkmark") {
                        Label {
                            SettingsText("Conectada")
                        } icon: {
                            Circle().frame(width: 5, height: 5)
                        }
                        .font(.caption2.bold())
                        .foregroundStyle(Color(hex: 0x63DB95))
                        .padding(.horizontal, 7).padding(.vertical, 4)
                        .background(Color(hex: 0x20392B), in: Capsule())
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                SettingsGroup {
                    Button(role: .destructive) { confirmingDelete = true } label: {
                        Group {
                            if deleting { ProgressView() } else { SettingsText("Excluir conta").fontWeight(.semibold) }
                        }
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .foregroundStyle(Color(hex: 0xFF858C))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                SettingsNote("Suas mensagens ficam nos servidores, mas seu nome vira “Usuário removido”. Não dá para desfazer.")
                if let error {
                    Text(error).font(.footnote).foregroundStyle(Color(hex: 0xFF858C)).padding(.horizontal, 14)
                }
            }
            SettingsGroup {
                Menu {
                    ForEach([PresenceStatus.online, .idle, .dnd], id: \.self) { status in
                        Button { app.setPresence(status) } label: {
                            Label(settingsString(Theme.statusLabel(status), locale: locale),
                                  systemImage: status == app.presence ? "checkmark.circle.fill" : "circle")
                        }
                    }
                } label: {
                    SettingsRow("Status") {
                        Circle().fill(Theme.status(app.presence)).frame(width: 8, height: 8)
                        SettingsText(Theme.statusLabel(app.presence)).foregroundStyle(Theme.muted)
                        SettingsChevron("chevron.up.chevron.down")
                    }
                }
                .buttonStyle(.plain)
                SettingsDivider()
                SettingsRow("Conexão") {
                    SettingsText(app.connected ? "Conectado" : "Reconectando…").foregroundStyle(Theme.muted)
                }
                SettingsDivider()
                SettingsRow("Versão") {
                    Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—")
                        .foregroundStyle(Theme.muted)
                }
                SettingsDivider()
                Link(destination: LegalPages.terms(locale)) {
                    SettingsRow("Termos de Serviço") { SettingsChevron("arrow.up.right") }
                }
                .buttonStyle(.plain)
                SettingsDivider()
                Link(destination: LegalPages.privacy(locale)) {
                    SettingsRow("Política de Privacidade") { SettingsChevron("arrow.up.right") }
                }
                .buttonStyle(.plain)
                SettingsDivider()
                Button(role: .destructive) { confirmingSignOut = true } label: {
                    SettingsRow("Sair") { SettingsChevron() }
                        .foregroundStyle(Color(hex: 0xFF858C))
                }
                .buttonStyle(.plain)
            }
        }
        .disabled(deleting)
        .confirmationDialog(settingsString("Excluir sua conta?", locale: locale), isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button(settingsString("Excluir definitivamente", locale: locale), role: .destructive) { delete() }
        } message: {
            SettingsText("Sua conta, suas conversas diretas e seus arquivos serão apagados. Essa ação é permanente.")
        }
        .confirmationDialog(settingsString("Sair da sua conta?", locale: locale), isPresented: $confirmingSignOut, titleVisibility: .visible) {
            Button(settingsString("Sair", locale: locale), role: .destructive) { Task { await app.signOut() } }
        }
    }

    private func emailRow(_ email: String?) -> some View {
        SettingsRow("E-mail", subtitle: email.map { showsEmail ? $0 : masked($0) } ?? "—") {
            if let email, !email.isEmpty {
                Button { showsEmail.toggle() } label: { SettingsPill(title: showsEmail ? "Ocultar" : "Mostrar") }
                    .buttonStyle(.plain)
            }
        }
    }

    private func masked(_ email: String) -> String {
        guard let at = email.lastIndex(of: "@"), at != email.startIndex else { return "••••" }
        return "\(email.prefix(1))••••\(email[at...])"
    }

    private func delete() {
        deleting = true
        error = nil
        Task {
            defer { deleting = false }
            do {
                try await app.deleteAccount()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
