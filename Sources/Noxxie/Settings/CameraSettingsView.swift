import AVFoundation
import PhotosUI
import SwiftUI

struct CameraSettingsView: View {
    @Environment(VoiceModel.self) private var voice
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    @AppStorage(CameraPreferences.effectKey) private var effect = CameraEffect.none
    @AppStorage(CameraPreferences.positionKey) private var position = CameraPosition.front
    @AppStorage(CameraPreferences.mirroredKey) private var mirrored = true
    @AppStorage(CameraPreferences.useInCallsKey) private var useInCalls = true
    @State private var previewEnabled = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    @State private var camera: CallCamera?
    @State private var imageSelection: PhotosPickerItem?
    @State private var importingImage = false
    @State private var hasImage = FileManager.default.fileExists(atPath: CameraPreferences.imageURL.path)
    @State private var error: String?

    private enum Mode: Hashable { case none, blur, image }

    var body: some View {
        let shouldPreview = previewEnabled && scenePhase != .background && voice.localCamera == nil && !voice.startingCamera
        let imageAction = settingsString(hasImage ? "Trocar imagem" : "Escolher imagem", locale: locale)
        let isImporting = importingImage
        SettingsPage("Fundo da câmera") {
            VStack(spacing: 12) {
                preview
                SettingsSegments(options: [(Mode.none, "Nenhum"), (.blur, "Desfoque"), (.image, "Imagem")], selection: mode)
            }
            if mode.wrappedValue == .blur {
                VStack(alignment: .leading, spacing: 7) {
                    SettingsText("Intensidade").font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.75)).padding(.horizontal, 14)
                    HStack(spacing: 10) {
                        intensity(.light, label: "Leve")
                        intensity(.strong, label: "Forte")
                    }
                    SettingsNote("Só o que está atrás de você fica desfocado.")
                }
            }
            if mode.wrappedValue == .image {
                SettingsGroup {
                    PhotosPicker(selection: $imageSelection, matching: .images) {
                        HStack(spacing: 10) {
                            Image(systemName: "photo").accessibilityHidden(true)
                            Text(imageAction).font(.callout)
                            Spacer()
                            if isImporting {
                                ProgressView()
                            } else {
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.muted).accessibilityHidden(true)
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 45)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(importingImage)
                }
                SettingsNote("A imagem fica neste aparelho.")
            }
            if let error { SettingsText(error).font(.footnote).foregroundStyle(Color(hex: 0xFF858C)) }
            SettingsGroup("Câmera") {
                Menu {
                    ForEach(CameraPosition.allCases, id: \.self) { item in
                        Button { position = item } label: {
                            if item == position {
                                Label(settingsString(item.label, locale: locale), systemImage: "checkmark")
                            } else {
                                SettingsText(item.label)
                            }
                        }
                    }
                } label: {
                    SettingsRow("Câmera") {
                        SettingsText(position.label).foregroundStyle(Theme.muted)
                        SettingsChevron("chevron.up.chevron.down")
                    }
                }
                .buttonStyle(.plain)
                SettingsDivider()
                Toggle(isOn: $mirrored) { SettingsText("Espelhar minha prévia") }
                    .font(.callout).tint(Theme.brand).padding(.horizontal, 14).frame(minHeight: 45)
                SettingsDivider()
                Toggle(isOn: $useInCalls) { SettingsText("Usar em todas as chamadas") }
                    .font(.callout).tint(Theme.brand).padding(.horizontal, 14).frame(minHeight: 45)
            }
        }
        .task(id: shouldPreview ? position : nil) {
            stopPreview()
            if shouldPreview { await runPreview(position: position) }
        }
        .onDisappear { stopPreview() }
        .task(id: imageSelection) {
            if let imageSelection { await importImage(imageSelection) }
        }
        .onChange(of: effect) { _, _ in updateEffect() }
        .onChange(of: mirrored) { _, _ in voice.refreshCameraSettings() }
        .onChange(of: useInCalls) { _, _ in voice.refreshCameraSettings() }
        .onChange(of: position) { _, _ in voice.refreshCameraSettings() }
    }

    private var mode: Binding<Mode> {
        Binding {
            switch effect {
            case .none: .none
            case .light, .strong: .blur
            case .image: .image
            }
        } set: { value in
            switch value {
            case .none: effect = .none
            case .blur:
                if effect != .light && effect != .strong { effect = .strong }
            case .image: effect = .image
            }
        }
    }

    private var preview: some View {
        GeometryReader { size in
            ZStack {
                if let active = voice.localCamera ?? camera {
                    VideoView(track: active.track, contentMode: .scaleAspectFill)
                        .frame(width: size.size.width, height: size.size.height)
                        .scaleEffect(x: mirrored ? -1 : 1, y: 1)
                } else {
                    previewPlaceholder
                    if !previewEnabled {
                        Button { previewEnabled = true } label: {
                            SettingsPill(title: "Ativar prévia", symbol: "video")
                        }
                        .buttonStyle(.plain)
                        .shadow(radius: 8)
                    } else {
                        ProgressView()
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                if effectivePreviewEffect != .none { previewBadge(effectivePreviewEffect.label).padding(8) }
            }
            .overlay(alignment: .bottomLeading) {
                previewBadge("Você · prévia").padding(8)
            }
        }
        .aspectRatio(1.60, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 23))
    }

    private var previewPlaceholder: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            ZStack(alignment: .bottom) {
                room.blur(radius: 8)
                Capsule().fill(Color(hex: 0x2C3949))
                    .frame(width: height * 0.61, height: height * 0.46)
                    .offset(y: height * 0.18)
                Capsule().fill(Color(hex: 0xD3B196))
                    .frame(width: height * 0.12, height: height * 0.20)
                    .offset(y: -height * 0.26)
                Ellipse().fill(Color(hex: 0x3A2920))
                    .frame(width: height * 0.32, height: height * 0.38)
                    .offset(y: -height * 0.42)
                Ellipse().fill(Color(hex: 0xE2BFA3))
                    .frame(width: height * 0.30, height: height * 0.30)
                    .offset(y: -height * 0.38)
            }
        }
        .accessibilityHidden(true)
    }

    private var room: some View {
        LinearGradient(stops: [
            .init(color: Color(hex: 0xE8DECB), location: 0),
            .init(color: Color(hex: 0xD9CCB8), location: 0.61),
            .init(color: Color(hex: 0xB4997D), location: 0.70),
            .init(color: Color(hex: 0xA98C6F), location: 1),
        ], startPoint: .top, endPoint: .bottom)
    }

    private func previewBadge(_ title: String) -> some View {
        SettingsText(title).font(.caption2.bold())
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
            .allowsHitTesting(false)
    }

    private func intensity(_ choice: CameraEffect, label: String) -> some View {
        Button { effect = choice } label: {
            room.blur(radius: choice == .strong ? 5 : 1)
                .frame(height: 92)
                .overlay(alignment: .bottomLeading) { previewBadge(label).padding(6) }
                .overlay(alignment: .topTrailing) {
                    if choice == effect {
                        Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Theme.onBrand).frame(width: 20, height: 20)
                            .background(Theme.brand, in: Circle()).padding(6)
                    }
                }
                .clipShape(.rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(choice == effect ? Theme.brand : .clear, lineWidth: 2) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(choice == effect ? .isSelected : [])
    }

    private var effectivePreviewEffect: CameraEffect {
        if voice.localCamera != nil && !useInCalls { return .none }
        return effect
    }

    private func runPreview(position: CameraPosition) async {
        let candidate = voice.makeCamera()
        candidate.configure(effectivePreviewEffect)
        error = nil
        do {
            try await candidate.start(position: position)
            try Task.checkCancellation()
            camera = candidate
        } catch {
            candidate.stop()
            if !Task.isCancelled {
                previewEnabled = false
                self.error = AVCaptureDevice.authorizationStatus(for: .video) == .denied
                    ? "Permita o acesso à câmera nos Ajustes do iPhone." : "Não foi possível ligar a câmera."
            }
        }
    }

    private func stopPreview() {
        camera?.stop()
        camera = nil
    }

    private func updateEffect() {
        camera?.configure(effectivePreviewEffect)
        voice.refreshCameraSettings()
    }

    private func importImage(_ item: PhotosPickerItem) async {
        importingImage = true
        defer {
            importingImage = false
            imageSelection = nil
        }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { throw CameraError.invalidImage }
            try Task.checkCancellation()
            try await Task.detached(priority: .userInitiated) { try CameraPreferences.saveImage(data) }.value
            hasImage = true
            error = nil
            updateEffect()
        } catch {
            if !Task.isCancelled { self.error = "Não foi possível usar esta imagem." }
        }
    }
}
