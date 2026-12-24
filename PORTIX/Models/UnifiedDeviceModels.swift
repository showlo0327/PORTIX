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

enum UnifiedSidebarItem: Identifiable, Hashable {
    case bluetooth(DeviceRecord)
    case ssh(SSHHostRecord)

    var id: UnifiedDeviceSelection {
        switch self {
        case .bluetooth(let device):
            return .bluetooth(device.address)
        case .ssh(let host):
            return .ssh(host.id)
        }
    }

    var name: String {
        switch self {
        case .bluetooth(let device):
            return device.name
        case .ssh(let host):
            return host.name
        }
    }

    var sortOrder: Int {
        switch self {
        case .bluetooth(let device):
            return device.sortOrder
        case .ssh(let host):
            return host.sortOrder
        }
    }

    var lastConnectedAt: Date? {
        switch self {
        case .bluetooth(let device):
            return device.lastConnectedAt
        case .ssh(let host):
            return host.lastConnectedAt
        }
    }
}
