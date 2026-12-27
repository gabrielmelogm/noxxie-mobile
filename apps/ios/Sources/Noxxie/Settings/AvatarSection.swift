import Accessibility
import NoxxieKit
import PhotosUI
import SwiftUI

/// O avatar na tela Perfil: de onde ele vem, quanto ocupa e a folha para trocar.
/// Tudo aqui salva na hora e não mexe no que está sendo editado no resto da tela.
struct AvatarSection: View {
    @Environment(AppModel.self) private var app
    @Environment(VoiceModel.self) private var voice
    @Environment(\.locale) private var locale
    let user: User
    /// Aviso curto, mostrado pela tela.
    @Binding var notice: String?

    @State private var sheet: Sheet?
    @State private var cover: Cover?
    /// O que fazer quando a folha ou a câmera terminar de fechar: o iOS não
    /// apresenta uma tela enquanto outra está saindo.
    @State private var next: Step?
    @State private var choosingSource = false
    @State private var choosingPhoto = false
    @State private var confirmingRemoval = false
    @State private var selection: PhotosPickerItem?
    @State private var discord: DiscordStatus?
    @State private var discordChecked = false
    @State private var busy = false
    @State private var error: String?

    private enum Sheet: Identifiable {
        case options, gif
        var id: Self { self }
    }

    private enum Cover: Identifiable {
        case camera
        case crop(AvatarPhoto)

        var id: String {
            switch self {
            case .camera: "camera"
            case .crop(let photo): photo.id.uuidString
            }
        }
    }

    private enum Step {
        case photo, gif, discord, remove
        case crop(Data)
    }

    var body: some View {
        SettingsGroup("Avatar") {
            row
                .confirmationDialog(text("Carregar foto"), isPresented: $choosingSource, titleVisibility: .visible) {
                    Button(text("Tirar foto"), action: openCamera)
                    Button(text("Escolher da galeria")) { choosingPhoto = true }
                    Button(text("Cancelar"), role: .cancel) {}
                }
            if let error {
                SettingsDivider()
                Text(error).font(.footnote).foregroundStyle(Theme.dangerText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 10)
            }
        }
        .task { await checkDiscord() }
        .sheet(item: $sheet, onDismiss: runNext) { sheet in
            switch sheet {
            case .options: options
            case .gif: gifs
            }
        }
        .fullScreenCover(item: $cover, onDismiss: runNext) { cover in
            switch cover {
            case .camera:
                AvatarCamera { data in
                    next = data.map(Step.crop)
                    self.cover = nil
                }
                .ignoresSafeArea()
            case .crop(let photo):
                AvatarCropView(photo: photo, onCancel: { self.cover = nil }, onSave: upload)
            }
        }
        .photosPicker(isPresented: $choosingPhoto, selection: $selection, matching: .images, preferredItemEncoding: .current)
        .onChange(of: selection) { _, item in
            if let item { open(item) }
        }
        .alert(text("Remover foto?"), isPresented: $confirmingRemoval) {
            Button(text("Remover foto"), role: .destructive) {
                change(notice: "Foto removida") { _ = try await app.removeAvatar() }
            }
            Button(text("Cancelar"), role: .cancel) {}
        } message: {
            SettingsText("Fica o avatar padrão com a sua inicial. Você pode colocar outra quando quiser.")
        }
    }

    // MARK: - Linha

