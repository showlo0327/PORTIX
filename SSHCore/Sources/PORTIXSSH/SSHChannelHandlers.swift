import CryptoKit
import Foundation
import NIOCore
@preconcurrency import NIOSSH

enum SSHShellEvent: Sendable {
    case output(Data)
    case exitStatus(Int)
    case ended(Error?)
}

final class SSHHostKeyValidationDelegate: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    private let handler: SSHHostKeyHandler

    init(handler: @escaping SSHHostKeyHandler) {
        self.handler = handler
    }

    func validateHostKey(
        hostKey: NIOSSHPublicKey,
        validationCompletePromise: EventLoopPromise<Void>
    ) {
        let info = SSHKeyInfo.make(from: hostKey)
        Task {
            if await handler(info) {
                validationCompletePromise.succeed(())
            } else {
                validationCompletePromise.fail(SSHFailure.hostKeyRejected(info))
            }
        }
    }
}

enum SSHKeyInfo {
    static func make(from key: NIOSSHPublicKey) -> SSHHostKey {
        let openSSH = String(openSSHPublicKey: key)
        let parts = openSSH.split(separator: " ", maxSplits: 1)
        let algorithm = parts.first.map(String.init) ?? "unknown"
        let blob = parts.dropFirst().first
            .flatMap { Data(base64Encoded: String($0)) }
        let fingerprint: String
        if let blob {
            let digest = Data(SHA256.hash(data: blob)).base64EncodedString()
            fingerprint = "SHA256:" + digest.trimmingCharacters(in: CharacterSet(charactersIn: "="))
        } else {
            fingerprint = "SHA256:invalid"
        }
        return SSHHostKey(
            algorithm: algorithm,
            openSSHPublicKey: openSSH,
            sha256Fingerprint: fingerprint
        )
    }
}

/// Bridges NIOSSH's authentication completion event into a future that can be awaited.
final class SSHAuthenticationHandler: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = Any
    typealias InboundOut = Any

    let authenticated: EventLoopFuture<Void>
    private let promise: EventLoopPromise<Void>
    private var completed = false
    private var timeoutTask: Scheduled<Void>?

    init(eventLoop: EventLoop) {
        self.promise = eventLoop.makePromise(of: Void.self)
        self.authenticated = promise.futureResult
    }

    func handlerAdded(context: ChannelHandlerContext) {
        // Keep the timeout independent of the low-level Citadel wrapper, whose login
        // timeout is hard-coded to ten seconds. Some network devices are slower.
        timeoutTask = context.eventLoop.scheduleTask(in: .seconds(20)) { [weak self] in
            self?.complete(with: .failure(SSHFailure.timeout("等待 SSH 认证超时")))
        }
    }

    func resetTimeout(seconds: TimeInterval, on eventLoop: EventLoop) {
        timeoutTask?.cancel()
        timeoutTask = eventLoop.scheduleTask(in: .milliseconds(Int64(seconds * 1_000))) { [weak self] in
            self?.complete(with: .failure(SSHFailure.timeout("等待 SSH 认证超时")))
        }
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if event is UserAuthSuccessEvent {
            complete(with: .success(()))
        }
        context.fireUserInboundEventTriggered(event)
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        complete(with: .failure(error))
    }

    func channelInactive(context: ChannelHandlerContext) {
        complete(with: .failure(SSHFailure.disconnected))
        context.fireChannelInactive()
    }

    func handlerRemoved(context: ChannelHandlerContext) {
        complete(with: .failure(SSHFailure.disconnected))
    }

    deinit {
        timeoutTask?.cancel()
        if !completed {
            promise.fail(SSHFailure.disconnected)
        }
    }

    private func complete(with result: Result<Void, Error>) {
        guard !completed else { return }
        completed = true
        timeoutTask?.cancel()
        timeoutTask = nil
        switch result {
        case .success:
            promise.succeed(())
        case .failure(let error):
            promise.fail(error)
        }
    }
}

/// Owns the session channel's inbound PTY stream and the replies to PTY/Shell requests.
final class SSHShellChannelHandler: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = SSHChannelData
    typealias InboundOut = SSHChannelData

    private let continuation: AsyncStream<SSHShellEvent>.Continuation
    private var pendingReply: EventLoopPromise<Void>?
    private var pendingReplyCompleted = true
    private var finished = false
    private var channel: Channel?

    init(continuation: AsyncStream<SSHShellEvent>.Continuation) {
        self.continuation = continuation
    }

    func handlerAdded(context: ChannelHandlerContext) {
        channel = context.channel
        context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).whenFailure { error in
            context.fireErrorCaught(error)
        }
    }

    func request(
        _ event: Any,
        timeout: TimeAmount
    ) -> EventLoopFuture<Void> {
        guard let channel else {
            preconditionFailure("SSHShellChannelHandler used before handlerAdded")
        }
        let promise = channel.eventLoop.makePromise(of: Void.self)
        pendingReply = promise
        pendingReplyCompleted = false
        channel.triggerUserOutboundEvent(event).whenFailure { error in
            self.completePendingReply(with: .failure(error))
        }
        channel.eventLoop.scheduleTask(in: timeout) {
            self.completePendingReply(
                with: .failure(SSHFailure.timeout("等待远端接受终端请求超时"))
            )
        }
        return promise.futureResult
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if event is ChannelSuccessEvent {
            completePendingReply(with: .success(()))
        } else if event is ChannelFailureEvent {
            completePendingReply(
                with: .failure(SSHFailure.shellUnavailable("远端拒绝了 PTY 或 Shell 请求"))
            )
        } else if let status = event as? SSHChannelRequestEvent.ExitStatus {
            continuation.yield(.exitStatus(status.exitStatus))
        }
        context.fireUserInboundEventTriggered(event)
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let channelData = unwrapInboundIn(data)
        guard case .byteBuffer(let buffer) = channelData.data else { return }
        switch channelData.type {
        case .channel, .stdErr:
            let bytes = Data(buffer.readableBytesView)
            if !bytes.isEmpty {
                continuation.yield(.output(bytes))
            }
        default:
            break
        }
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        finish(error: error)
    }

    func channelInactive(context: ChannelHandlerContext) {
        finish(error: nil)
        context.fireChannelInactive()
    }

    func handlerRemoved(context: ChannelHandlerContext) {
        finish(error: nil)
    }

    private func finish(error: Error?) {
        guard !finished else { return }
        finished = true
        completePendingReply(with: .failure(error ?? SSHFailure.disconnected))
        continuation.yield(.ended(error))
        continuation.finish()
    }

    private func completePendingReply(with result: Result<Void, Error>) {
        guard !pendingReplyCompleted, let pendingReply else { return }
        pendingReplyCompleted = true
        self.pendingReply = nil
        switch result {
        case .success:
            pendingReply.succeed(())
        case .failure(let error):
            pendingReply.fail(error)
        }
    }
}
