import Foundation

enum BluetoothAddress {
    /// IOBluetooth commonly returns AA-BB-CC-DD-EE-FF while its initializer and
    /// the UI historically use AA:BB:CC:DD:EE:FF. Persist one canonical form.
    static func normalize(_ raw: String) -> String? {
        let candidate = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: ":")
            .uppercased()
        guard candidate.range(
            of: #"^([0-9A-F]{2}:){5}[0-9A-F]{2}$"#,
            options: .regularExpression
        ) != nil else {
            return nil
        }
        return candidate
    }
}

struct DeviceGroup: Identifiable, Hashable {
    let id: UUID
    var name: String
    var sortOrder: Int
    var isExpanded: Bool
}

struct DeviceRecord: Identifiable, Hashable {
    var id: String { address }
    var address: String
    var name: String
    var groupID: UUID?
    var isFavorite: Bool
    var lastConnectedAt: Date?
    var notes: String
    var sortOrder: Int
    var createdAt: Date
}

struct BluetoothPeer: Identifiable, Hashable {
    var id: String { address }
    let address: String
    var name: String
    var isPaired: Bool
    var rssi: Int?
    var isFromSystemSelector: Bool = false
    var isDiscoveredInScan: Bool = false
}

struct LogHistoryEntry: Identifiable, Hashable {
    let id: Int64
    let path: String
    let deviceAddress: String
    let deviceName: String
    let startedAt: Date

    var url: URL { URL(fileURLWithPath: path) }
}

enum SPPConnectionState: Equatable {
    case disconnected
    case resolvingSDP
    case openingRFCOMM(channelID: UInt8, compatibilityFallback: Bool)
    case connected(channelID: UInt8, mtu: Int, compatibilityFallback: Bool)
    case disconnecting
    case failed(String)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var isBusy: Bool {
        switch self {
        case .resolvingSDP, .openingRFCOMM, .disconnecting:
            return true
        case .disconnected, .connected, .failed:
            return false
        }
    }

    var displayText: String {
        switch self {
        case .disconnected:
            return "未连接"
        case .resolvingSDP:
            return "正在查询 SPP 服务…"
        case .openingRFCOMM(let channelID, let compatibilityFallback):
            return compatibilityFallback
                ? "SDP 未响应，正在尝试兼容 RFCOMM 通道 \(channelID)…"
                : "正在打开 RFCOMM 通道 \(channelID)…"
        case .connected(let channelID, let mtu, let compatibilityFallback):
            let suffix = compatibilityFallback ? " · SDP 兼容回退" : ""
            return "RFCOMM 已连接 · Channel \(channelID) · MTU \(mtu)\(suffix)"
        case .disconnecting:
            return "正在断开…"
        case .failed(let message):
            return "连接失败：\(message)"
        }
    }

    var symbolName: String {
        switch self {
        case .disconnected:
            return "circle"
        case .resolvingSDP, .openingRFCOMM:
            return "hourglass"
        case .connected:
            return "checkmark.circle.fill"
        case .disconnecting:
            return "arrow.triangle.2.circlepath"
        case .failed:
            return "exclamationmark.triangle.fill"
        }
    }

    var failureMessage: String? {
        if case .failed(let message) = self { return message }
        return nil
    }
}

struct PairingRequest: Identifiable, Equatable {
    enum Kind: Equatable {
        case pin
        case numericComparison(UInt32)
        case passkey(UInt32)
    }

    let id = UUID()
    let address: String
    let deviceName: String
    let kind: Kind
}
