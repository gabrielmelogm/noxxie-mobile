import AVFoundation
import CoreImage
import ImageIO
import Vision
@preconcurrency import WebRTC

enum CameraEffect: String, CaseIterable, Sendable {
    case none, light, strong, image

    var label: String {
        switch self {
        case .none: "Nenhum"
        case .light: "Desfoque leve"
        case .strong: "Desfoque forte"
        case .image: "Imagem"
        }
    }
}

enum CameraPosition: String, CaseIterable, Sendable {
    case front, back
    var label: String { self == .front ? "Frontal" : "Traseira" }
}

struct CameraPreferences: Equatable, Sendable {
    static let effectKey = "camera.effect"
    static let positionKey = "camera.position"
    static let mirroredKey = "camera.mirrored"
    static let useInCallsKey = "camera.useInCalls"

    let effect: CameraEffect
    let position: CameraPosition
    let mirrored: Bool
    let useInCalls: Bool

    static var current: Self {
        let defaults = UserDefaults.standard
        return Self(effect: CameraEffect(rawValue: defaults.string(forKey: effectKey) ?? "") ?? .none,
                    position: CameraPosition(rawValue: defaults.string(forKey: positionKey) ?? "") ?? .front,
                    mirrored: defaults.object(forKey: mirroredKey) as? Bool ?? true,
                    useInCalls: defaults.object(forKey: useInCallsKey) as? Bool ?? true)
    }

    static var imageURL: URL {
        URL.applicationSupportDirectory.appending(path: "CameraBackground.jpg")
    }

    static func saveImage(_ data: Data) throws {
        guard data.count <= 25_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1280,
              ] as CFDictionary) else { throw CameraError.invalidImage }
        let jpeg = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(jpeg, "public.jpeg" as CFString, 1, nil) else {
            throw CameraError.invalidImage
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CameraError.invalidImage }
        try FileManager.default.createDirectory(at: imageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (jpeg as Data).write(to: imageURL, options: .atomic)
    }
}

enum CameraError: Error {
    case denied, unavailable, invalidImage
}

/// A mesma captura alimenta a prévia local e a faixa de vídeo da chamada.
@MainActor
final class CallCamera {
    let track: RTCVideoTrack
    private let processor: CameraFrames
    private let capturer: RTCCameraVideoCapturer

    init(factory: RTCPeerConnectionFactory) {
        let source = factory.videoSource()
        source.adaptOutputFormat(toWidth: 640, height: 480, fps: 20)
        track = factory.videoTrack(with: source, trackId: "camera-\(UUID().uuidString.lowercased())")
        processor = CameraFrames(source: source)
        capturer = RTCCameraVideoCapturer(delegate: processor)
    }

    func start(position: CameraPosition) async throws {
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw CameraError.denied }
        try Task.checkCancellation()
        let desired: AVCaptureDevice.Position = position == .front ? .front : .back
        guard let device = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position == desired }),
              let format = RTCCameraVideoCapturer.supportedFormats(for: device)
                .filter({ $0.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= 20 && $0.maxFrameRate >= 20 } })
                .min(by: { Self.formatCost($0) < Self.formatCost($1) }) else { throw CameraError.unavailable }
        try await capturer.startCapture(with: device, format: format, fps: 20)
        try Task.checkCancellation()
    }

    func configure(_ effect: CameraEffect) {
        processor.configure(effect)
    }

    func stop() {
        track.isEnabled = false
        capturer.stopCapture()
    }

    private static func formatCost(_ format: AVCaptureDevice.Format) -> Int {
        let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        return abs(Int(size.width) - 640) + abs(Int(size.height) - 480)
    }
}

/// O capturador entrega quadros em série fora da main thread. Só as opções
/// são compartilhadas com a interface; a segmentação e o pool ficam nessa fila.
private final class CameraFrames: NSObject, RTCVideoCapturerDelegate, @unchecked Sendable {
    private let source: RTCVideoSource
    private let lock = NSLock()
    private var settings: (CameraEffect, CIImage?) = (.none, nil)
    private let context = CIContext()
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private let maskRequest = VNGeneratePersonSegmentationRequest()
    private var pool: CVPixelBufferPool?
    private var poolSize = CGSize.zero

