import AVFoundation
import NoxxieKit
import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Uma foto ou vídeo dos recentes.
struct RecentMedia: Identifiable, Sendable {
    let id: String
    let name: String
    let isVideo: Bool
    let duration: Double
    /// `nil` se o Photos não informou; o limite é conferido de novo ao adicionar.
    let bytes: Int64?

    var tooLarge: Bool { (bytes ?? 0) > AttachmentRules.maxBytes }

    /// Pede o acesso e lista os mais novos. `nil` sem permissão; com acesso parcial,
    /// só o que a pessoa liberou.
    static func load(limit: Int = 40) async -> [RecentMedia]? {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { return nil }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d",
                                        PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        options.fetchLimit = limit
        let assets = PHAsset.fetchAssets(with: options)
        var recent: [RecentMedia] = []
        for index in 0..<assets.count {
            let asset = assets.object(at: index)
            guard let resource = AttachmentPreparation.resource(of: asset) else { continue }
            recent.append(RecentMedia(id: asset.localIdentifier,
                                      name: AttachmentPreparation.name(of: asset, resource),
                                      isVideo: asset.mediaType == .video,
                                      duration: asset.duration,
                                      bytes: AttachmentPreparation.size(of: resource)))
        }
        return recent
    }
}

enum AttachmentStep {
    case gallery, camera, document
}

