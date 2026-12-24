import Foundation

enum TerminalTransportKind: String, Equatable, Sendable {
    case bluetooth
    case ssh
}

struct TerminalWindowSize: Equatable, Sendable {
    var columns: Int
    var rows: Int

    init(columns: Int, rows: Int) {
        self.columns = columns
        self.rows = rows
    }
}

struct TerminalTransportCapabilities: Equatable, Sendable {
    let kind: TerminalTransportKind
    let supportsResize: Bool
    let inputConfiguration: TerminalInputConfiguration

    static let bluetooth = TerminalTransportCapabilities(
        kind: .bluetooth,
        supportsResize: false,
        inputConfiguration: .console
    )

    static let ssh = TerminalTransportCapabilities(
        kind: .ssh,
        supportsResize: true,
        inputConfiguration: .ssh
    )
}

/// Transport-neutral host key data. PORTIXSSH types stay inside the SSH
/// adapter so the session and UI layers do not depend on the package.
struct TerminalHostKeyInfo: Equatable, Sendable {
    let algorithm: String
    let openSSHPublicKey: String
    let sha256Fingerprint: String
}

typealias TerminalHostKeyHandler = @Sendable (TerminalHostKeyInfo) async -> Bool

struct SSHConnectionRequest: Sendable {
    var displayName: String
    var host: String
    var port: Int
    var username: String
    var password: String
    var terminalSize: TerminalWindowSize
    var timeout: TimeInterval
    var hostKeyHandler: TerminalHostKeyHandler

    init(
        displayName: String? = nil,
        host: String,
        port: Int = 22,
        username: String,
        password: String,
        terminalSize: TerminalWindowSize = TerminalWindowSize(columns: 120, rows: 40),
        timeout: TimeInterval = 15,
        hostKeyHandler: @escaping TerminalHostKeyHandler
    ) {
        let normalizedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.displayName = normalizedName.isEmpty ? normalizedHost : normalizedName
        self.host = normalizedHost
        self.port = port
        self.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        self.password = password
        self.terminalSize = terminalSize
        self.timeout = timeout
        self.hostKeyHandler = hostKeyHandler
    }

    var logIdentifier: String {
        "ssh://\(username)@\(host):\(port)"
    }
}

enum TerminalConnectionRequest: Sendable {
    case bluetoothSPP(address: String, name: String)
    case ssh(SSHConnectionRequest)

    var kind: TerminalTransportKind {
        switch self {
        case .bluetoothSPP:
            return .bluetooth
        case .ssh:
            return .ssh
        }
    }

    var displayName: String {
        switch self {
        case .bluetoothSPP(_, let name):
            return name
        case .ssh(let request):
            return request.displayName
        }
    }

    var logIdentifier: String {
        switch self {
        case .bluetoothSPP(let address, _):
            return address
        case .ssh(let request):
            return request.logIdentifier
        }
    }
}

struct TerminalConnectionDetail: Equatable, Sendable {
    var title: String
    var detail: String?
    var badge: String?
    var channelIdentifier: Int?
    var mtu: Int?
    var usesCompatibilityFallback: Bool

    init(
        title: String,
        detail: String? = nil,
        badge: String? = nil,
        channelIdentifier: Int? = nil,
        mtu: Int? = nil,
        usesCompatibilityFallback: Bool = false
    ) {
        self.title = title
        self.detail = detail
        self.badge = badge
        self.channelIdentifier = channelIdentifier
        self.mtu = mtu
        self.usesCompatibilityFallback = usesCompatibilityFallback
    }
}

enum TerminalConnectionProgress: Equatable, Sendable {
    case discoveringServices(TerminalConnectionDetail)
    case openingChannel(TerminalConnectionDetail)
    case establishingConnection(TerminalConnectionDetail)
    case authenticating(TerminalConnectionDetail)
    case openingShell(TerminalConnectionDetail)

    var detail: TerminalConnectionDetail {
        switch self {
        case .discoveringServices(let detail),
             .openingChannel(let detail),
             .establishingConnection(let detail),
             .authenticating(let detail),
             .openingShell(let detail):
            return detail
        }
    }
}

struct TerminalConnectionInfo: Equatable, Sendable {
    var kind: TerminalTransportKind
    var endpoint: String
    var title: String
    var detail: String?
    var badge: String?
    var channelIdentifier: Int?
    var mtu: Int?
    var usesCompatibilityFallback: Bool

    init(
        kind: TerminalTransportKind,
        endpoint: String,
        title: String,
        detail: String? = nil,
        badge: String? = nil,
        channelIdentifier: Int? = nil,
        mtu: Int? = nil,
        usesCompatibilityFallback: Bool = false
    ) {
        self.kind = kind
        self.endpoint = endpoint
        self.title = title
        self.detail = detail
        self.badge = badge
        self.channelIdentifier = channelIdentifier
        self.mtu = mtu
        self.usesCompatibilityFallback = usesCompatibilityFallback
    }
}

struct TerminalTransportFailure: Error, Equatable, Sendable, LocalizedError {
    enum Category: Equatable, Sendable {
        case invalidConfiguration
        case connection
        case timeout
        case authentication
        case hostKey
        case shell
        case write
        case disconnected
        case unknown
    }

    let category: Category
    let message: String

    var errorDescription: String? { message }
}

enum TerminalConnectionState: Equatable, Sendable {
    case disconnected
    case connecting(TerminalConnectionProgress)
    case connected(TerminalConnectionInfo)
    case disconnecting
    case failed(TerminalTransportFailure)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var isBusy: Bool {
        switch self {
        case .connecting, .disconnecting:
            return true
        case .disconnected, .connected, .failed:
            return false
        }
    }
}

enum TerminalTransportEvent: Sendable {
    case stateChanged(TerminalConnectionState)
    case received(Data, Date)
    case sent(Data, Date)
    case error(TerminalTransportFailure)
}

@MainActor
protocol TerminalTransport: AnyObject {
    var eventHandler: ((TerminalTransportEvent) -> Void)? { get set }
    var capabilities: TerminalTransportCapabilities { get }
    var canReconnect: Bool { get }

    func connect(to request: TerminalConnectionRequest)
    func reconnect()
    func disconnect()
    @discardableResult
    func send(_ data: Data) -> Bool
    func resize(columns: Int, rows: Int)
}
