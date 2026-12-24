import Foundation

public struct SSHTerminalSize: Equatable, Sendable {
    public var columns: Int
    public var rows: Int
    public var pixelWidth: Int
    public var pixelHeight: Int

    public init(
        columns: Int = 120,
        rows: Int = 40,
        pixelWidth: Int = 0,
        pixelHeight: Int = 0
    ) {
        self.columns = columns
        self.rows = rows
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    var isValid: Bool {
        columns > 0 && rows > 0 && pixelWidth >= 0 && pixelHeight >= 0
    }
}

public struct SSHConnectionConfiguration: Equatable, Sendable {
    public var host: String
    public var port: Int
    public var username: String
    public var terminalSize: SSHTerminalSize
    public var timeout: TimeInterval

    public init(
        host: String,
        port: Int = 22,
        username: String,
        terminalSize: SSHTerminalSize = SSHTerminalSize(),
        timeout: TimeInterval = 15
    ) {
        self.host = host
        self.port = port
        self.username = username
        self.terminalSize = terminalSize
        self.timeout = timeout
    }

    public func validated() throws -> SSHConnectionConfiguration {
        var normalized = self
        normalized.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.username = username.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !normalized.host.isEmpty else {
            throw SSHFailure.invalidConfiguration("主机地址不能为空")
        }
        guard (1...65_535).contains(normalized.port) else {
            throw SSHFailure.invalidConfiguration("端口必须在 1–65535 之间")
        }
        guard !normalized.username.isEmpty else {
            throw SSHFailure.invalidConfiguration("SSH 用户名不能为空")
        }
        guard normalized.terminalSize.isValid else {
            throw SSHFailure.invalidConfiguration("终端尺寸无效")
        }
        guard normalized.timeout > 0 else {
            throw SSHFailure.invalidConfiguration("连接超时必须大于 0")
        }
        return normalized
    }
}

/// Public host key data suitable for trust-on-first-use confirmation and pinning.
/// The key itself is not secret.
public struct SSHHostKey: Equatable, Hashable, Sendable {
    public let algorithm: String
    public let openSSHPublicKey: String
    public let sha256Fingerprint: String

    public init(
        algorithm: String,
        openSSHPublicKey: String,
        sha256Fingerprint: String
    ) {
        self.algorithm = algorithm
        self.openSSHPublicKey = openSSHPublicKey
        self.sha256Fingerprint = sha256Fingerprint
    }
}

public typealias SSHHostKeyHandler = @Sendable (SSHHostKey) async -> Bool

public enum SSHFailure: Error, Equatable, Sendable, LocalizedError {
    case invalidConfiguration(String)
    case hostKeyRejected(SSHHostKey)
    case timeout(String)
    case connection(String)
    case handshakeOrAuthentication(String)
    case shellUnavailable(String)
    case notConnected
    case writeFailed(String)
    case disconnected

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let message):
            return "SSH 配置无效：\(message)"
        case .hostKeyRejected(let key):
            return "SSH 主机密钥未通过验证：\(key.algorithm) \(key.sha256Fingerprint)"
        case .timeout(let message):
            return "SSH 操作超时：\(message)"
        case .connection(let message):
            return "无法连接 SSH 主机：\(message)"
        case .handshakeOrAuthentication(let message):
            return "SSH 协商或认证失败：\(message)"
        case .shellUnavailable(let message):
            return "远端未接受交互式终端：\(message)"
        case .notConnected:
            return "SSH 会话尚未连接"
        case .writeFailed(let message):
            return "SSH 数据发送失败：\(message)"
        case .disconnected:
            return "SSH 连接已断开"
        }
    }
}

public enum SSHConnectionState: Equatable, Sendable {
    case disconnected
    case connecting(host: String, port: Int)
    case authenticating(host: String, port: Int)
    case openingShell(host: String, port: Int)
    case connected(host: String, port: Int, terminalSize: SSHTerminalSize)
    case disconnecting
    case failed(SSHFailure)
}

public enum SSHTransportEvent: Sendable {
    case stateChanged(SSHConnectionState)
    case received(Data, Date)
    case sent(Data, Date)
}