/// A gaveta do "+": recentes, galeria, câmera e documentos.
struct AttachmentDrawer: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.openURL) private var openURL
    let tray: AttachmentTrayModel
    let cameraAvailable: Bool
    let onStep: (AttachmentStep) -> Void

    @State private var recent: [RecentMedia] = []
    @State private var denied = false
    @State private var loading = true
    @State private var selection: [String] = []
    @State private var notice: AttachmentNotice?
    @State private var storage: CloudStorage?

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    tiles
                    if denied { deniedNote }
                    if let notice {
                        Text(notice.text(locale: locale, translate: { settingsString($0, locale: locale) }))
                            .font(.footnote)
                            .foregroundStyle(Theme.dangerText)
                            .padding(.horizontal, 16)
                    }
                    if !selection.isEmpty { addButton }
                    rows
                    Text(footer)
                        .font(.caption)
                        .foregroundStyle(Theme.inkSubtle)
                        .padding(.horizontal, 16)
                }
                .padding(.bottom, 16)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .presentationBackground(.regularMaterial)
        .task {
            let found = await RecentMedia.load()
            recent = found ?? []
            denied = found == nil
            loading = false
        }
        .task { storage = try? await app.api.cloudStorage() }
    }

    private var header: some View {
        HStack {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkMuted)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(settingsString("Fechar", locale: locale)))
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.top, 12)
    }

    private var title: String {
        switch selection.count {
        case 0: settingsString("Recentes", locale: locale)
        case 1: settingsString("1 selecionada", locale: locale)
        default: String(format: settingsString("%lld selecionadas", locale: locale), locale: locale, Int64(selection.count))
        }
    }

    // MARK: - Recentes

    private var tiles: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                if cameraAvailable {
                    Button { step(.camera) } label: {
                        Image(systemName: "camera")
                            .font(.system(size: 26))
                            .frame(width: 96, height: 96)
                            .background(Theme.fill, in: .rect(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(settingsString("Câmera", locale: locale)))
                }
                if loading {
                    ProgressView().frame(width: 96, height: 96)
                }
                ForEach(recent) { media in
                    tile(media)
                }
            }
            .padding(.horizontal, 16)
        }
        .frame(height: 96)
    }

    private func tile(_ media: RecentMedia) -> some View {
        let position = selection.firstIndex(of: media.id)
        let added = tray.files.contains { $0.assetId == media.id }
        return Button { toggle(media, added: added) } label: {
            RecentThumbnail(id: media.id)
                .frame(width: 96, height: 96)
                .opacity(media.tooLarge || added ? 0.35 : 1)
                .overlay {
                    if position != nil {
                        RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.brand, lineWidth: 3)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if !media.tooLarge { marker(position, added: added).padding(6) }
                }
                .overlay(alignment: .bottomLeading) {
                    if media.tooLarge, let bytes = media.bytes {
                        Text(String(format: settingsString("%@ · acima de 15 MB", locale: locale), AttachmentRules.oversize(bytes, locale: locale)))
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Theme.danger, in: .rect(cornerRadius: 6))
                            .padding(5)
                    } else if media.isVideo {
                        DurationBadge(seconds: media.duration).padding(6)
                    }
                }
                .clipShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: "\(settingsString(media.isVideo ? "Vídeo" : "Foto", locale: locale)), \(media.name)"))
        .accessibilityAddTraits(position != nil || added ? .isSelected : [])
    }

    private func marker(_ position: Int?, added: Bool) -> some View {
        ZStack {
            Circle().fill(position != nil ? Theme.brand : .black.opacity(0.35))
            Circle().strokeBorder(position != nil ? Theme.brand : .white, lineWidth: 1.5)
            if let position {
                Text(verbatim: "\(position + 1)").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.onBrand)
            } else if added {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
            }
        }
        .frame(width: 24, height: 24)
    }

    private func toggle(_ media: RecentMedia, added: Bool) {
        notice = nil
        if added { return }
        if media.tooLarge {
            let bytes = media.bytes ?? 0
            notice = media.isVideo ? .videoTooLarge(bytes: bytes) : .tooLarge(name: media.name, bytes: bytes)
        } else if let index = selection.firstIndex(of: media.id) {
            selection.remove(at: index)
        } else if selection.count >= tray.room {
            notice = .full
        } else {
            selection.append(media.id)
        }
    }

    private var deniedNote: some View {
        VStack(alignment: .leading, spacing: 4) {
            SettingsText("Sem acesso às fotos, os recentes não aparecem. A galeria continua funcionando.")
                .font(.footnote)
                .foregroundStyle(Theme.inkMuted)
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            } label: {
                SettingsText("Abrir Ajustes").font(.footnote.bold()).foregroundStyle(Theme.brand).frame(minHeight: 32)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
    }

    private var addButton: some View {
        Button {
            tray.add(selection.map { AttachmentSource.asset($0) })
            dismiss()
        } label: {
            Text(String(format: settingsString("Adicionar (%lld)", locale: locale), locale: locale, Int64(selection.count)))
                .font(.callout.bold())
                .foregroundStyle(Theme.onBrand)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Theme.brand, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    // MARK: - Linhas

    private var rows: some View {
        VStack(spacing: 0) {
            row("Fotos e vídeos", "Abrir a galeria inteira", icon: "photo.on.rectangle", step: .gallery)
            if cameraAvailable {
                separator
                row("Câmera", "Tirar foto ou gravar vídeo", icon: "camera", step: .camera)
            }
            separator
            row("Documento", "PDF, Word, Excel, PowerPoint, TXT ou ZIP", icon: "doc", step: .document)
        }
        .background(Theme.card.opacity(0.8), in: .rect(cornerRadius: 20))
        .clipShape(.rect(cornerRadius: 20))
        .padding(.horizontal, 16)
    }

    private var separator: some View {
        Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 56).accessibilityHidden(true)
    }

    private func row(_ title: String, _ detail: String, icon: String, step next: AttachmentStep) -> some View {
        Button { step(next) } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 19)).foregroundStyle(Theme.brand).frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    SettingsText(title).font(.callout.weight(.semibold))
                    SettingsText(detail).font(.caption).foregroundStyle(Theme.inkSubtle)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 58)
        }
        .buttonStyle(CardRowStyle())
    }

    private func step(_ next: AttachmentStep) {
        guard tray.room > selection.count else {
            notice = .full
            return
        }
        // O que já estava marcado nos recentes vai junto.
        if !selection.isEmpty { tray.add(selection.map { AttachmentSource.asset($0) }) }
        onStep(next)
    }

    private var footer: String {
        let limits = settingsString("Até 10 arquivos por envio, com no máximo 15 MB cada.", locale: locale)
        guard let storage else { return limits + " " + settingsString("Tudo conta no seu espaço na nuvem.", locale: locale) }
        return limits + " " + String(format: settingsString("Tudo conta no seu espaço na nuvem: %@ livres de %@.", locale: locale),
                                     PlanText.storage(storage.free, locale: locale), PlanText.storage(storage.quota, locale: locale))
    }
}

