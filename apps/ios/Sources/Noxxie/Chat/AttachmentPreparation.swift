import AVFoundation
import CoreTransferable
import Foundation
import ImageIO
import NoxxieKit
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Um arquivo pronto para subir, numa pasta temporária só dele.
/// A miniatura não muda depois de criada.
struct OutgoingFile: Identifiable, Equatable, @unchecked Sendable {
    let id = UUID()
    let name: String
    let size: Int64
    let kind: MediaKind
    let url: URL
    let folder: URL
    let thumbnail: CGImage?
    /// Em segundos, nos vídeos.
    let duration: Double?
    /// A foto da galeria de onde veio, para a gaveta não oferecer de novo.
    let assetId: String?

    static func == (a: OutgoingFile, b: OutgoingFile) -> Bool { a.id == b.id }

    func delete() { try? FileManager.default.removeItem(at: folder) }
}

/// De onde a pessoa tirou o arquivo.
enum AttachmentSource: Sendable {
    /// Foto ou vídeo dos recentes, pelo `localIdentifier`.
    case asset(String)
    case picked(PhotosPickerItem)
    case document(URL)
    /// JPEG tirado na câmera agora.
    case photo(Data)
    /// Vídeo gravado agora, já numa pasta temporária.
    case video(URL)
}

/// Copia, converte e mede o que a pessoa escolheu. HEIC vira JPEG e MOV vira
/// MP4 H.264: a API não reconhece os originais como mídia.
enum AttachmentPreparation {
    enum Outcome: Sendable {
        case ready(OutgoingFile)
        case tooLarge(name: String, bytes: Int64)
        case unreadable
    }

    private enum Problem: Error {
        case tooLarge(name: String, bytes: Int64)
        case unreadable
    }

