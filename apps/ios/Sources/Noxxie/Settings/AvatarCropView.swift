import NoxxieKit
import PhotosUI
import SwiftUI

/// Recorte circular em tela cheia: arrastar, pinça e zoom de 1 a 3×.
struct AvatarCropView: View {
    @Environment(\.locale) private var locale
    @State private var photo: AvatarPhoto
    @State private var crop: AvatarCrop
    @State private var dragged: (start: CGPoint, last: CGSize)?
    @State private var pinched: (start: CGPoint, zoom: Double)?
    @State private var choosing = false
    @State private var selection: PhotosPickerItem?
    @State private var opening = false
    @State private var saving = false
    @State private var error: String?
    let onCancel: () -> Void
    /// Envia o JPEG; se falhar, a tela continua aberta com o recorte.
    let onSave: @MainActor (AvatarPhoto, Data) async throws -> Void

    private static let margin: CGFloat = 24

    init(photo: AvatarPhoto, onCancel: @escaping () -> Void, onSave: @escaping @MainActor (AvatarPhoto, Data) async throws -> Void) {
        _photo = State(initialValue: photo)
        _crop = State(initialValue: AvatarCrop(width: photo.image.width, height: photo.image.height))
        self.onCancel = onCancel
        self.onSave = onSave
    }

    var body: some View {
        // A barra nativa fica sempre abaixo da barra de status; um cabeçalho
        // próprio no topo desta tela cheia ficava atrás do relógio.
        NavigationStack {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                GeometryReader { area in
                    stage(side: min(area.size.width, area.size.height))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .aspectRatio(1, contentMode: .fit)
                Spacer(minLength: 0)
                controls
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.ignoresSafeArea())
            .foregroundStyle(.white)
            .navigationTitle(settingsString("Mover e ajustar", locale: locale))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onCancel) { SettingsText("Cancelar") }
                        .tint(.white)
                        .disabled(saving)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: save) { SettingsText(saving ? "Salvando…" : "Salvar").fontWeight(.bold) }
                        .tint(Theme.brand)
                        .disabled(saving || opening)
                }
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
        .photosPicker(isPresented: $choosing, selection: $selection, matching: .images, preferredItemEncoding: .current)
        .onChange(of: selection) { _, item in
            if let item { Task { await replace(item) } }
        }
    }

    private func stage(side: CGFloat) -> some View {
        let diameter = max(side - Self.margin * 2, 1)
        return ZStack {
            Image(decorative: photo.image, scale: 1)
                .resizable()
                .interpolation(.high)
                .frame(width: crop.displayWidth * diameter, height: crop.displayHeight * diameter)
                .offset(x: crop.x * diameter, y: crop.y * diameter)
            Rectangle().fill(.black.opacity(0.62))
                .overlay { Circle().frame(width: diameter, height: diameter).blendMode(.destinationOut) }
                .compositingGroup()
            Circle().strokeBorder(.white, lineWidth: 2).frame(width: diameter, height: diameter)
            if opening || saving { ProgressView().controlSize(.large).tint(.white) }
        }
        .frame(width: side, height: side)
        .clipped()
        .contentShape(Rectangle())
        .gesture(drag(diameter).simultaneously(with: pinch))
        .allowsHitTesting(!saving && !opening)
        .accessibilityElement()
        .accessibilityLabel(Text(settingsString("Foto para recortar. Arraste para mover.", locale: locale)))
    }

    private func drag(_ diameter: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                // Um gesto cancelado não avisa o fim: outro início é outro gesto.
                let last = dragged?.start == value.startLocation ? dragged?.last ?? .zero : .zero
                crop.pan(x: (value.translation.width - last.width) / diameter,
                         y: (value.translation.height - last.height) / diameter)
                dragged = (value.startLocation, value.translation)
            }
            .onEnded { _ in dragged = nil }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let base = pinched?.start == value.startLocation ? pinched?.zoom ?? crop.zoom : crop.zoom
                pinched = (value.startLocation, base)
                crop.setZoom(base * value.magnification)
            }
            .onEnded { _ in pinched = nil }
    }

    private var controls: some View {
        VStack(spacing: 14) {
            if let error {
                Text(error).font(.footnote).foregroundStyle(Theme.dangerText).multilineTextAlignment(.center)
            }
            HStack(spacing: 12) {
                SettingsText("Zoom").font(.subheadline.weight(.semibold)).accessibilityHidden(true)
                Slider(value: Binding(get: { crop.zoom }, set: { crop.setZoom($0) }), in: AvatarCrop.zoomRange)
                    .tint(Theme.brand)
                    .accessibilityLabel(Text(settingsString("Zoom", locale: locale)))
                    .accessibilityValue(Text(verbatim: percent))
                Text(verbatim: percent).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.muted)
                    .frame(minWidth: 48, alignment: .trailing).accessibilityHidden(true)
            }
            SettingsText("Ao salvar, vira 256 × 256 em WebP, geralmente entre 15 e 60 KB.")
                .font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Button { choosing = true } label: {
                SettingsText("Escolher outra foto").font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(.white.opacity(0.1), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .disabled(saving || opening)
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: 580)
    }

    private var percent: String { "\(Int((crop.zoom * 100).rounded()))%" }

    private func replace(_ item: PhotosPickerItem) async {
        opening = true
        defer {
            opening = false
            selection = nil
        }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { throw AvatarPhoto.Problem.unreadable }
            let next = try await AvatarPhoto.open(data)
            photo = next
            crop = AvatarCrop(width: next.image.width, height: next.image.height)
            error = nil
        } catch let problem as AvatarPhoto.Problem {
            error = settingsString(problem.localizedDescription, locale: locale)
        } catch {
            self.error = settingsString("Não foi possível usar esta imagem.", locale: locale)
        }
    }

    private func save() {
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do {
                try await onSave(photo, try await photo.jpeg(crop))
            } catch is CancellationError {
            } catch {
                self.error = settingsString(error.localizedDescription, locale: locale)
            }
        }
    }
}
