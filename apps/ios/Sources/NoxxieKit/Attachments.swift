import Foundation

/// O que a pessoa mandou para a nuvem (`POST /files`). O id vai em `files` da mensagem.
public struct CloudFile: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var url: String
    public var size: Int64
    public var contentType: String?
    public var width: Int?
    public var height: Int?
}

/// Quanto da nuvem a pessoa já usa (parte de `GET /files`).
public struct CloudStorage: Codable, Equatable, Sendable {
    public var used: Int64
    public var quota: Int64

    /// Quem passou para um plano menor pode estar acima da cota.
    public var free: Int64 { max(quota - used, 0) }
}

public enum MediaKind: Equatable, Sendable {
    case image, video, document
}

/// Regras do envio de arquivos, iguais às da API.
public enum AttachmentRules {
    public static let maxFiles = 10
    public static let maxBytes: Int64 = 15 * 1024 * 1024

    /// Quantos arquivos ainda cabem no envio.
    public static func room(after count: Int) -> Int { max(maxFiles - count, 0) }

    /// O nome com a extensão do formato convertido: "IMG_1.HEIC" → "IMG_1.jpg".
    public static func renamed(_ name: String, to ext: String) -> String {
        let base = (name as NSString).deletingPathExtension
        return "\(base.isEmpty ? "arquivo" : base).\(ext)"
    }

    /// Tamanho de um arquivo que não coube, arredondado para cima: nunca "15 MB" para quem passou de 15 MB.
    public static func oversize(_ bytes: Int64, locale: Locale = Locale(identifier: "pt-BR")) -> String {
        let tenth = 104_857.6
        return PlanText.fileSize(Int64(((Double(bytes) / tenth).rounded(.up) * tenth).rounded()), locale: locale)
    }
}

/// Por que alguma coisa ficou de fora do envio.
public enum AttachmentNotice: Equatable, Sendable {
    case tooLarge(name: String, bytes: Int64)
    case videoTooLarge(bytes: Int64)
    case severalTooLarge(Int)
    case full
    case tooMany(dropped: Int)
    case unreadable

    /// `translate` recebe o texto em português e devolve o do idioma do app.
    public func text(locale: Locale = Locale(identifier: "pt-BR"), translate: (String) -> String = { $0 }) -> String {
        switch self {
        case .tooLarge(let name, let bytes):
            Self.fill(translate("%@ tem %@. O limite é 15 MB por arquivo."), name, AttachmentRules.oversize(bytes, locale: locale))
        case .videoTooLarge(let bytes):
            Self.fill(translate("Esse vídeo tem %@. O limite é 15 MB por arquivo."), AttachmentRules.oversize(bytes, locale: locale))
        case .severalTooLarge(let count):
            Self.fill(translate("%@ arquivos passam de 15 MB e ficaram de fora."), String(count))
        case .full:
            translate("Dá para enviar até 10 arquivos de uma vez.")
        case .tooMany(1):
            translate("Dá para enviar até 10 arquivos de uma vez. 1 ficou de fora.")
        case .tooMany(let dropped):
            Self.fill(translate("Dá para enviar até 10 arquivos de uma vez. %@ ficaram de fora."), String(dropped))
        case .unreadable:
            translate("Não foi possível abrir um dos arquivos.")
        }
    }

    /// Os avisos de uma leva: os grandes demais, os que não abriram e os que passaram de 10.
    public static func summary(tooLarge: [(name: String, bytes: Int64)], unreadable: Bool, dropped: Int) -> [AttachmentNotice] {
        var notices: [AttachmentNotice] = []
        if tooLarge.count == 1 {
            notices.append(.tooLarge(name: tooLarge[0].name, bytes: tooLarge[0].bytes))
        } else if tooLarge.count > 1 {
            notices.append(.severalTooLarge(tooLarge.count))
        }
        if unreadable { notices.append(.unreadable) }
        if dropped > 0 { notices.append(.tooMany(dropped: dropped)) }
        return notices
    }

    /// Troca cada `%@`, em ordem, sem reler o que já entrou (um nome pode ter "%@").
    private static func fill(_ format: String, _ values: String...) -> String {
        var parts = format.components(separatedBy: "%@")
        var result = parts.removeFirst()
        for (index, part) in parts.enumerated() {
            result += (index < values.count ? values[index] : "") + part
        }
        return result
    }
}

/// O que já subiu de uma mensagem. O reenvio continua daqui, sem subir de novo.
public struct UploadQueue: Equatable, Sendable {
    private let sizes: [Int64]
    private var ids: [String?]
    private var sending: Double = 0

    public init(sizes: [Int64]) {
        self.sizes = sizes
        ids = Array(repeating: nil, count: sizes.count)
    }

    /// O próximo arquivo a subir; `nil` quando todos já subiram.
    public var next: Int? { ids.firstIndex { $0 == nil } }

    /// Os ids na ordem da pessoa, só quando não falta nenhum. Sem arquivos, `nil`.
    public var fileIds: [String]? {
        guard !ids.isEmpty, next == nil else { return nil }
        return ids.compactMap { $0 }
    }

    /// De 0 a 1, pelo tamanho dos arquivos.
    public var progress: Double {
        let total = Double(sizes.reduce(0, +))
        guard total > 0 else { return next == nil ? 1 : 0 }
        var done = 0.0
        for (size, id) in zip(sizes, ids) where id != nil { done += Double(size) }
        if let next { done += Double(sizes[next]) * sending }
        return min(done / total, 1)
    }

    /// Avanço do arquivo `index`. Avisos atrasados ou de outro arquivo não contam.
    public mutating func advance(_ index: Int, to fraction: Double) {
        guard index == next, fraction > sending else { return }
        sending = min(fraction, 1)
    }

    public mutating func finish(_ index: Int, id: String) {
        guard ids.indices.contains(index), ids[index] == nil else { return }
        ids[index] = id
        sending = 0
    }

    /// O envio parou no meio de um arquivo: ele recomeça do zero.
    public mutating func interrupt() { sending = 0 }
}

/// Etiqueta de um documento: "PDF", e a cor do tipo.
public struct FileBadge: Equatable, Sendable {
    public let label: String
    /// Cor em RGB (0xRRGGBB).
    public let color: UInt32

    public init(filename: String) {
        let ext = (filename as NSString).pathExtension.lowercased()
        label = ext.isEmpty ? "ARQ" : String(ext.prefix(4)).uppercased()
        color = switch ext {
        case "pdf": 0xD14343
        case "doc", "docx": 0x2F6FED
        case "xls", "xlsx": 0x1F9A52
        case "ppt", "pptx": 0xD9822B
        case "zip": 0x7A5AF8
        default: 0x666666
        }
    }
}

extension Attachment {
    public var isVideo: Bool { provider != "klipy" && contentType?.hasPrefix("video/") ?? false }

    /// Foto ou vídeo que aparece na grade. GIFs do Klipy têm o próprio player.
    public var isGridMedia: Bool {
        provider != "klipy" && deleted != true && unavailable != true && (isImage || isVideo)
    }
}

/// Duração como "0:07", "12:40" ou "1:02:03".
public enum MediaTime {
    public static func format(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0, seconds < 360_000 else { return "0:00" }
        let total = Int(seconds.rounded())
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        func two(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
        return hours > 0 ? "\(hours):\(two(minutes)):\(two(rest))" : "\(minutes):\(two(rest))"
    }
}
