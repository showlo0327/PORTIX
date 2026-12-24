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

enum FavoriteActivityStore {
    static let defaultsKey = "sidebar.favoriteActivity.v1"

    static func markBluetooth(
        address: String,
        at date: Date = Date(),
        defaults: UserDefaults = .standard
    ) {
        setTimestamp(
            date.timeIntervalSince1970,
            for: bluetoothKey(address: address),
            defaults: defaults
        )
    }

    static func markSSH(
        id: UUID,
        at date: Date = Date(),
        defaults: UserDefaults = .standard
    ) {
        setTimestamp(
            date.timeIntervalSince1970,
            for: sshKey(id: id),
            defaults: defaults
        )
    }

    static func clearBluetooth(
        address: String,
        defaults: UserDefaults = .standard
    ) {
        removeValue(for: bluetoothKey(address: address), defaults: defaults)
    }

    static func clearSSH(id: UUID, defaults: UserDefaults = .standard) {
        removeValue(for: sshKey(id: id), defaults: defaults)
    }

    static func sortedFavorites(
        _ items: [UnifiedSidebarItem],
        defaults: UserDefaults = .standard
    ) -> [UnifiedSidebarItem] {
        let timestamps = defaults.dictionary(forKey: defaultsKey) ?? [:]
        return items.sorted { left, right in
            let leftTimestamp = timestamps[key(for: left)] as? Double
                ?? fallbackDate(left).timeIntervalSince1970
            let rightTimestamp = timestamps[key(for: right)] as? Double
                ?? fallbackDate(right).timeIntervalSince1970
            if leftTimestamp != rightTimestamp {
                return leftTimestamp > rightTimestamp
            }
            return left.name.localizedCaseInsensitiveCompare(right.name) == .orderedAscending
        }
    }

    static func timestamp(
        for item: UnifiedSidebarItem,
        defaults: UserDefaults = .standard
    ) -> Date? {
        guard let value = (defaults.dictionary(forKey: defaultsKey) ?? [:])[key(for: item)]
            as? Double else {
            return nil
        }
        return Date(timeIntervalSince1970: value)
    }

    private static func bluetoothKey(address: String) -> String {
        "bluetooth:\(address)"
    }

    private static func sshKey(id: UUID) -> String {
        "ssh:\(id.uuidString)"
    }

    private static func key(for item: UnifiedSidebarItem) -> String {
        switch item {
        case .bluetooth(let device):
            return bluetoothKey(address: device.address)
        case .ssh(let host):
            return sshKey(id: host.id)
        }
    }

    private static func fallbackDate(_ item: UnifiedSidebarItem) -> Date {
        switch item {
        case .bluetooth(let device):
            return device.createdAt
        case .ssh(let host):
            return host.createdAt
        }
    }

    private static func setTimestamp(
        _ value: TimeInterval,
        for key: String,
        defaults: UserDefaults
    ) {
        var values = defaults.dictionary(forKey: defaultsKey) ?? [:]
        values[key] = value
        defaults.set(values, forKey: defaultsKey)
    }

    private static func removeValue(
        for key: String,
        defaults: UserDefaults
    ) {
        var values = defaults.dictionary(forKey: defaultsKey) ?? [:]
        values.removeValue(forKey: key)
        defaults.set(values, forKey: defaultsKey)
    }
}
