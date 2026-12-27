import AVFoundation
import ImageIO
import NoxxieKit
import SwiftUI
import UIKit

/// Uma foto aberta para recortar: já na orientação certa e reduzida na leitura,
/// para uma foto de 48 MP não ocupar centenas de MB. A imagem não muda depois de criada.
struct AvatarPhoto: Identifiable, @unchecked Sendable {
    enum Problem: LocalizedError {
        case tooLarge, unreadable, cameraDenied

        var errorDescription: String? {
            switch self {
            case .tooLarge: "Essa imagem passa de 8 MB"
            case .unreadable: "Não foi possível usar esta imagem."
            case .cameraDenied: "O Noxxie está sem acesso à câmera. Libere em Ajustes."
            }
        }
    }

    let id = UUID()
    let image: CGImage
    /// Tamanho do arquivo escolhido, para o aviso "A → B".
    let originalBytes: Int

    /// `limited`: a foto tirada agora não passa pelo limite do arquivo escolhido na galeria.
    static func open(_ data: Data, limited: Bool = true) async throws -> AvatarPhoto {
        if limited, data.count > AvatarUpload.maxOriginalBytes { throw Problem.tooLarge }
        return try await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    // Aplica a orientação EXIF.
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: AvatarUpload.maxDecodedSide,
                  ] as CFDictionary) else { throw Problem.unreadable }
            return AvatarPhoto(image: image, originalBytes: data.count)
        }.value
    }

    /// O quadrado escolhido em JPEG de 512 px (o ImageIO não grava WebP; o servidor converte).
    func jpeg(_ crop: AvatarCrop) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let source = crop.source
            let side = AvatarUpload.side
            guard let square = image.cropping(to: CGRect(x: source.x, y: source.y, width: source.side, height: source.side)),
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { throw Problem.unreadable }
            let frame = CGRect(x: 0, y: 0, width: side, height: side)
            // JPEG não tem transparência: sem fundo, ela viraria preto.
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(frame)
            context.interpolationQuality = .high
            context.draw(square, in: frame)
            let data = NSMutableData()
            guard let output = context.makeImage(),
                  let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)
            else { throw Problem.unreadable }
            CGImageDestinationAddImage(destination, output, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw Problem.unreadable }
            return data as Data
        }.value
    }
}

/// A câmera do sistema, para tirar a foto de perfil.
struct AvatarCamera: UIViewControllerRepresentable {
    /// A foto em JPEG, ou `nil` se a pessoa cancelou.
    let onFinish: (Data?) -> Void

    static var available: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    /// Sem a permissão, a câmera do sistema abriria preta.
    static func requestAccess() async throws {
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw AvatarPhoto.Problem.cameraDenied }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        if UIImagePickerController.isCameraDeviceAvailable(.front) { picker.cameraDevice = .front }
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let onFinish: (Data?) -> Void

        init(onFinish: @escaping (Data?) -> Void) { self.onFinish = onFinish }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onFinish((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.9))
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(nil) }
    }
}
