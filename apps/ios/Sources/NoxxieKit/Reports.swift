/// Motivos que a API aceita numa denúncia, na ordem da tela.
public enum ReportReason: String, Codable, CaseIterable, Identifiable, Sendable {
    case spam, harassment, hate, sexual, minors, violence, impersonation, other

    public var id: String { rawValue }

    /// Tamanho máximo da descrição.
    public static let maxDetails = 1000
}

struct ReportBody: Encodable {
    let reason: ReportReason
    /// Omitido quando vazio.
    let details: String?

    init(reason: ReportReason, details: String) {
        self.reason = reason
        self.details = details.isEmpty ? nil : details
    }
}
