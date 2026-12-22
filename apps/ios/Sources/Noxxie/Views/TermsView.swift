import NoxxieKit
import SwiftUI

/// "Termos de Serviço" e "Política de Privacidade", que abrem o site no
/// idioma do app.
struct LegalLinks: View {
    @Environment(\.locale) private var locale

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { links }
            VStack(spacing: 4) { links }
        }
        .font(.footnote.weight(.semibold))
        .tint(Theme.brand)
    }

    @ViewBuilder
    private var links: some View {
        Link(settingsString("Termos de Serviço", locale: locale), destination: LegalPages.terms(locale))
            .frame(minHeight: 44)
        Link(settingsString("Política de Privacidade", locale: locale), destination: LegalPages.privacy(locale))
            .frame(minHeight: 44)
    }
}

/// Aparece no lugar do app enquanto a conta não aceitou os termos em vigor.
/// Quem não aceita pode sair da conta ou excluí-la.
struct TermsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @State private var agreed = false
    @State private var oldEnough = false
    @State private var busy = false
    @State private var error: String?
    @State private var confirmingDelete = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                NoxxieLogo(size: 56).padding(.top, 32)
                VStack(alignment: .leading, spacing: 6) {
                    SettingsText("Antes de continuar").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    SettingsText("Para usar o Noxxie, aceite as regras que valem para todo mundo.").foregroundStyle(Theme.muted)
                }
                VStack(alignment: .leading, spacing: 12) {
                    rule("Assédio, ameaças e discurso de ódio não são tolerados.")
                    rule("Conteúdo ilegal ou que explore menores leva à exclusão da conta.")
                    rule("A equipe do Noxxie pode remover conteúdo e suspender contas que quebrem as regras.")
                }
                LegalLinks()
                SettingsGroup {
                    check("Li e aceito os Termos de Serviço e a Política de Privacidade.", isOn: $agreed)
                    SettingsDivider()
                    check("Tenho 13 anos ou mais e, se for menor de 18, tenho autorização dos meus pais ou responsáveis.", isOn: $oldEnough)
                }
                if let error {
                    Text(error).font(.footnote).foregroundStyle(Theme.dangerText)
                }
                FilledButton(title: "Aceitar e continuar", enabled: agreed && oldEnough, busy: busy) {
                    run { try await app.acceptTerms() }
                }
                HStack {
                    Button { Task { await app.signOut() } } label: { SettingsText("Sair da conta") }
                    Spacer()
                    Button(role: .destructive) { confirmingDelete = true } label: { SettingsText("Excluir conta") }
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .disabled(busy)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .frame(maxWidth: 580)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background.ignoresSafeArea())
        .foregroundStyle(.white)
        // A pessoa pode ter aceitado em outro aparelho.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await app.reloadMe() } }
        }
        .confirmationDialog(settingsString("Excluir sua conta?", locale: locale), isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button(settingsString("Excluir definitivamente", locale: locale), role: .destructive) {
                run { try await app.deleteAccount() }
            }
        } message: {
            SettingsText("Sua conta, suas conversas diretas e seus arquivos serão apagados. Essa ação é permanente.")
        }
    }

    private func rule(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "checkmark.shield").foregroundStyle(Theme.brand).accessibilityHidden(true)
            SettingsText(text).font(.subheadline)
        }
    }

    private func check(_ text: String, isOn: Binding<Bool>) -> some View {
        Button { isOn.wrappedValue.toggle() } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isOn.wrappedValue ? "checkmark.square.fill" : "square")
                    .font(.title3)
                    .foregroundStyle(isOn.wrappedValue ? Theme.brand : Theme.muted)
                    .accessibilityHidden(true)
                SettingsText(text).font(.subheadline).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
    }

    private func run(_ operation: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await operation()
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
