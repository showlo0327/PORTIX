import Foundation

@MainActor
final class TerminalSession: ObservableObject, Identifiable {
    let id = UUID()
    let terminal = TerminalEmulator()
    let logger = SessionLogger()

    @Published var title: String
    @Published var inputText = ""
    @Published private(set) var transportState: TerminalConnectionState = .disconnected
    @Published private(set) var deviceAddress: String?
    @Published private(set) var deviceName = "未连接设备"
    @Published private(set) var rxBytes = 0
    @Published private(set) var txBytes = 0
    @Published private(set) var localShellExitStatus: LocalShellExitStatus?
    @Published var lastError: String?
    @Published var scrollState: TerminalScrollState = .following

    var onConnected: ((String, String) -> Void)?
    var onStateChanged: ((SPPConnectionState) -> Void)?
    var onTransportStateChanged: ((TerminalConnectionState) -> Void)?

    private let transport: any TerminalTransport
    private var logDeviceName = "未连接设备"
    private var logDeviceAddress = "未连接"

    convenience init(title: String = "新终端") {
        self.init(title: title, transport: BluetoothTerminalTransportAdapter())
    }

    init(title: String = "新终端", transport: any TerminalTransport) {
        self.title = title
        self.transport = transport
        transport.eventHandler = { [weak self] event in
            self?.handle(event)
        }
    }

    var capabilities: TerminalTransportCapabilities {
        transport.capabilities
    }

    var inputConfiguration: TerminalInputConfiguration {
        capabilities.inputConfiguration
    }

    /// Temporary presentation bridge for the existing Bluetooth UI. New UI
    /// code should consume `transportState`; this mapping will be removed when
    /// the shared presentation is connected in later integration stages.
    var connectionState: SPPConnectionState {
        Self.bluetoothCompatibilityState(for: transportState)
    }

    func connect(to peer: BluetoothPeer) {
        connect(to: .bluetoothSPP(address: peer.address, name: peer.name))
    }

    func connect(to request: TerminalConnectionRequest) {
        guard !transportState.isBusy, !transportState.isConnected else { return }
        localShellExitStatus = nil
        prepareIdentity(for: request)
        lastError = nil
        transport.connect(to: request)
    }

    func reconnect() {
        guard transport.canReconnect else {
            lastError = "当前标签页没有可重连的历史设备。"
            return
        }
        if capabilities.kind == .localShell {
            localShellExitStatus = nil
            lastError = nil
        }
        transport.reconnect()
    }

    func disconnect() {
        transport.disconnect()
    }

    func resize(columns: Int, rows: Int) {
        guard capabilities.supportsResize, columns > 0, rows > 0 else { return }
        transport.resize(columns: columns, rows: rows)
    }

    func sendInput() {
        let command = inputText
        guard transportState.isConnected else {
            lastError = inactiveCommandMessage
            return
        }
        let terminator = String(decoding: inputConfiguration.returnSequence, as: UTF8.self)
        let data = Data((command + terminator).utf8)
        if sendTerminalInput(data) {
            inputText = ""
        }
    }

    @discardableResult
    func sendRaw(_ data: Data) -> Bool {
        enqueueTX(data)
    }

    @discardableResult
    func sendTerminalInput(_ data: Data) -> Bool {
        guard !data.isEmpty else { return true }
        return enqueueTX(data)
    }

    private func enqueueTX(_ data: Data) -> Bool {
        guard transportState.isConnected else {
            lastError = inactiveSendMessage
            return false
        }
        guard transport.send(data) else {
            lastError = writeRequestFailureMessage
            return false
        }
        logger.recordInput(data)
        lastError = nil
        return true
    }

    func sendControl(_ byte: UInt8) {
        _ = sendTerminalInput(Data([byte]))
    }

    func clearTerminal() {
        terminal.clear()
    }

    func followLatest() {
        scrollState = .following
    }

    func toggleAutoFollow() {
        scrollState = scrollState == .following ? .detached : .following
    }

