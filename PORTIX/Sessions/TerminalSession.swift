import Foundation

@MainActor
final class TerminalSession: ObservableObject, Identifiable {
    let id = UUID()
    let terminal = TerminalEmulator()
    let logger = SessionLogger()

    @Published var title: String
    @Published var inputText = ""
    @Published private(set) var connectionState: SPPConnectionState = .disconnected
    @Published private(set) var deviceAddress: String?
    @Published private(set) var deviceName = "未连接设备"
    @Published private(set) var rxBytes = 0
    @Published private(set) var txBytes = 0
    @Published var lastError: String?
    @Published var scrollState: TerminalScrollState = .following

    var onConnected: ((String, String) -> Void)?
    var onStateChanged: ((SPPConnectionState) -> Void)?

    private let transport: ConsoleTransport
    private var lastPeer: BluetoothPeer?
    private var logDeviceName = "未连接设备"
    private var logDeviceAddress = "未连接"

    init(title: String = "新终端", transport: ConsoleTransport = BluetoothSPPTransport()) {
        self.title = title
        self.transport = transport
        transport.eventHandler = { [weak self] event in
            DispatchQueue.main.async {
                self?.handle(event)
            }
        }
    }

    func connect(to peer: BluetoothPeer) {
        guard !connectionState.isBusy, !connectionState.isConnected else { return }
        lastPeer = peer
        deviceAddress = peer.address
        deviceName = peer.name
        title = peer.name
        lastError = nil
        logDeviceName = peer.name
        logDeviceAddress = peer.address
        transport.connect(to: .bluetoothSPP(address: peer.address, name: peer.name))
    }

    func reconnect() {
        guard let lastPeer else {
            lastError = "当前标签页没有可重连的历史设备。"
            return
        }
        if connectionState.isConnected || connectionState.isBusy {
            disconnect()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.transport.connect(to: .bluetoothSPP(
                    address: lastPeer.address,
                    name: lastPeer.name
                ))
            }
        } else {
            connect(to: lastPeer)
        }
    }

    func disconnect() {
        transport.disconnect()
    }

    func sendInput() {
        let command = inputText
        guard connectionState.isConnected else {
            lastError = "RFCOMM 通道尚未打开，无法发送命令。"
            return
        }
        let data = Data((command + "\r\n").utf8)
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
        guard connectionState.isConnected else {
            lastError = "RFCOMM 通道尚未打开，无法发送数据。"
            return false
        }
        guard transport.send(data) else {
            lastError = "RFCOMM 写入请求失败。"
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

    var canReconnect: Bool { lastPeer != nil }
    var canSend: Bool { connectionState.isConnected }

    private func handle(_ event: TransportEvent) {
        switch event {
        case .stateChanged(let state):
            connectionState = state
            if case .connected = state {
                lastError = nil
                if let address = deviceAddress {
                    onConnected?(address, deviceName)
                }
            } else if case .failed(let message) = state {
                lastError = message
            }
            onStateChanged?(state)

        case .received(let data, let timestamp):
            guard !data.isEmpty else { return }
            rxBytes += data.count
            logger.recordOutput(data, timestamp: timestamp)
            terminal.feed(data)

        case .sent(let data, _):
            guard !data.isEmpty else { return }
            txBytes += data.count
        }
    }

    func currentLogIdentity() -> (name: String, address: String) {
        if let address = deviceAddress {
            return (deviceName, address)
        }
        return (logDeviceName, logDeviceAddress)
    }
}
