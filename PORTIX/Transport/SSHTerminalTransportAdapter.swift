import Foundation
import PORTIXSSH

/// MainActor bridge between the transport-neutral terminal and the
/// SSHTransport actor. Network and SSH protocol work stays inside PORTIXSSH.
@MainActor
final class SSHTerminalTransportAdapter: TerminalTransport {
    var eventHandler: ((TerminalTransportEvent) -> Void)?
    let capabilities: TerminalTransportCapabilities = .ssh

    private enum Lifecycle: Equatable {
        case idle
        case connecting(UUID)
        case connected(UUID)
        case disconnecting(UUID)

        var attemptID: UUID? {
            switch self {
            case .idle:
                return nil
            case .connecting(let id), .connected(let id), .disconnecting(let id):
                return id
            }
        }
    }

    private enum OutboundCommand: Sendable {
        case connect(SSHConnectionRequest)
        case input(Data)
        case resize(TerminalWindowSize)
        case disconnect
    }

    private enum BridgeEvent: Sendable {
        case transport(SSHTransportEvent)
        case operationFailure(TerminalTransportFailure)
        case disconnectCompleted(UUID)
    }

    private struct PendingReconnect {
        let token: UUID
        let request: SSHConnectionRequest
    }

    private let transport: SSHTransport
    /// Optional async seam used to delay the actual disconnect after all
    /// previously accepted outbound commands have drained. Production uses nil.
    private let beforeDisconnect: (@Sendable () async -> Void)?

    private var lastRequest: SSHConnectionRequest?
    private(set) var currentState: TerminalConnectionState = .disconnected
    private var lifecycle: Lifecycle = .idle

    private var bridgeID: UUID?
    private var eventContinuation: AsyncStream<BridgeEvent>.Continuation?
    private var commandContinuation: AsyncStream<OutboundCommand>.Continuation?
    private var eventTask: Task<Void, Never>?
    private var commandTask: Task<Void, Never>?

    private var pendingReconnect: PendingReconnect?
    private var reconnectTimeoutTask: Task<Void, Never>?

    init(
        transport: SSHTransport = SSHTransport(),
        beforeDisconnect: (@Sendable () async -> Void)? = nil
    ) {
        self.transport = transport
        self.beforeDisconnect = beforeDisconnect
    }

    deinit {
        eventTask?.cancel()
        reconnectTimeoutTask?.cancel()
        eventContinuation?.finish()
        commandContinuation?.finish()

        let needsFallbackCleanup: Bool
        switch lifecycle {
        case .idle:
            needsFallbackCleanup = false
        case .disconnecting:
            // If the ordered command task exists, let it drain accepted input
            // and its buffered disconnect after the adapter is released.
            needsFallbackCleanup = commandTask == nil
        case .connecting, .connected:
            commandTask?.cancel()
            needsFallbackCleanup = true
        }

        if needsFallbackCleanup {
            let transport = transport
            Task {
                await transport.disconnect()
            }
        }
    }

    var canReconnect: Bool {
        lastRequest != nil
    }

    func connect(to request: TerminalConnectionRequest) {
        guard case .ssh(let sshRequest) = request else {
            emitError(
                category: .invalidConfiguration,
                message: "SSH 传输收到了不匹配的连接请求。"
            )
            return
        }
        guard lifecycle == .idle else {
            emitError(
                category: .invalidConfiguration,
                message: "当前 SSH 通道已有连接、正在连接或正在断开"
            )
            return
        }

        cancelPendingReconnect()
        lastRequest = sshRequest
        startBridgeAndConnect(sshRequest)
    }

    func reconnect() {
        guard let request = lastRequest else {
            emitError(
                category: .invalidConfiguration,
                message: "当前标签页没有可重连的 SSH 连接。"
            )
            return
        }
        guard pendingReconnect == nil, reconnectTimeoutTask == nil else {
            return
        }

        switch lifecycle {
        case .idle:
            startBridgeAndConnect(request)
        case .connecting(let id), .connected(let id):
            armReconnect(request)
            beginDisconnect(id: id)
        case .disconnecting:
            armReconnect(request)
        }
    }

    func disconnect() {
        cancelPendingReconnect()

        switch lifecycle {
        case .idle:
            if currentState != .disconnected {
                publish(.disconnected)
            }
        case .disconnecting:
            return
        case .connecting(let id), .connected(let id):
            beginDisconnect(id: id)
        }
    }

    @discardableResult
    func send(_ data: Data) -> Bool {
        guard !data.isEmpty else { return true }
        guard case .connected = lifecycle, let commandContinuation else {
            return false
        }
        commandContinuation.yield(.input(data))
        return true
    }

    func resize(columns: Int, rows: Int) {
        guard columns > 0, rows > 0,
              case .connected = lifecycle,
              let commandContinuation else {
            return
        }
        commandContinuation.yield(.resize(TerminalWindowSize(columns: columns, rows: rows)))
    }

