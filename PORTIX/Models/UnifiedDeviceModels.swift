import Foundation

enum UnifiedDeviceSelection: Hashable {
    case bluetooth(String)
    case ssh(UUID)
}

struct UnifiedDeviceGroup: Identifiable, Hashable {
    let id: String
    var name: String
    var sortOrder: Int
    var isExpanded: Bool
    let bluetoothGroupID: UUID?
    let sshGroupID: UUID?
}
