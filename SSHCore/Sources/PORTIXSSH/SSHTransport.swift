import Citadel
@preconcurrency import Crypto
import Darwin
import Foundation
import NIOCore
import NIOPosix
@preconcurrency import NIOSSH

/// Direct SSHv2 transport for interactive network-device and server shells.
///
/// The transport owns only protocol and byte-stream behavior. It does not depend on
/// SwiftUI, the Bluetooth transport, SQLite, or the application logger.
public actor SSHTransport {
    public typealias EventHandler = @Sendable (SSHTransportEvent) -> Void

    private struct ActiveSession {
        let channel: Channel
        let shellChannel: Channel
        let shellHandler: SSHShellChannelHandler
    }

    private enum Phase {
        case connecting
        case authenticating
        case openingShell
    }

    private var eventHandler: EventHandler?
    private var state: SSHConnectionState = .disconnected
    private var operationID: UUID?
    private var connectionTask: Task<Void, Never>?
    private var activeSession: ActiveSession?

    public init() {}

    public var currentState: SSHConnectionState {
        state
    }

    public func setEventHandler(_ handler: @escaping EventHandler) {
        eventHandler = handler
    }

    /// Connects with password authentication and starts an interactive PTY shell.
    ///
    /// A password is held only by the in-memory session/task and is never persisted
    /// or emitted in transport events.
    public func connect(
        to configuration: SSHConnectionConfiguration,
        password: String,
        hostKeyHandler: @escaping SSHHostKeyHandler
    ) async throws {
        let configuration = try configuration.validated()
        guard operationID == nil else {
            throw SSHFailure.invalidConfiguration("当前 SSH 通道已有连接或正在连接")
        }

        let id = UUID()
        operationID = id
        transition(.connecting(host: configuration.host, port: configuration.port), for: id)

        connectionTask = Task { [weak self] in
            guard let self else { return }
            await self.runConnect(
                id: id,
                configuration: configuration,
                password: password,
                hostKeyHandler: hostKeyHandler
            )
        }
    }

    public func send(_ data: Data) async throws {
        guard !data.isEmpty else { return }
        guard let activeSession else {
            throw SSHFailure.notConnected
        }

        do {
            try await activeSession.shellChannel.eventLoop.flatSubmit {
                var buffer = activeSession.shellChannel.allocator.buffer(capacity: data.count)
                buffer.writeBytes(data)
                return activeSession.shellChannel.writeAndFlush(
                    SSHChannelData(type: .channel, data: .byteBuffer(buffer))
                )
            }.get()
            eventHandler?(.sent(data, Date()))
        } catch {
            let failure = Self.mapError(error, phase: .openingShell)
            if let id = operationID {
                fail(failure, for: id)
            }
            _ = try? await activeSession.channel.close().get()
            throw failure
        }
    }

    public func resize(to size: SSHTerminalSize) async throws {
        let validatedSize = try SSHConnectionConfiguration(
            host: "validation",
            username: "validation",
            terminalSize: size
        ).validated().terminalSize
        guard let activeSession else {
            throw SSHFailure.notConnected
        }

        do {
            try await activeSession.shellChannel.eventLoop.flatSubmit {
                activeSession.shellChannel.triggerUserOutboundEvent(
                    SSHChannelRequestEvent.WindowChangeRequest(
                        terminalCharacterWidth: validatedSize.columns,
                        terminalRowHeight: validatedSize.rows,
                        terminalPixelWidth: validatedSize.pixelWidth,
                        terminalPixelHeight: validatedSize.pixelHeight
                    )
                )
            }.get()

            if let id = operationID,
               case .connected(let host, let port, _) = state {
                transition(
                    .connected(host: host, port: port, terminalSize: validatedSize),
                    for: id
                )
            }
        } catch {
            let failure = Self.mapError(error, phase: .openingShell)
            if let id = operationID {
                fail(failure, for: id)
            }
            _ = try? await activeSession.channel.close().get()
            throw failure
        }
    }

    public func disconnect() async {
        let session = activeSession
        activeSession = nil
        operationID = nil
        connectionTask?.cancel()
        connectionTask = nil
        state = .disconnecting
        eventHandler?(.stateChanged(.disconnecting))

        if let channel = session?.channel {
            _ = try? await channel.close().get()
        }

        state = .disconnected
        eventHandler?(.stateChanged(.disconnected))
    }

    private func runConnect(
        id: UUID,
        configuration: SSHConnectionConfiguration,
        password: String,
        hostKeyHandler: @escaping SSHHostKeyHandler
    ) async {
        var phase = Phase.connecting
        var connectingChannel: Channel?

        do {
            let channel = try await openChannel(
                configuration: configuration,
                password: password,
                hostKeyHandler: hostKeyHandler,
                phaseChanged: { [weak self] newPhase in
                    guard let self else { return }
                    await self.updatePhase(newPhase, id: id, configuration: configuration)
                }
            )
            connectingChannel = channel
            phase = .authenticating

            guard operationID == id else {
                _ = try? await channel.close().get()
                return
            }

            let sshHandler = try await channel.pipeline.handler(type: NIOSSHHandler.self).get()
            let authHandler = try await channel.pipeline.handler(type: SSHAuthenticationHandler.self).get()
            authHandler.resetTimeout(seconds: configuration.timeout, on: channel.eventLoop)
            try await authHandler.authenticated.get()

            guard operationID == id else {
                _ = try? await channel.close().get()
                return
            }

            phase = .openingShell
            transition(
                .openingShell(host: configuration.host, port: configuration.port),
                for: id
            )

            let (stream, continuation) = AsyncStream<SSHShellEvent>.makeStream()
            let shellHandler = SSHShellChannelHandler(continuation: continuation)
            let shellChannel = try await createShellChannel(
                sshHandler: sshHandler,
                on: channel,
                handler: shellHandler,
                timeout: configuration.timeout
            )

            let ptyRequest = SSHChannelRequestEvent.PseudoTerminalRequest(
                // Some network-device implementations (and Citadel's own test
                // server) ignore pty-req even when a reply is requested. The
                // following shell request is the authoritative readiness check.
                wantReply: false,
                term: "xterm",
                terminalCharacterWidth: configuration.terminalSize.columns,
                terminalRowHeight: configuration.terminalSize.rows,
                terminalPixelWidth: configuration.terminalSize.pixelWidth,
                terminalPixelHeight: configuration.terminalSize.pixelHeight,
                terminalModes: SSHTerminalModes([:])
            )
            try await shellChannel.triggerUserOutboundEvent(ptyRequest).get()

            try await shellChannel.eventLoop.flatSubmit {
                shellHandler.request(
                    SSHChannelRequestEvent.ShellRequest(wantReply: true),
                    timeout: .milliseconds(Int64(configuration.timeout * 1_000))
                )
            }.get()

            guard operationID == id else {
                _ = try? await channel.close().get()
                return
            }

            activeSession = ActiveSession(
                channel: channel,
                shellChannel: shellChannel,
                shellHandler: shellHandler
            )
            transition(
                .connected(
                    host: configuration.host,
                    port: configuration.port,
                    terminalSize: configuration.terminalSize
                ),
                for: id
            )

            var terminalError: Error?
            for await event in stream {
                guard operationID == id else { break }
                switch event {
                case .output(let data):
                    eventHandler?(.received(data, Date()))
                case .exitStatus:
                    break
                case .ended(let error):
                    terminalError = error
                }
            }

            guard operationID == id else { return }
            let channelToClose = activeSession?.channel
            activeSession = nil
            if let channelToClose {
                _ = try? await channelToClose.close().get()
            }
            guard operationID == id else { return }
            operationID = nil
            connectionTask = nil
            if let terminalError, !(terminalError is SSHFailure) {
                let failure = SSHFailure.connection(String(describing: terminalError))
                state = .failed(failure)
                eventHandler?(.stateChanged(.failed(failure)))
            } else if let failure = terminalError as? SSHFailure, failure != .disconnected {
                state = .failed(failure)
                eventHandler?(.stateChanged(.failed(failure)))
            } else {
                state = .disconnected
                eventHandler?(.stateChanged(.disconnected))
            }
        } catch is CancellationError {
            if let connectingChannel {
                _ = try? await connectingChannel.close().get()
            }
        } catch {
            if let connectingChannel {
                _ = try? await connectingChannel.close().get()
            }
            let failure = Self.mapError(error, phase: phase)
            fail(failure, for: id)
        }
    }

    private func openChannel(
        configuration: SSHConnectionConfiguration,
        password: String,
        hostKeyHandler: @escaping SSHHostKeyHandler,
        phaseChanged: @escaping @Sendable (Phase) async -> Void
    ) async throws -> Channel {
        Self.registerCompatibilityAlgorithms()
        let hostKeyDelegate = SSHHostKeyValidationDelegate(handler: hostKeyHandler)

        let bootstrap = ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .connectTimeout(.milliseconds(Int64(configuration.timeout * 1_000)))
            .channelOption(
                ChannelOptions.socket(SocketOptionLevel(SOL_SOCKET), SO_REUSEADDR),
                value: 1
            )
            .channelOption(
                ChannelOptions.socket(SocketOptionLevel(IPPROTO_TCP), TCP_NODELAY),
                value: 1
            )
            .channelInitializer { channel in
                var clientConfiguration = SSHClientConfiguration(
                    userAuthDelegate: SSHAuthenticationMethod.passwordBased(
                        username: configuration.username,
                        password: password
                    ),
                    serverAuthDelegate: hostKeyDelegate
                )
                Self.appendCompatibilityAlgorithms(to: &clientConfiguration)

                let sshHandler = NIOSSHHandler(
                    role: .client(clientConfiguration),
                    allocator: channel.allocator,
                    inboundChildChannelInitializer: nil
                )
                let authenticationHandler = SSHAuthenticationHandler(eventLoop: channel.eventLoop)
                do {
                    try channel.pipeline.syncOperations.addHandlers(
                        sshHandler,
                        authenticationHandler
                    )
                    return channel.eventLoop.makeSucceededVoidFuture()
                } catch {
                    return channel.eventLoop.makeFailedFuture(error)
                }
            }

        let channel = try await bootstrap.connect(
            host: configuration.host,
            port: configuration.port
        ).get()
        await phaseChanged(.authenticating)
        return channel
    }

    private func createShellChannel(
        sshHandler: NIOSSHHandler,
        on channel: Channel,
        handler: SSHShellChannelHandler,
        timeout: TimeInterval
    ) async throws -> Channel {
        let promise = channel.eventLoop.makePromise(of: Channel.self)
        var settled = false
        promise.futureResult.whenComplete { _ in
            settled = true
        }
        channel.eventLoop.flatSubmit {
            sshHandler.createChannel(promise) { childChannel, _ in
                childChannel.pipeline.addHandler(handler)
            }
            return channel.eventLoop.makeSucceededVoidFuture()
        }.whenFailure { error in
            if !settled {
                promise.fail(error)
            }
        }
        channel.eventLoop.scheduleTask(in: .milliseconds(Int64(timeout * 1_000))) {
            if !settled {
                promise.fail(SSHFailure.timeout("等待远端创建 Shell 通道超时"))
            }
        }
        return try await promise.futureResult.get()
    }

    private func updatePhase(
        _ phase: Phase,
        id: UUID,
        configuration: SSHConnectionConfiguration
    ) {
        guard operationID == id else { return }
        if phase == .authenticating {
            transition(
                .authenticating(host: configuration.host, port: configuration.port),
                for: id
            )
        }
    }

    private func transition(_ newState: SSHConnectionState, for id: UUID) {
        guard operationID == id else { return }
        state = newState
        eventHandler?(.stateChanged(newState))
    }

    private func fail(_ failure: SSHFailure, for id: UUID) {
        guard operationID == id else { return }
        activeSession = nil
        operationID = nil
        connectionTask = nil
        state = .failed(failure)
        eventHandler?(.stateChanged(.failed(failure)))
    }

    private static func registerCompatibilityAlgorithms() {
        // Register once-safe operations provided by NIOSSH/Citadel. Modern
        // bundled algorithms stay ahead of these compatibility additions.
        NIOSSHAlgorithms.register(transportProtectionScheme: AES128CTR.self)
        NIOSSHAlgorithms.register(keyExchangeAlgorithm: DiffieHellmanGroup14Sha256.self)
        NIOSSHAlgorithms.register(keyExchangeAlgorithm: DiffieHellmanGroup14Sha1.self)
        NIOSSHAlgorithms.register(
            publicKey: Insecure.RSA.PublicKey.self,
            signature: Insecure.RSA.Signature.self
        )
    }

    private static func appendCompatibilityAlgorithms(
        to configuration: inout SSHClientConfiguration
    ) {
        if !configuration.transportProtectionSchemes.contains(where: { $0 == AES128CTR.self }) {
            configuration.transportProtectionSchemes.append(AES128CTR.self)
        }
        if !configuration.keyExchangeAlgorithms.contains(where: {
            $0 == DiffieHellmanGroup14Sha256.self
        }) {
            configuration.keyExchangeAlgorithms.append(DiffieHellmanGroup14Sha256.self)
        }
        if !configuration.keyExchangeAlgorithms.contains(where: {
            $0 == DiffieHellmanGroup14Sha1.self
        }) {
            configuration.keyExchangeAlgorithms.append(DiffieHellmanGroup14Sha1.self)
        }
    }

    private static func mapError(_ error: Error, phase: Phase) -> SSHFailure {
        if let failure = error as? SSHFailure {
            return failure
        }
        if error is CancellationError {
            return .disconnected
        }
        if error is AuthenticationFailed {
            return .handshakeOrAuthentication("用户名或密码错误")
        }

        let nsError = error as NSError
        if nsError.domain == NSPOSIXErrorDomain,
           let code = POSIXErrorCode(rawValue: Int32(nsError.code)) {
            switch code {
            case .ECONNREFUSED:
                return .connection("远端拒绝连接")
            case .ETIMEDOUT:
                return .timeout("TCP 连接超时")
            case .EHOSTUNREACH, .ENETUNREACH:
                return .connection("目标网络不可达")
            case .ECONNRESET, .EPIPE:
                return .disconnected
            default:
                break
            }
        }

        let description = String(describing: error)
        if description.localizedCaseInsensitiveContains("allAuthenticationOptionsFailed")
            || description.localizedCaseInsensitiveContains("AuthenticationFailed") {
            return .handshakeOrAuthentication("用户名或密码错误，或设备不接受密码认证")
        }
        switch phase {
        case .connecting:
            if description.localizedCaseInsensitiveContains("timeout") {
                return .timeout(description)
            }
            return .connection(description)
        case .authenticating:
            if description.localizedCaseInsensitiveContains("timeout") {
                return .timeout("等待 SSH 协商或认证超时")
            }
            return .handshakeOrAuthentication(description)
        case .openingShell:
            if description.localizedCaseInsensitiveContains("timeout") {
                return .timeout("打开 SSH Shell 超时")
            }
            return .shellUnavailable(description)
        }
    }
}
