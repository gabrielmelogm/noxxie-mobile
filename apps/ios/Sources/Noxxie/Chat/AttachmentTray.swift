import NoxxieKit
import Observation
import SwiftUI

/// O que vai na próxima mensagem. Fica no `ChatModel`: sair da conversa não perde os anexos.
@MainActor
@Observable
final class AttachmentTrayModel {
    private(set) var files: [OutgoingFile] = []
    /// Arquivos ainda sendo copiados ou convertidos.
    private(set) var preparing = 0
    private(set) var notices: [AttachmentNotice] = []

    var count: Int { files.count + preparing }
    var room: Int { AttachmentRules.room(after: count) }

    func add(_ sources: [AttachmentSource]) {
        let accepted = Array(sources.prefix(room))
        let dropped = sources.count - accepted.count
        notices = AttachmentNotice.summary(tooLarge: [], unreadable: false, dropped: dropped)
        guard !accepted.isEmpty else { return }
        preparing += accepted.count
        Task {
            var tooLarge: [(name: String, bytes: Int64)] = []
            var unreadable = false
            for source in accepted {
                let outcome = await AttachmentPreparation.prepare(source)
                preparing -= 1
                switch outcome {
                case .ready(let file): files.append(file)
                case .tooLarge(let name, let bytes): tooLarge.append((name: name, bytes: bytes))
                case .unreadable: unreadable = true
                }
            }
            if !tooLarge.isEmpty || unreadable {
                notices = AttachmentNotice.summary(tooLarge: tooLarge, unreadable: unreadable, dropped: dropped)
            }
        }
    }

    func remove(_ file: OutgoingFile) {
        files.removeAll { $0.id == file.id }
        notices = []
        file.delete()
    }

    func dismissNotices() { notices = [] }

    /// Os arquivos de uma mensagem recusada voltam para a bandeja vazia.
    func restore(_ returned: [OutgoingFile]) { files = returned }

    /// Entrega os arquivos à mensagem, que passa a cuidar deles.
    func take() -> [OutgoingFile] {
        defer {
            files = []
            notices = []
        }
        return files
    }
}

/// Os anexos escolhidos, acima do campo de mensagem.
struct AttachmentTray: View {
    @Environment(\.locale) private var locale
    let tray: AttachmentTrayModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !tray.notices.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Text(tray.notices.map { $0.text(locale: locale, translate: { settingsString($0, locale: locale) }) }.joined(separator: " "))
                        .font(.footnote)
                        .foregroundStyle(Theme.dangerText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { tray.dismissNotices() } label: {
                        Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(Theme.inkMuted)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(settingsString("Fechar", locale: locale)))
                }
                .padding(.horizontal, 16)
            }
            if tray.count > 0 {
                Text(String(format: settingsString("%lld de 10 arquivos · até 15 MB cada", locale: locale), locale: locale, Int64(tray.count)))
                    .font(.caption)
                    .foregroundStyle(Theme.inkSubtle)
                    .padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(tray.files) { file in
                            item(file)
                        }
                        ForEach(0..<tray.preparing, id: \.self) { _ in
                            ProgressView()
                                .frame(width: 64, height: 64)
                                .background(Theme.fill, in: .rect(cornerRadius: 12))
                                .accessibilityLabel(Text(settingsString("Preparando o arquivo", locale: locale)))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                }
            }
        }
        .padding(.vertical, tray.count > 0 || !tray.notices.isEmpty ? 6 : 0)
    }

    private func item(_ file: OutgoingFile) -> some View {
        Group {
            if file.kind == .document {
                DocumentLabel(name: file.name, bytes: file.size)
                    .padding(.leading, 10)
                    .padding(.trailing, 28)
                    .frame(width: 210, height: 64)
                    .background(Theme.fill, in: .rect(cornerRadius: 12))
            } else {
                OutgoingThumbnail(file: file)
                    .frame(width: 64, height: 64)
                    .clipShape(.rect(cornerRadius: 12))
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { tray.remove(file) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(.black.opacity(0.75), in: Circle())
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .offset(x: 8, y: -8)
            .accessibilityLabel(Text(String(format: settingsString("Tirar %@", locale: locale), file.name)))
        }
    }
}

/// Miniatura de uma foto ou vídeo que ainda não foi enviado.
struct OutgoingThumbnail: View {
    let file: OutgoingFile

    var body: some View {
        Theme.fill
            .overlay {
                if let thumbnail = file.thumbnail {
                    Image(decorative: thumbnail, scale: 1).resizable().scaledToFill()
                } else {
                    Image(systemName: file.kind == .video ? "video" : "photo").foregroundStyle(Theme.inkSubtle)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let duration = file.duration { DurationBadge(seconds: duration).padding(4) }
            }
            .clipped()
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: file.name))
    }
}

struct DurationBadge: View {
    let seconds: Double

    var body: some View {
        Text(verbatim: MediaTime.format(seconds))
            .font(.system(size: 11, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(.black.opacity(0.7), in: .rect(cornerRadius: 5))
    }
}

/// Etiqueta colorida, nome e "PDF · 825 KB".
struct DocumentLabel: View {
    @Environment(\.locale) private var locale
    let name: String
    let bytes: Int64

    var body: some View {
        let badge = FileBadge(filename: name)
        HStack(spacing: 10) {
            Text(verbatim: badge.label)
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Color(hex: badge.color), in: .rect(cornerRadius: 9))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: "\(badge.label) · \(PlanText.fileSize(bytes, locale: locale))")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSubtle)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}
