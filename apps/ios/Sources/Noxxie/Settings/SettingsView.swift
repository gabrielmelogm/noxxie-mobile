import NoxxieKit
import SwiftUI

struct SettingsView: View {
    let onClose: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var path: [Page] = []
    @State private var query = ""
    @State private var savingLanguage = false
    @State private var languageError: String?
    @AppStorage(CameraPreferences.effectKey) private var cameraEffect = CameraEffect.none
    @State private var showingPaywall = false
    @FocusState private var searching: Bool

    private enum Page: Hashable {
        case account, profile, notifications, voice, camera, pro, blocked
    }

    var body: some View {
        NavigationStack(path: $path) {
            SettingsPage("Configurações", close: onClose) {
                if matches("Editar perfil", "Nome", "Pronomes", "Avatar", "Banner"), let me = app.me {
                    Button { open(.profile) } label: {
                        HStack(spacing: 12) {
                            AvatarView(user: me, size: 69, status: app.presence)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text(me.name).font(.title3.bold())
                                    if me.showsProBadge(in: .profile) { ProBadge(size: 10) }
                                }
                                if let pronouns = me.pronouns, !pronouns.isEmpty {
                                    Text(pronouns).font(.caption).foregroundStyle(Theme.muted)
                                }
                                SettingsText("Editar perfil").font(.caption.bold()).foregroundStyle(Theme.brand)
                            }
                            Spacer()
                            SettingsChevron()
                        }
                        .padding(.horizontal, 13)
                        .frame(minHeight: 83)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 8)
                }
                if matches("Noxxie Pro", "Pro", "Assinatura", "Selo Pro", "Plano") {
                    SettingsGroup {
                        Button(action: openPro) {
                            SettingsRow("Noxxie Pro", subtitle: app.me?.isPro == true ? "Seu selo e sua assinatura" : "Tela em alta e salas maiores",
                                        icon: "sparkles", highlighted: true) {
                                ProBadge(size: 10)
                                SettingsChevron()
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                accountGroup
                if matches("Pessoas bloqueadas", "Bloquear", "Desbloquear") {
                    SettingsGroup {
                        link("Pessoas bloqueadas", icon: "nosign", to: .blocked)
                    }
                }
                if matches("Voz e vídeo", "Microfone", "Som", "Sensibilidade")
                    || matches("Fundo da câmera", "Desfoque", "Imagem") {
                    SettingsGroup("Chamadas") {
                        if matches("Voz e vídeo", "Microfone", "Som", "Sensibilidade") {
                            link("Voz e vídeo", icon: "mic", highlighted: true, to: .voice)
                            if matches("Fundo da câmera", "Desfoque", "Imagem") { SettingsDivider(inset: 50) }
                        }
                        if matches("Fundo da câmera", "Desfoque", "Imagem") {
                            link("Fundo da câmera", icon: "video", detail: cameraEffect.label, to: .camera)
                        }
                    }
                }
                if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   !matches("Noxxie Pro", "Pro", "Assinatura", "Selo Pro", "Plano", "Editar perfil", "Nome", "Pronomes", "Avatar", "Banner", "Conta", "E-mail", "Login",
                            "Excluir conta", "Notificações", "Avisos", "Idiomas", "Idioma", "Voz e vídeo", "Microfone",
                            "Som", "Sensibilidade", "Fundo da câmera", "Desfoque", "Imagem",
                            "Pessoas bloqueadas", "Bloquear", "Desbloquear") {
                    SettingsText("Nenhuma configuração encontrada.").foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 32)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { searchBar }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .account: AccountSettingsView(onEdit: { open(.profile) })
                case .profile:
                    if let user = app.me { EditProfileView(user: user) }
                case .notifications: NotificationSettingsView()
                case .blocked: BlockedPeopleView()
                case .voice: VoiceSettingsView()
                case .camera: CameraSettingsView()
                case .pro: ProBadgeSettingsView()
                }
            }
        }
        .fullScreenCover(isPresented: $showingPaywall) {
            ProPaywallView(onShowBadge: {
                showingPaywall = false
                open(.pro)
            })
        }
    }

    /// Quem assina vai para a tela do selo; os outros veem o paywall.
    private func openPro() {
        searching = false
        if app.me?.isPro == true { open(.pro) } else { showingPaywall = true }
    }

    @ViewBuilder
    private var accountGroup: some View {
        if matches("Conta", "E-mail", "Login", "Excluir conta") || matches("Notificações", "Avisos", "Som")
            || matches("Idioma", "Idiomas") {
            SettingsGroup("Conta") {
                if matches("Conta", "E-mail", "Login", "Excluir conta") {
                    link("Conta", icon: "person", detail: app.provider?.label, highlighted: true, to: .account)
                    if matches("Notificações", "Avisos", "Som") || matches("Idioma", "Idiomas") {
                        SettingsDivider(inset: 50)
                    }
                }
                if matches("Notificações", "Avisos", "Som") {
                    link("Notificações", icon: "bell", to: .notifications)
                    if matches("Idioma", "Idiomas") { SettingsDivider(inset: 50) }
                }
                if matches("Idioma", "Idiomas") {
                    Menu {
                        ForEach(InterfaceLanguage.allCases, id: \.self) { language in
                            Button { save(language) } label: {
                                if language == app.language {
                                    Label(settingsString(language.label, locale: locale), systemImage: "checkmark")
                                } else {
                                    SettingsText(language.label)
                                }
                            }
                        }
                    } label: {
                        SettingsRow("Idioma", icon: "globe") {
                            if savingLanguage { ProgressView() } else {
                                SettingsText(app.language.label).foregroundStyle(Theme.muted)
                                SettingsChevron("chevron.up.chevron.down")
                            }
                        }
                    }
                    .disabled(savingLanguage)
                    .buttonStyle(.plain)
                }
            }
            if let languageError { Text(languageError).font(.footnote).foregroundStyle(Theme.status(.dnd)) }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted).accessibilityHidden(true)
            TextField(settingsString("Buscar", locale: locale), text: $query)
                .focused($searching)
                .submitLabel(.search)
                .onSubmit { searching = false }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").frame(minWidth: 36, minHeight: 44)
                }
                .foregroundStyle(Theme.muted)
                .accessibilityLabel(Text(settingsString("Limpar busca", locale: locale)))
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(.regularMaterial, in: Capsule())
        .overlay { Capsule().strokeBorder(.white.opacity(0.2)).allowsHitTesting(false) }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: 580)
        .frame(maxWidth: .infinity)
        .background(Theme.background)
    }

    private func link(_ title: String, icon: String, detail: String? = nil, highlighted: Bool = false, to page: Page) -> some View {
        Button { open(page) } label: {
            SettingsRow(title, icon: icon, highlighted: highlighted) {
                if let detail { SettingsText(detail).foregroundStyle(Theme.muted) }
                SettingsChevron()
            }
        }
        .buttonStyle(.plain)
    }

    private func open(_ page: Page) {
        searching = false
        path.append(page)
    }

    private func matches(_ keywords: String...) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty || keywords.contains {
            settingsString($0, locale: locale).range(of: term, options: [.caseInsensitive, .diacriticInsensitive], locale: locale) != nil
        }
    }

    private func save(_ language: InterfaceLanguage) {
        guard language != app.language, !app.savingProfile else { return }
        savingLanguage = true
        languageError = nil
        Task {
            defer { savingLanguage = false }
            var changes = ProfileChanges()
            changes.language = language
            do {
                _ = try await app.saveProfile(changes)
            } catch is CancellationError {
            } catch {
                languageError = error.localizedDescription
            }
        }
    }
}

extension AppModel.Provider {
    var label: String { self == .google ? "Google" : "Discord" }
}

extension InterfaceLanguage {
    var label: String {
        switch self {
        case .system: "Igual ao sistema"
        case .portuguese: "Português"
        case .english: "English"
        case .spanish: "Español"
        }
    }

    var locale: Locale {
        if self != .system { return Locale(identifier: rawValue) }
        let language = Locale.preferredLanguages.first?.split(separator: "-").first
        switch language {
        case "en": return Locale(identifier: "en")
        case "es": return Locale(identifier: "es")
        default: return Locale(identifier: "pt-BR")
        }
    }
}
