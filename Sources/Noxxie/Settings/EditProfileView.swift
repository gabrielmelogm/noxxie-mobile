import NoxxieKit
import SwiftUI

struct EditProfileView: View {
    /// As mesmas opções do app do computador. Um valor antigo, digitado à mão,
    /// continua na lista para não sumir ao abrir a tela.
    static let pronouns: [(value: String, label: String)] = [
        ("", "Prefiro não informar"),
        ("ela/dela", "Ela/dela"),
        ("ele/dele", "Ele/dele"),
        ("elu/delu", "Elu/delu"),
        ("ela/dela e ele/dele", "Ela/dela e ele/dele"),
        ("qualquer pronome", "Qualquer pronome"),
    ]

    private var pronounOptions: [(value: String, label: String)] {
        let saved = original.pronouns ?? ""
        guard !saved.isEmpty, !Self.pronouns.contains(where: { $0.value == saved }) else { return Self.pronouns }
        return Self.pronouns + [(saved, saved)]
    }

    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var original: User
    @State private var name: String
    @State private var pronouns: String
    @State private var bio: String
    @State private var banner: String
    @State private var avatarChange: ProfileChanges.Media?
    @State private var bannerChange: ProfileChanges.Media?
    @State private var picker: MediaField?
    @State private var saving = false
    @State private var confirmingDiscard = false
    @State private var error: String?

    private enum MediaField: String, Identifiable {
        case avatar, banner
        var id: Self { self }
    }

    private static let colors: [(key: String, title: String, color: Color)] = [
        ("brand", "Lima", Theme.brand), ("green", "Verde", Color(hex: 0x3BA55D)),
        ("amber", "Âmbar", Color(hex: 0xF0B232)), ("red", "Vermelho", Color(hex: 0xED4245)),
        ("graphite", "Grafite", Color(hex: 0x414141)),
    ]

    init(user: User) {
        _original = State(initialValue: user)
        _name = State(initialValue: user.name)
        _pronouns = State(initialValue: user.pronouns ?? "")
        _bio = State(initialValue: user.bio ?? "")
        _banner = State(initialValue: user.banner ?? "brand")
    }

    private var changes: ProfileChanges {
        var result = ProfileChanges()
        if name != original.name { result.name = name }
        if pronouns != (original.pronouns ?? "") { result.pronouns = pronouns }
        if bio != (original.bio ?? "") { result.bio = bio }
        if banner != (original.banner ?? "brand") { result.banner = banner }
        result.avatarGif = avatarChange
        result.bannerGif = bannerChange
        return result
    }

    private var preview: User {
        var user = original
        user.name = name.isEmpty ? original.name : name
        switch avatarChange {
        case .replace(let gif):
            user.avatar = gif.url
            user.avatarStill = gif.still
            user.avatarSource = "gif"
        case .remove:
            user.avatar = nil
            user.avatarStill = nil
            user.avatarSource = nil
        case nil: break
        }
        switch bannerChange {
        case .replace(let gif):
            user.bannerGif = gif.url
            user.bannerStill = gif.still
        case .remove:
            user.bannerGif = nil
            user.bannerStill = nil
        case nil: break
        }
        return user
    }

