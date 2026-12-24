import Foundation

struct SSHHostGroupRecord: Identifiable, Hashable {
    let id: UUID
    var name: String
    var sortOrder: Int
    var isExpanded: Bool
    let createdAt: Date
    var updatedAt: Date
}

struct SSHHostRecord: Identifiable, Hashable {
    let id: UUID
    var name: String
    var host: String
    var port: Int
    var username: String
    var groupID: UUID?
    var notes: String
    var sortOrder: Int
    var isFavorite: Bool
    var isEnabled: Bool
    let createdAt: Date
    var updatedAt: Date
    var lastConnectedAt: Date?
}