    static func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Envios", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func prepare(_ source: AttachmentSource) async -> Outcome {
        guard let folder = try? temporaryFolder() else { return .unreadable }
        do {
            return .ready(try await open(source, in: folder))
        } catch Problem.tooLarge(let name, let bytes) {
            try? FileManager.default.removeItem(at: folder)
            return .tooLarge(name: name, bytes: bytes)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            return .unreadable
        }
    }

    private static func open(_ source: AttachmentSource, in folder: URL) async throws -> OutgoingFile {
        switch source {
        case .asset(let id):
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject,
                  let resource = resource(of: asset) else { throw Problem.unreadable }
            let name = name(of: asset, resource)
            if let bytes = size(of: resource) { try checkSize(bytes, name) }
            let file = folder.appendingPathComponent(name)
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true
            try await PHAssetResourceManager.default().writeData(for: resource, toFile: file, options: options)
            return try await finish(file, in: folder, fromLibrary: true, assetId: id)
        case .picked(let item):
            guard let media = try await item.loadTransferable(type: PickedMedia.self) else { throw Problem.unreadable }
            defer { try? FileManager.default.removeItem(at: media.folder) }
            let file = folder.appendingPathComponent(media.url.lastPathComponent)
            try FileManager.default.moveItem(at: media.url, to: file)
            return try await finish(file, in: folder, fromLibrary: true)
        case .document(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let name = url.lastPathComponent
            // Antes de copiar: pode ser um arquivo de vários GB.
            try checkSize(try size(of: url), name)
            let file = folder.appendingPathComponent(name)
            try FileManager.default.copyItem(at: url, to: file)
            return try await finish(file, in: folder, fromLibrary: false)
        case .photo(let data):
            let file = folder.appendingPathComponent("foto.jpg")
            try data.write(to: file)
            return try await finish(file, in: folder, fromLibrary: true)
        case .video(let url):
            defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            let file = folder.appendingPathComponent("video.mov")
            try FileManager.default.moveItem(at: url, to: file)
            // O original da câmera pode passar do limite: vale o tamanho convertido.
            return try await finish(file, in: folder, fromLibrary: true, limitsOriginal: false)
        }
    }

    /// `fromLibrary`: foto ou vídeo, sempre num formato que a conversa mostra. Um
    /// documento só é convertido se for HEIC ou MOV.
    private static func finish(_ file: URL, in folder: URL, fromLibrary: Bool, assetId: String? = nil, limitsOriginal: Bool = true) async throws -> OutgoingFile {
        let original = file.lastPathComponent
        if limitsOriginal { try checkSize(try size(of: file), original) }
        // Separada do original: "a.jpg" sem localização continua "a.jpg".
        let output = folder.appendingPathComponent("pronto", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        var ready = file
        var kind = MediaKind.document
        var thumbnail: CGImage?
        var duration: Double?
        if let image = CGImageSourceCreateWithURL(file as CFURL, nil), let type = imageType(image) {
            if shownImages.contains(type.identifier) {
                kind = .image
                if fromLibrary, type == .jpeg, hasLocation(image) {
                    ready = output.appendingPathComponent(original)
                    if !copyWithoutLocation(image, to: ready) { try writeJPEG(image, to: ready) }
                }
            } else if fromLibrary || type.conforms(to: .heic) || type.conforms(to: .heif) {
                kind = .image
                ready = output.appendingPathComponent(AttachmentRules.renamed(original, to: "jpg"))
                try writeJPEG(image, to: ready)
            }
            if kind == .image { thumbnail = Self.thumbnail(image) }
        } else if let type = UTType(filenameExtension: file.pathExtension), type.conforms(to: .movie) {
            let shown = ["mp4", "m4v", "webm"].contains(file.pathExtension.lowercased())
            if shown || fromLibrary || type.conforms(to: .quickTimeMovie) {
                kind = .video
                if !shown {
                    ready = output.appendingPathComponent(AttachmentRules.renamed(original, to: "mp4"))
                    try await writeMP4(file, to: ready)
                }
                let asset = AVURLAsset(url: ready)
                duration = (try? await asset.load(.duration))?.seconds
                thumbnail = await frame(of: asset)
            }
        }
        let bytes = try size(of: ready)
        try checkSize(bytes, ready.lastPathComponent)
        return OutgoingFile(name: ready.lastPathComponent, size: bytes, kind: kind, url: ready, folder: folder,
                            thumbnail: thumbnail, duration: duration, assetId: assetId)
    }

    private static func checkSize(_ bytes: Int64, _ name: String) throws {
        if bytes > AttachmentRules.maxBytes { throw Problem.tooLarge(name: name, bytes: bytes) }
    }

    private static func size(of url: URL) throws -> Int64 {
        guard let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { throw Problem.unreadable }
        return Int64(bytes)
    }

    // MARK: - Galeria

    /// A versão que a pessoa vê na galeria: a editada, se houver.
    static func resource(of asset: PHAsset) -> PHAssetResource? {
        let resources = PHAssetResource.assetResources(for: asset)
        let wanted: [PHAssetResourceType] = asset.mediaType == .video ? [.fullSizeVideo, .video] : [.fullSizePhoto, .photo]
        for type in wanted {
            if let resource = resources.first(where: { $0.type == type }) { return resource }
        }
        return nil
    }

    /// O nome da foto original ("IMG_1.HEIC"): a editada se chama sempre "FullSizeRender".
    static func name(of asset: PHAsset, _ resource: PHAssetResource) -> String {
        let original = PHAssetResource.assetResources(for: asset).first { $0.type == .photo || $0.type == .video }
        let ext = (resource.originalFilename as NSString).pathExtension
        guard let original, !ext.isEmpty else { return resource.originalFilename }
        return AttachmentRules.renamed(original.originalFilename, to: ext)
    }

    /// O Photos não tem uma API pública para o tamanho; sem a chave, só se sabe depois de copiar.
    static func size(of resource: PHAssetResource) -> Int64? {
        guard resource.responds(to: NSSelectorFromString("fileSize")) else { return nil }
        return (resource.value(forKey: "fileSize") as? NSNumber)?.int64Value
    }

    // MARK: - Fotos

    /// As imagens que a API reconhece.
    private static let shownImages: Set<String> = ["public.jpeg", "public.png", "com.compuserve.gif", "org.webmproject.webp", "public.avif"]

    private static func imageType(_ source: CGImageSource) -> UTType? {
        guard CGImageSourceGetCount(source) > 0, let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String), type.conforms(to: .image) else { return nil }
        return type
    }

    private static func hasLocation(_ source: CGImageSource) -> Bool {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        return properties?[kCGImagePropertyGPSDictionary as String] != nil
    }

    /// Tira o GPS sem recomprimir a foto.
    private static func copyWithoutLocation(_ source: CGImageSource, to url: URL) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else { return false }
        return CGImageDestinationCopyImageSource(destination, source, [kCGImageMetadataShouldExcludeGPS: true] as CFDictionary, nil)
    }

    /// Mantém o tamanho e a orientação, sem a localização.
    private static func writeJPEG(_ source: CGImageSource, to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else { throw Problem.unreadable }
        let options: [String: Any] = [
            kCGImageDestinationLossyCompressionQuality as String: 0.9,
            kCGImagePropertyGPSDictionary as String: NSNull(),
        ]
        CGImageDestinationAddImageFromSource(destination, source, CGImageSourceGetPrimaryImageIndex(source), options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Problem.unreadable }
    }

    private static func thumbnail(_ source: CGImageSource) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 640,
        ] as CFDictionary)
    }

    // MARK: - Vídeos

    /// MP4 em H.264. Se passar de 15 MB, tenta de novo numa resolução menor.
    private static func writeMP4(_ source: URL, to url: URL) async throws {
        var bytes: Int64 = 0
        for preset in [AVAssetExportPreset1920x1080, AVAssetExportPreset1280x720, AVAssetExportPreset960x540] {
            try? FileManager.default.removeItem(at: url)
            guard let export = AVAssetExportSession(asset: AVURLAsset(url: source), presetName: preset) else { throw Problem.unreadable }
            export.outputURL = url
            export.outputFileType = .mp4
            export.shouldOptimizeForNetworkUse = true
            // Tira a localização e os dados pessoais.
            export.metadataItemFilter = AVMetadataItemFilter.forSharing()
            await export.export()
            guard export.status == .completed else { throw Problem.unreadable }
            bytes = try size(of: url)
            if bytes <= AttachmentRules.maxBytes { return }
        }
        throw Problem.tooLarge(name: url.lastPathComponent, bytes: bytes)
    }

    /// O primeiro quadro, para a miniatura.
    static func frame(of asset: AVURLAsset) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        return try? await generator.image(at: .zero).image
    }
}

/// Foto ou vídeo escolhido na galeria do sistema, copiado antes que ela apague o arquivo.
private struct PickedMedia: Transferable {
    let url: URL
    let folder: URL

    init(copying file: URL) throws {
        folder = try AttachmentPreparation.temporaryFolder()
        url = folder.appendingPathComponent(file.lastPathComponent)
        try FileManager.default.copyItem(at: file, to: url)
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try PickedMedia(copying: $0.file) }
        FileRepresentation(importedContentType: .image) { try PickedMedia(copying: $0.file) }
    }
}