    func pauseScrollDisplay() {
        scrollState = .paused
    }

    func resumeScrollDisplay() {
        scrollState = .following
    }

    func toggleScrollPause() {
        scrollState = scrollState == .paused ? .following : .paused
    }

    var canReconnect: Bool { transport.canReconnect }
    var canSend: Bool { transportState.isConnected }

    private var inactiveCommandMessage: String {
        switch capabilities.kind {
        case .bluetooth:
            return "RFCOMM 通道尚未打开，无法发送命令。"
        case .ssh:
            return "SSH 通道尚未连接，无法发送命令。"
        case .localShell:
            return "本地 Shell 尚未运行，无法发送命令。"
        }
    }

    private var inactiveSendMessage: String {
        switch capabilities.kind {
        case .bluetooth:
            return "RFCOMM 通道尚未打开，无法发送数据。"
        case .ssh:
            return "SSH 通道尚未连接，无法发送数据。"
        case .localShell:
            return "本地 Shell 尚未运行，无法发送数据。"
        }
    }

    private var writeRequestFailureMessage: String {
        switch capabilities.kind {
        case .bluetooth:
            return "RFCOMM 写入请求失败。"
        case .ssh:
            return "SSH 写入请求失败。"
        case .localShell:
            return "本地 Shell 输入写入失败。"
        }
    }

    private func prepareIdentity(for request: TerminalConnectionRequest) {
        let displayName = request.displayName
        let identifier = request.logIdentifier
        deviceAddress = identifier
        deviceName = displayName
        title = displayName
        logDeviceName = displayName
        logDeviceAddress = identifier
    }

    private func handle(_ event: TerminalTransportEvent) {
        switch event {
        case .stateChanged(let state):
            transportState = state
            if case .connected(let info) = state {
                lastError = nil
                localShellExitStatus = nil
                if info.kind == .bluetooth, let address = deviceAddress {
                    onConnected?(address, deviceName)
                }
            } else if case .failed(let failure) = state {
                lastError = failure.message
            }
            onStateChanged?(connectionState)
            onTransportStateChanged?(state)

        case .received(let data, let timestamp):
            guard !data.isEmpty else { return }
            rxBytes += data.count
            logger.recordOutput(data, timestamp: timestamp)
            terminal.feed(data)

        case .sent(let data, _):
            guard !data.isEmpty else { return }
            txBytes += data.count

        case .error(let failure):
            lastError = failure.message

        case .exited(let status):
            guard capabilities.kind == .localShell else { return }
            localShellExitStatus = status
            lastError = nil
        }
    }

    func currentLogIdentity() -> (name: String, address: String) {
        if let address = deviceAddress {
            return (deviceName, address)
        }
        return (logDeviceName, logDeviceAddress)
    }

    private static func bluetoothCompatibilityState(
        for state: TerminalConnectionState
    ) -> SPPConnectionState {
        switch state {
        case .disconnected:
            return .disconnected
        case .connecting(let progress):
            let detail = progress.detail
            switch progress {
            case .discoveringServices:
                return .resolvingSDP
            case .openingChannel:
                return .openingRFCOMM(
                    channelID: UInt8(clamping: detail.channelIdentifier ?? 0),
                    compatibilityFallback: detail.usesCompatibilityFallback
                )
            case .establishingConnection, .authenticating, .openingShell:
                // Compatibility bridge only. The existing Bluetooth-only views
                // do not yet consume transport-neutral progress directly.
                return .resolvingSDP
            }
        case .connected(let info):
            if info.kind == .localShell {
                return .connected(
                    channelID: 0,
                    mtu: 0,
                    compatibilityFallback: false
                )
            }
            return .connected(
                channelID: UInt8(clamping: info.channelIdentifier ?? 0),
                mtu: info.mtu ?? 0,
                compatibilityFallback: info.usesCompatibilityFallback
            )
        case .disconnecting:
            return .disconnecting
        case .failed(let failure):
            return .failed(failure.message)
        }
    }
}