    var body: some View {
        SettingsPage("Perfil", back: goBack) {
            Button(action: save) { SettingsPill(title: "Salvar") }
                .buttonStyle(.plain)
                .opacity(changes.isEmpty ? 0.4 : 1)
                .disabled(changes.isEmpty || app.savingProfile || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } content: {
            profileCard
            if let error { Text(error).font(.footnote).foregroundStyle(Color(hex: 0xFF858C)) }
            SettingsGroup("Avatar") {
                mediaButton("Trocar avatar", color: Theme.brand) { picker = .avatar }
                mediaButton("Remover", color: Color(hex: 0xFF858C)) { remove(.avatar) }
                    .disabled(preview.avatarSource != "gif").opacity(preview.avatarSource == "gif" ? 1 : 0.45)
            }
            VStack(alignment: .leading, spacing: 8) {
                SettingsGroup("Sobre você") {
                    SettingsRow("Nome") {
                        TextField(settingsString("Nome", locale: locale), text: $name)
                            .multilineTextAlignment(.trailing)
                    }
                    SettingsDivider()
                    SettingsRow("Pronomes") {
                        Picker(settingsString("Pronomes", locale: locale), selection: $pronouns) {
                            ForEach(pronounOptions, id: \.value) { option in
                                Text(settingsString(option.label, locale: locale)).tag(option.value)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(Theme.muted)
                    }
                }
                SettingsNote("O nome aparece nas mensagens e chamadas.")
            }
            SettingsGroup("Cor do banner") {
                HStack(spacing: 12) {
                    ForEach(Self.colors, id: \.key) { option in
                        Button { banner = option.key } label: {
                            Circle().fill(option.color)
                                .frame(width: 33, height: 33)
                                .overlay {
                                    if banner == option.key {
                                        Image(systemName: "checkmark").font(.caption.bold())
                                            .foregroundStyle(option.key == "brand" ? .black : .white)
                                    }
                                }
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(settingsString(option.title, locale: locale)))
                        .accessibilityAddTraits(banner == option.key ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                SettingsDivider()
                mediaButton("Trocar GIF do banner", color: Theme.brand) { picker = .banner }
                if preview.bannerGif != nil {
                    mediaButton("Remover GIF do banner", color: Color(hex: 0xFF858C)) { remove(.banner) }
                }
            }
            SettingsGroup("Sobre mim") {
                TextField(settingsString("Escreva uma breve descrição", locale: locale), text: $bio, axis: .vertical)
                    .lineLimit(3...6)
                    .font(.callout)
                    .padding(14)
            }
        }
        .disabled(saving)
        .confirmationDialog(settingsString("Descartar alterações?", locale: locale), isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button(settingsString("Descartar", locale: locale), role: .destructive) { dismiss() }
        }
        .sheet(item: $picker) { field in
            NavigationStack {
                GifPicker(onPick: { gif in
                    switch field {
                    case .avatar: avatarChange = .replace(gif)
                    case .banner: bannerChange = .replace(gif)
                    }
                    picker = nil
                }, pickAccessibilityTitle: settingsString("Escolher GIF", locale: locale))
                .padding(.horizontal, 14)
                .navigationTitle(settingsString(field == .avatar ? "Trocar avatar" : "Trocar GIF do banner", locale: locale))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(settingsString("Fechar", locale: locale)) { picker = nil }
                    }
                }
            }
        }
    }

    private var profileCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { size in
                let image = reduceMotion ? preview.bannerStill : preview.bannerGif
                (Self.colors.first(where: { $0.key == banner })?.color ?? Theme.brand)
                    .overlay {
                        if let image {
                            GifArtwork(path: image, fallback: preview.bannerStill, animated: !reduceMotion, contentMode: .fill)
                                .frame(width: size.size.width, height: size.size.height)
                        }
                    }
                    .clipped()
            }
            .frame(height: 84)
            VStack(alignment: .leading, spacing: 4) {
                AvatarView(user: preview, size: 70, status: app.presence, animated: true)
                    .padding(4).background(Theme.raised, in: Circle()).padding(.top, -35)
                Text(preview.name).font(.title3.bold())
                if !pronouns.isEmpty { Text(pronouns).font(.footnote).foregroundStyle(Theme.muted) }
                if !bio.isEmpty {
                    Text(bio).font(.footnote).padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.04), in: .rect(cornerRadius: 14))
                        .padding(.top, 5)
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 14)
        }
        .background(Theme.raised)
        .clipShape(.rect(cornerRadius: 23))
    }

    private func mediaButton(_ title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            SettingsText(title).font(.callout.weight(.semibold)).foregroundStyle(color)
                .frame(maxWidth: .infinity, minHeight: 45, alignment: .leading)
                .padding(.horizontal, 14).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func remove(_ field: MediaField) {
        switch field {
        case .avatar: avatarChange = original.avatarSource == "gif" ? .remove : nil
        case .banner: bannerChange = original.bannerGif != nil ? .remove : nil
        }
    }

    private func goBack() {
        if changes.isEmpty { dismiss() } else { confirmingDiscard = true }
    }

    private func save() {
        saving = true
        error = nil
        let changes = self.changes
        Task {
            defer { saving = false }
            do {
                let user = try await app.saveProfile(changes)
                original = user
                name = user.name
                pronouns = user.pronouns ?? ""
                bio = user.bio ?? ""
                banner = user.banner ?? "brand"
                avatarChange = nil
                bannerChange = nil
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