    private var row: some View {
        HStack(spacing: 12) {
            AvatarView(user: user, size: 52, animated: true)
            VStack(alignment: .leading, spacing: 2) {
                SettingsText(title).font(.callout.weight(.semibold))
                if let note { Text(note).font(.caption).foregroundStyle(Theme.muted) }
            }
            Spacer(minLength: 6)
            if busy {
                ProgressView().frame(minWidth: 44, minHeight: 44)
            } else {
                Button { sheet = .options } label: { SettingsPill(title: "Alterar") }
                    .buttonStyle(.plain)
                    .disabled(app.savingProfile)
                    .accessibilityLabel(Text(text("Alterar avatar")))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var title: String {
        switch user.avatarOrigin {
        case .none: "Avatar padrão"
        case .upload, .other: "Sua foto"
        case .gif: "GIF do Klipy"
        case .discord: "Foto do Discord"
        case .google: "Foto do Google"
        }
    }

    private var note: String? {
        switch user.avatarOrigin {
        case .none: text("Sem foto, aparece a sua inicial")
        case .discord: text("Acompanha a foto do Discord")
        case .gif, .google: text("Não ocupa espaço na nuvem")
        case .upload:
            user.avatarBytes.map {
                String(format: text("Ocupa %@ dos seus %@ na nuvem"), PlanText.fileSize($0, locale: locale),
                       PlanText.storage((user.limits ?? app.config.plans.free).storageBytes, locale: locale))
            }
        case .other: nil
        }
    }

    // MARK: - Folhas

    private var options: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SettingsText("Alterar avatar").font(.title3.bold())
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
                SettingsGroup {
                    option("Carregar foto", note: text("Da galeria ou da câmera. Você recorta em círculo e a gente compacta."),
                           symbol: "photo", step: .photo)
                    SettingsDivider(inset: 54)
                    option("Usar GIF", note: text("Do Klipy. Não ocupa seu espaço na nuvem."), symbol: "sparkles", step: .gif)
                    SettingsDivider(inset: 54)
                    option("Usar foto do Discord", note: discordNote, symbol: "link", enabled: discord?.account != nil, step: .discord)
                    SettingsDivider(inset: 54)
                    option("Remover foto", note: text("Volta para o avatar padrão com a inicial."), symbol: "trash",
                           enabled: user.avatarOrigin != .none, danger: true, step: .remove)
                }
                Button { sheet = nil } label: {
                    SettingsText("Cancelar").font(.callout.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.raised, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 22)
        }
        .foregroundStyle(.white)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.background)
        .task { await checkDiscord() }
    }

    private var discordNote: String {
        if let account = discord?.account {
            return String(format: text("Conectado como %@. Acompanha a foto de lá."), account.name)
        }
        // O app do iPhone ainda não tem a tela Conexões.
        return text(discordChecked ? "Conecte o Discord em Conexões, no app do computador, para usar." : "Verificando a conexão…")
    }

    private func option(_ title: String, note: String, symbol: String, enabled: Bool = true, danger: Bool = false, step: Step) -> some View {
        Button {
            next = step
            sheet = nil
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    SettingsText(title).font(.callout.weight(.semibold))
                    Text(note).font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(danger ? Theme.dangerText : .white)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 14).padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }

    private var gifs: some View {
        NavigationStack {
            GifPicker(onPick: { gif in
                sheet = nil
                change(notice: "GIF salvo como avatar") {
                    var changes = ProfileChanges()
                    changes.avatarGif = .replace(gif)
                    _ = try await app.saveProfile(changes)
                }
            }, pickAccessibilityTitle: text("Escolher GIF"))
            .padding(.horizontal, 14)
            .navigationTitle(text("Usar GIF"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text("Fechar")) { sheet = nil }
                }
            }
        }
    }

    // MARK: - Ações

    private func text(_ key: String) -> String { settingsString(key, locale: locale) }

    private func runNext() {
        guard let step = next else { return }
        next = nil
        switch step {
        case .photo:
            // A câmera da chamada e a do sistema não funcionam juntas.
            let camera = AvatarCamera.available && voice.localCamera == nil && !voice.startingCamera
            if camera { choosingSource = true } else { choosingPhoto = true }
        case .gif: sheet = .gif
        case .discord: change(notice: "Usando a foto do Discord") { _ = try await app.useDiscordAvatar() }
        case .remove: confirmingRemoval = true
        case .crop(let data):
            change { cover = .crop(try await AvatarPhoto.open(data, limited: false)) }
        }
    }

    private func openCamera() {
        change {
            try await AvatarCamera.requestAccess()
            cover = .camera
        }
    }

    private func open(_ item: PhotosPickerItem) {
        selection = nil
        change {
            guard let data = try? await item.loadTransferable(type: Data.self) else { throw AvatarPhoto.Problem.unreadable }
            cover = .crop(try await AvatarPhoto.open(data))
        }
    }

    private func upload(_ photo: AvatarPhoto, _ jpeg: Data) async throws {
        let saved = try await app.uploadAvatar(jpeg)
        error = nil
        cover = nil
        if let bytes = saved.avatarBytes {
            notice = String(format: text("Foto salva · %@ → %@"), PlanText.fileSize(Int64(photo.originalBytes), locale: locale),
                            PlanText.fileSize(bytes, locale: locale))
        } else {
            notice = text("Foto salva")
        }
    }

    private func change(notice done: String? = nil, _ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await action()
                if let done { notice = text(done) }
            } catch is CancellationError {
            } catch {
                self.error = text(error.localizedDescription)
            }
        }
    }

    private func checkDiscord() async {
        // Servidor sem Discord ou sem conexão: a opção fica desabilitada.
        if let status = try? await app.api.discordStatus() { discord = status }
        discordChecked = true
    }
}

/// Aviso curto no pé da tela, que some sozinho.
struct SettingsNotice: ViewModifier {
    @Binding var text: String?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let text {
                    Text(text).font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .glass(in: Capsule(), interactive: false)
                        .padding(.horizontal, 20).padding(.bottom, 14)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: text)
            .task(id: text) {
                guard let text else { return }
                AccessibilityNotification.Announcement(text).post()
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { self.text = nil }
            }
    }
}