    init(source: RTCVideoSource) {
        self.source = source
        super.init()
        maskRequest.qualityLevel = .fast
    }

    func configure(_ effect: CameraEffect) {
        let image = effect == .image ? CIImage(contentsOf: CameraPreferences.imageURL) : nil
        lock.withLock { settings = (effect, image) }
    }

    func capturer(_ capturer: RTCVideoCapturer, didCapture frame: RTCVideoFrame) {
        let (effect, picture) = lock.withLock { settings }
        if effect == .none {
            source.capturer(capturer, didCapture: frame)
            return
        }
        // Não envia o fundo original se a segmentação falhar.
        guard let input = frame.buffer as? RTCCVPixelBuffer,
              let result = composite(input.pixelBuffer, rotation: frame.rotation, effect: effect, picture: picture) else { return }
        let output = RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: result), rotation: frame.rotation, timeStampNs: frame.timeStampNs)
        source.capturer(capturer, didCapture: output)
    }

    private func composite(_ buffer: CVPixelBuffer, rotation: RTCVideoRotation, effect: CameraEffect, picture: CIImage?) -> CVPixelBuffer? {
        let orientation: CGImagePropertyOrientation
        switch rotation.rawValue {
        case 90: orientation = .right
        case 180: orientation = .down
        case 270: orientation = .left
        default: orientation = .up
        }
        let original = CIImage(cvPixelBuffer: buffer)
        let person = original.oriented(orientation)
        let bounds = person.extent
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: orientation)
        guard (try? handler.perform([maskRequest])) != nil, let observation = maskRequest.results?.first else { return nil }
        let mask = CIImage(cvPixelBuffer: observation.pixelBuffer)
        let scaledMask = mask.transformed(by: CGAffineTransform(scaleX: bounds.width / mask.extent.width,
                                                               y: bounds.height / mask.extent.height))
        let background: CIImage
        if effect == .image {
            if let picture {
                let scale = max(bounds.width / picture.extent.width, bounds.height / picture.extent.height)
                let scaled = picture.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                background = scaled.transformed(by: CGAffineTransform(translationX: bounds.midX - scaled.extent.midX,
                                                                        y: bounds.midY - scaled.extent.midY))
                    .cropped(to: bounds)
            } else {
                background = CIFilter(name: "CILinearGradient", parameters: [
                    "inputPoint0": CIVector(x: bounds.minX, y: bounds.minY),
                    "inputPoint1": CIVector(x: bounds.maxX, y: bounds.maxY),
                    "inputColor0": CIColor(red: 0.12, green: 0.15, blue: 0.10),
                    "inputColor1": CIColor(red: 0.31, green: 0.40, blue: 0.18),
                ])?.outputImage?.cropped(to: bounds) ?? CIImage(color: .black).cropped(to: bounds)
            }
        } else {
            background = person.clampedToExtent()
                .applyingGaussianBlur(sigma: effect == .strong ? 24 : 9)
                .cropped(to: bounds)
        }
        let result = person.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: background,
            kCIInputMaskImageKey: scaledMask,
        ])
        let inverse: CGImagePropertyOrientation
        switch orientation {
        case .right: inverse = .left
        case .left: inverse = .right
        default: inverse = orientation
        }
        guard let output = makeBuffer(size: original.extent.size) else { return nil }
        context.render(result.oriented(inverse), to: output, bounds: original.extent, colorSpace: colorSpace)
        return output
    }

    private func makeBuffer(size: CGSize) -> CVPixelBuffer? {
        if poolSize != size {
            pool = nil
            poolSize = size
        }
        if pool == nil {
            CVPixelBufferPoolCreate(nil, nil, [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: Int(size.width),
                kCVPixelBufferHeightKey: Int(size.height),
                kCVPixelBufferIOSurfacePropertiesKey: [:],
            ] as CFDictionary, &pool)
        }
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        return buffer
    }
}