private struct RecentThumbnail: View {
    let id: String
    @State private var image: UIImage?

    var body: some View {
        Theme.fill
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .clipShape(.rect(cornerRadius: 14))
            .task(id: id) { image = await Self.load(id)?.image }
    }

    /// A imagem não muda depois de entregue pelo Photos.
    private struct Loaded: @unchecked Sendable { let image: UIImage }

    /// Fora da main actor: o Photos chama a resposta na fila que quiser.
    private nonisolated static func load(_ id: String) async -> Loaded? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        let options = PHImageRequestOptions()
        // Uma resposta só, sem a prévia borrada: a continuação só pode voltar uma vez.
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { (continuation: CheckedContinuation<Loaded?, Never>) in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 288, height: 288),
                                                  contentMode: .aspectFill, options: options) { image, _ in
                continuation.resume(returning: image.map { Loaded(image: $0) })
            }
        }
    }
}

/// A gaveta e o que ela abre: uma tela de cada vez, a próxima só depois que a gaveta fecha.
struct AttachmentFlow: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(VoiceModel.self) private var voice
    @Environment(\.locale) private var locale
    @Binding var isPresented: Bool
    let tray: AttachmentTrayModel

    @State private var next: AttachmentStep?
    @State private var choosingMedia = false
    @State private var choosingDocument = false
    @State private var usingCamera = false
    @State private var picked: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented, onDismiss: runNext) {
                AttachmentDrawer(tray: tray, cameraAvailable: cameraAvailable) { step in
                    next = step
                    isPresented = false
                }
            }
            .photosPicker(isPresented: $choosingMedia, selection: $picked, maxSelectionCount: max(tray.room, 1),
                          selectionBehavior: .ordered, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current)
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                tray.add(items.map { AttachmentSource.picked($0) })
                picked = []
            }
            .fileImporter(isPresented: $choosingDocument, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { tray.add(urls.map { AttachmentSource.document($0) }) }
            }
            .fullScreenCover(isPresented: $usingCamera) {
                // O microfone da chamada e o da gravação não funcionam juntos.
                AttachmentCamera(allowsVideo: !voice.inCall) { source in
                    usingCamera = false
                    if let source { tray.add([source]) }
                }
                .ignoresSafeArea()
            }
    }

    /// A câmera da chamada e a do sistema não funcionam juntas.
    private var cameraAvailable: Bool {
        AvatarCamera.available && voice.localCamera == nil && !voice.startingCamera
    }

    private func runNext() {
        guard let step = next else { return }
        next = nil
        switch step {
        case .gallery: choosingMedia = true
        case .document: choosingDocument = true
        case .camera:
            Task {
                do {
                    try await AvatarCamera.requestAccess()
                    usingCamera = true
                } catch {
                    app.alert = settingsString(error.localizedDescription, locale: locale)
                }
            }
        }
    }
}

/// A câmera do sistema, para foto ou vídeo de até um minuto.
private struct AttachmentCamera: UIViewControllerRepresentable {
    let allowsVideo: Bool
    /// `nil` se a pessoa cancelou.
    let onFinish: (AttachmentSource?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = allowsVideo ? [UTType.image.identifier, UTType.movie.identifier] : [UTType.image.identifier]
        picker.videoQuality = .typeHigh
        picker.videoMaximumDuration = 60
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let onFinish: (AttachmentSource?) -> Void

        init(onFinish: @escaping (AttachmentSource?) -> Void) { self.onFinish = onFinish }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let video = info[.mediaURL] as? URL {
                // O sistema pode apagar o arquivo quando a câmera fecha.
                guard let folder = try? AttachmentPreparation.temporaryFolder() else { return onFinish(nil) }
                let copy = folder.appendingPathComponent("video.mov")
                do {
                    try FileManager.default.copyItem(at: video, to: copy)
                    onFinish(.video(copy))
                } catch {
                    onFinish(nil)
                }
            } else {
                onFinish((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.9).map { AttachmentSource.photo($0) })
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(nil) }
    }
}
