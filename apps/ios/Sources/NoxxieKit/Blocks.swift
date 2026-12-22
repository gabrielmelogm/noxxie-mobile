import Foundation

/// Uma pessoa da lista de bloqueados (`GET /blocks`).
public struct BlockedPerson: Codable, Hashable, Identifiable, Sendable {
    public var user: User
    public var createdAt: Date

    public var id: String { user.id }

    public init(user: User, createdAt: Date) {
        self.user = user
        self.createdAt = createdAt
    }
}