    private func startBridgeAndConnect(_ request: SSHConnectionRequest) {
        precondition(lifecycle == .idle)
        resetBridgeResources()

        let id = UUID()
        bridgeID = id

        let (eventStream, eventContinuation) = AsyncStream<BridgeEvent>.makeStream()
        let (commandStream, commandContinuation) = AsyncStream<OutboundCommand>.makeStream()
        self.eventContinuation = eventContinuation
        self.commandContinuation = commandContinuation

        // Enqueue connect synchronously so a disconnect/reconnect issued
        // before the event task starts can only be appended after connect.
        commandContinuation.yield(.connect(request))

        lifecycle = .connecting(id)
        let initial = Self.mapState(
            .connecting(host: request.host, port: request.port),
            request: request
        )
        currentState = initial
        eventHandler?(.stateChanged(initial))

        let transport = transport
        eventTask = Task { @MainActor [weak self, transport] in
            await transport.setEventHandler { event in
                eventContinuation.yield(.transport(event))
            }
            guard let self, self.isActive(id) else { return }

            self.startCommandLoop(
                id: id,
                stream: commandStream,
                rawEvents: eventContinuation
            )

            for await event in eventStream {
                guard !Task.isCancelled, self.isActive(id) else { break }
                self.handle(event, request: request, id: id)
            }
        }
    }

    private func startCommandLoop(
        id: UUID,
        stream: AsyncStream<OutboundCommand>,
        rawEvents: AsyncStream<BridgeEvent>.Continuation
    ) {
        let transport = transport
        let beforeDisconnect = beforeDisconnect
        commandTask = Task { @MainActor [transport, rawEvents, beforeDisconnect] in
            for await command in stream {
                if Task.isCancelled { return }
                switch command {
                case .connect(let request):
                    let configuration = SSHConnectionConfiguration(
                        host: request.host,
                        port: request.port,
                        username: request.username,
                        terminalSize: SSHTerminalSize(
                            columns: request.terminalSize.columns,
                            rows: request.terminalSize.rows
                        ),
                        timeout: request.timeout
                    )
                    let hostKeyHandler: SSHHostKeyHandler = { key in
                        await request.hostKeyHandler(TerminalHostKeyInfo(
                            algorithm: key.algorithm,
                            openSSHPublicKey: key.openSSHPublicKey,
                            sha256Fingerprint: key.sha256Fingerprint
                        ))
                    }
                    do {
                        try await transport.connect(
                            to: configuration,
                            password: request.password,
                            hostKeyHandler: hostKeyHandler
                        )
                    } catch {
                        rawEvents.yield(.operationFailure(
                            SSHTerminalTransportAdapter.mapFailure(error)
                        ))
                    }

                case .input(let data):
                    do {
                        try await transport.send(data)
                    } catch {
                        if let failure = error as? SSHFailure, failure == .notConnected {
                            rawEvents.yield(.operationFailure(
                                SSHTerminalTransportAdapter.mapFailure(failure)
                            ))
                        }
                    }

                case .resize(let size):
                    do {
                        try await transport.resize(to: SSHTerminalSize(
                            columns: size.columns,
                            rows: size.rows
                        ))
                    } catch {
                        if let failure = error as? SSHFailure, failure == .notConnected {
                            rawEvents.yield(.operationFailure(
                                SSHTerminalTransportAdapter.mapFailure(failure)
                            ))
                        }
                    }

                case .disconnect:
                    if let beforeDisconnect {
                        await beforeDisconnect()
                    }
                    await transport.disconnect()
                    rawEvents.yield(.disconnectCompleted(id))
                }
            }
        }
    }

    private func handle(
        _ event: BridgeEvent,
        request: SSHConnectionRequest,
        id: UUID
    ) {
        guard isActive(id) else { return }

        switch event {
        case .transport(.stateChanged(let sshState)):
            handleState(sshState, request: request, id: id)

        case .transport(.received(let data, let timestamp)):
            eventHandler?(.received(data, timestamp))

        case .transport(.sent(let data, let timestamp)):
            eventHandler?(.sent(data, timestamp))

        case .operationFailure(let failure):
            publish(.failed(failure))
            if case .disconnecting = lifecycle {
                return
            }
            finishAttempt(id)

        case .disconnectCompleted(let completedID):
            guard completedID == id, case .disconnecting = lifecycle else { return }
            if currentState != .disconnected {
                publish(.disconnected)
            }
            finishAttempt(id)
        }
    }

    private func handleState(
        _ sshState: SSHConnectionState,
        request: SSHConnectionRequest,
        id: UUID
    ) {
        let mapped = Self.mapState(sshState, request: request)

        switch sshState {
        case .connected:
            if case .disconnecting = lifecycle {
                return
            }
            if case .connecting = lifecycle {
                lifecycle = .connected(id)
            }
            publish(mapped)

        case .failed, .disconnected:
            publish(mapped)
            if case .disconnecting = lifecycle {
                return
            }
            finishAttempt(id)

        case .disconnecting:
            if case .disconnecting = lifecycle {
                publish(mapped)
            }

        case .connecting, .authenticating, .openingShell:
            if case .disconnecting = lifecycle {
                return
            }
            publish(mapped)
        }
    }

