import Foundation

/// Adapts the stable IOBluetooth SPP transport to the transport-neutral
/// MainActor interface. The underlying RFCOMM implementation is untouched.
@MainActor
final class BluetoothTerminalTransportAdapter: TerminalTransport {
    var eventHandler: ((TerminalTransportEvent) -> Void)?
    let capabilities: TerminalTransportCapabilities = .bluetooth

    private let transport: BluetoothSPPTransport
    private let eventContinuation: AsyncStream<TransportEvent>.Continuation
    private var eventTask: Task<Void, Never>?
    private var lastRequest: TerminalConnectionRequest?
    private(set) var currentState: TerminalConnectionState = .disconnected
    private var connectionHasOpened = false
    private var pendingReceived: [(Data, Date)] = []

    init(transport: BluetoothSPPTransport = BluetoothSPPTransport()) {
        self.transport = transport
        let pair = AsyncStream<TransportEvent>.makeStream()
        self.eventContinuation = pair.continuation
        let continuation = pair.continuation

        // Bluetooth callbacks may arrive on IOBluetooth's threads. Yielding
        // into one stream gives the MainActor consumer a single FIFO source.
        transport.eventHandler = { event in
            continuation.yield(event)
        }

        eventTask = Task { @MainActor [weak self] in
            for await event in pair.stream {
                guard !Task.isCancelled, let self else { return }
                self.ingest(event)
            }
        }
    }

    deinit {
        eventTask?.cancel()
        eventContinuation.finish()
    }

    var canReconnect: Bool {
        lastRequest != nil
    }

    func connect(to request: TerminalConnectionRequest) {
        guard case .bluetoothSPP(let address, _) = request else {
            failInvalidRequest("蓝牙传输收到了不匹配的连接请求。")
            return
        }
        lastRequest = request
        connectionHasOpened = false
        pendingReceived.removeAll(keepingCapacity: false)
        transport.connect(to: .bluetoothSPP(address: address, name: request.displayName))
    }

    func reconnect() {
        guard case .bluetoothSPP(let address, let name)? = lastRequest else {
            return
        }

        if currentState.isConnected || currentState.isBusy {
            transport.disconnect()
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard let self, !Task.isCancelled else { return }
                self.transport.connect(to: .bluetoothSPP(address: address, name: name))
            }
        } else {
            transport.connect(to: .bluetoothSPP(address: address, name: name))
        }
    }

    func disconnect() {
        transport.disconnect()
    }

    @discardableResult
    func send(_ data: Data) -> Bool {
        transport.send(data)
    }

    func resize(columns: Int, rows: Int) {
        // RFCOMM Console has no PTY window-size request.
    }

    /// Single MainActor ingestion point for every event produced by the
    /// underlying Bluetooth transport. Data that overtakes the delayed
    /// connected state notification is buffered and released immediately
    /// after that state, preserving the externally visible FIFO order.
    func ingest(_ event: TransportEvent) {
        switch event {
        case .stateChanged(let state):
            let mapped = Self.map(state, request: lastRequest)
            currentState = mapped
            eventHandler?(.stateChanged(mapped))

            if case .connected = mapped {
                connectionHasOpened = true
                flushPendingReceived()
            } else if case .failed = mapped {
                connectionHasOpened = false
                pendingReceived.removeAll()
            } else if case .disconnected = mapped {
                connectionHasOpened = false
                pendingReceived.removeAll()
            }

            if case .failed(let failure) = mapped {
                eventHandler?(.error(failure))
            }
        case .received(let data, let timestamp):
            if connectionHasOpened {
                eventHandler?(.received(data, timestamp))
            } else {
                pendingReceived.append((data, timestamp))
            }
        case .sent(let data, let timestamp):
            eventHandler?(.sent(data, timestamp))
        }
    }

    private func flushPendingReceived() {
        guard !pendingReceived.isEmpty else { return }
        let buffered = pendingReceived
        pendingReceived.removeAll(keepingCapacity: false)
        for (data, timestamp) in buffered {
            eventHandler?(.received(data, timestamp))
        }
    }

    private func failInvalidRequest(_ message: String) {
        let failure = TerminalTransportFailure(category: .invalidConfiguration, message: message)
        currentState = .failed(failure)
        eventHandler?(.stateChanged(.failed(failure)))
        eventHandler?(.error(failure))
    }

    static func map(
        _ state: SPPConnectionState,
        request: TerminalConnectionRequest?
    ) -> TerminalConnectionState {
        let endpoint: String
        if case .bluetoothSPP(let address, _)? = request {
            endpoint = address
        } else {
            endpoint = "Bluetooth SPP"
        }

        switch state {
        case .disconnected:
            return .disconnected
        case .resolvingSDP:
            return .connecting(.discoveringServices(TerminalConnectionDetail(
                title: "正在查询 SPP 服务…"
            )))
        case .openingRFCOMM(let channelID, let compatibilityFallback):
            return .connecting(.openingChannel(TerminalConnectionDetail(
                title: compatibilityFallback
                    ? "SDP 未响应，正在尝试兼容 RFCOMM 通道 \(channelID)…"
                    : "正在打开 RFCOMM 通道 \(channelID)…",
                detail: "CH \(channelID)",
                badge: compatibilityFallback ? "SDP 回退" : nil,
                channelIdentifier: Int(channelID),
                usesCompatibilityFallback: compatibilityFallback
            )))
        case .connected(let channelID, let mtu, let compatibilityFallback):
            let suffix = compatibilityFallback ? " · SDP 兼容回退" : ""
            return .connected(TerminalConnectionInfo(
                kind: .bluetooth,
                endpoint: endpoint,
                title: "RFCOMM 已连接",
                detail: "CH \(channelID) · MTU \(mtu)\(suffix)",
                badge: compatibilityFallback ? "SDP 回退" : nil,
                channelIdentifier: Int(channelID),
                mtu: mtu,
                usesCompatibilityFallback: compatibilityFallback
            ))
        case .disconnecting:
            return .disconnecting
        case .failed(let message):
            return .failed(TerminalTransportFailure(category: .connection, message: message))
        }
    }
}