    private func beginDisconnect(id: UUID) {
        guard lifecycle.attemptID == id else { return }
        if case .disconnecting = lifecycle {
            return
        }
        lifecycle = .disconnecting(id)
        publish(.disconnecting)
        commandContinuation?.yield(.disconnect)
    }

    private func armReconnect(_ request: SSHConnectionRequest) {
        let token = UUID()
        pendingReconnect = PendingReconnect(token: token, request: request)
        reconnectTimeoutTask?.cancel()

        let timeoutSeconds = max(1, min(request.timeout, 30))
        reconnectTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(
                nanoseconds: UInt64(timeoutSeconds * 1_000_000_000)
            )
            guard let self, !Task.isCancelled, self.pendingReconnect?.token == token else {
                return
            }
            self.pendingReconnect = nil
            self.reconnectTimeoutTask = nil
            self.emitError(
                category: .timeout,
                message: "等待 SSH 断开以重新连接超时。"
            )
        }
    }

    private func cancelPendingReconnect() {
        pendingReconnect = nil
        reconnectTimeoutTask?.cancel()
        reconnectTimeoutTask = nil
    }

    private func publish(_ mapped: TerminalConnectionState) {
        guard currentState != mapped else { return }
        currentState = mapped
        eventHandler?(.stateChanged(mapped))
        if case .failed(let failure) = mapped {
            eventHandler?(.error(failure))
        }
    }

    private func finishAttempt(_ id: UUID) {
        guard lifecycle.attemptID == id else { return }

        let reconnectRequest = pendingReconnect?.request
        if reconnectRequest != nil {
            pendingReconnect = nil
            reconnectTimeoutTask?.cancel()
            reconnectTimeoutTask = nil
        }

        commandTask?.cancel()
        commandTask = nil
        eventContinuation?.finish()
        eventContinuation = nil
        commandContinuation?.finish()
        commandContinuation = nil
        bridgeID = nil
        eventTask = nil
        lifecycle = .idle

        if let reconnectRequest {
            startBridgeAndConnect(reconnectRequest)
        }
    }

    private func resetBridgeResources() {
        eventTask?.cancel()
        eventTask = nil
        commandTask?.cancel()
        commandTask = nil
        eventContinuation?.finish()
        eventContinuation = nil
        commandContinuation?.finish()
        commandContinuation = nil
        bridgeID = nil
    }

    private func isActive(_ id: UUID) -> Bool {
        lifecycle.attemptID == id && bridgeID == id
    }

    private func emitError(
        category: TerminalTransportFailure.Category,
        message: String
    ) {
        eventHandler?(.error(TerminalTransportFailure(
            category: category,
            message: message
        )))
    }

    nonisolated static func isTerminal(_ state: TerminalConnectionState) -> Bool {
        switch state {
        case .disconnected, .failed:
            return true
        case .connecting, .connected, .disconnecting:
            return false
        }
    }

    nonisolated static func mapState(
        _ state: SSHConnectionState,
        request: SSHConnectionRequest
    ) -> TerminalConnectionState {
        let endpoint = request.logIdentifier
        switch state {
        case .disconnected:
            return .disconnected
        case .connecting(let host, let port):
            return .connecting(.establishingConnection(TerminalConnectionDetail(
                title: "正在连接 SSH 主机 \(host):\(port)…"
            )))
        case .authenticating(let host, let port):
            return .connecting(.authenticating(TerminalConnectionDetail(
                title: "正在认证 SSH 用户…",
                detail: "\(request.username)@\(host):\(port)"
            )))
        case .openingShell(let host, let port):
            return .connecting(.openingShell(TerminalConnectionDetail(
                title: "正在打开 SSH 交互式 Shell…",
                detail: "\(host):\(port)"
            )))
        case .connected(let host, let port, let terminalSize):
            return .connected(TerminalConnectionInfo(
                kind: .ssh,
                endpoint: endpoint,
                title: "SSH 已连接",
                detail: "\(request.username)@\(host):\(port) · \(terminalSize.columns)×\(terminalSize.rows)"
            ))
        case .disconnecting:
            return .disconnecting
        case .failed(let failure):
            return .failed(mapFailure(failure))
        }
    }

    nonisolated static func mapFailure(_ error: Error) -> TerminalTransportFailure {
        guard let failure = error as? SSHFailure else {
            return TerminalTransportFailure(
                category: .unknown,
                message: error.localizedDescription
            )
        }

        let category: TerminalTransportFailure.Category
        switch failure {
        case .invalidConfiguration:
            category = .invalidConfiguration
        case .hostKeyRejected:
            category = .hostKey
        case .timeout:
            category = .timeout
        case .connection:
            category = .connection
        case .handshakeOrAuthentication:
            category = .authentication
        case .shellUnavailable:
            category = .shell
        case .writeFailed:
            category = .write
        case .notConnected, .disconnected:
            category = .disconnected
        }
        return TerminalTransportFailure(
            category: category,
            message: failure.localizedDescription
        )
    }
}
