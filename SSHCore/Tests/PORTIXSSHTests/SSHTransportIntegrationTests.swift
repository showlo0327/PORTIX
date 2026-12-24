@testable import Citadel
import Foundation
import NIOCore
import NIOPosix
import NIOSSH
import XCTest
@testable import PORTIXSSH

final class SSHTransportIntegrationTests: XCTestCase {
    func testPasswordLoginAndPTYShellRoundTrip() async throws {
        let server = try await makeServer(password: "correct-password")
        defer { Task { try? await server.close() } }

        let recorder = EventRecorder()
        let transport = SSHTransport()
        await transport.setEventHandler { recorder.record($0) }
        let configuration = SSHConnectionConfiguration(
            host: "127.0.0.1",
            port: try endpointPort(server),
            username: "netadmin",
            timeout: 8
        )

        try await transport.connect(
            to: configuration,
            password: "correct-password",
            hostKeyHandler: { key in
                XCTAssertEqual(key.algorithm, "ssh-ed25519")
                XCTAssertTrue(key.sha256Fingerprint.hasPrefix("SHA256:"))
                return true
            }
        )

        XCTAssertTrue(
            recorder.wait(until: { $0.containsConnected }, timeout: 8),
            "SSH 客户端未进入已连接状态：\(recorder.snapshot())"
        )

        try await transport.send(Data("show version\r".utf8))
        XCTAssertTrue(
            recorder.wait(
                until: { $0.outputText.contains("ECHO:show version") },
                timeout: 5
            ),
            "未收到交互式 Shell 回显：\(recorder.outputText)"
        )

        try await transport.resize(to: SSHTerminalSize(columns: 132, rows: 43))
        await transport.disconnect()
        let finalState = await transport.currentState
        XCTAssertEqual(finalState, .disconnected)
        XCTAssertTrue(recorder.sentBytes > 0)
    }

    func testIncorrectPasswordFailsWithoutConnecting() async throws {
        let server = try await makeServer(password: "correct-password")
        defer { Task { try? await server.close() } }

        let recorder = EventRecorder()
        let transport = SSHTransport()
        await transport.setEventHandler { recorder.record($0) }

        try await transport.connect(
            to: SSHConnectionConfiguration(
                host: "127.0.0.1",
                port: try endpointPort(server),
                username: "netadmin",
                timeout: 5
            ),
            password: "wrong-password",
            hostKeyHandler: { _ in true }
        )

        XCTAssertTrue(
            recorder.wait(until: { $0.containsFailure }, timeout: 8),
            "错误密码应进入 failed 状态：\(recorder.snapshot())"
        )
        XCTAssertFalse(recorder.containsConnected)
    }

    func testRejectedHostKeyFailsBeforeAuthentication() async throws {
        let server = try await makeServer(password: "correct-password")
        defer { Task { try? await server.close() } }

        let recorder = EventRecorder()
        let transport = SSHTransport()
        await transport.setEventHandler { recorder.record($0) }

        try await transport.connect(
            to: SSHConnectionConfiguration(
                host: "127.0.0.1",
                port: try endpointPort(server),
                username: "netadmin",
                timeout: 5
            ),
            password: "correct-password",
            hostKeyHandler: { _ in false }
        )

        XCTAssertTrue(
            recorder.wait(until: { $0.containsHostKeyRejection }, timeout: 8),
            "拒绝主机密钥后应明确失败：\(recorder.snapshot())"
        )
        XCTAssertFalse(recorder.containsConnected)
    }

    private func makeServer(password: String) async throws -> SSHServer {
        let server = try await SSHServer.host(
            host: "127.0.0.1",
            port: 0,
            hostKeys: [NIOSSHPrivateKey(ed25519Key: .init())],
            authenticationDelegate: PasswordAuthenticationDelegate(
                username: "netadmin",
                password: password
            ),
            group: MultiThreadedEventLoopGroup.singleton
        )
        server.enableShell(withDelegate: EchoShell())
        return server
    }

    private func endpointPort(_ server: SSHServer) throws -> Int {
        let port = try XCTUnwrap(server.channel.localAddress?.port)
        XCTAssertGreaterThan(port, 0)
        return port
    }
}

private final class PasswordAuthenticationDelegate: NIOSSHServerUserAuthenticationDelegate, @unchecked Sendable {
    let supportedAuthenticationMethods: NIOSSHAvailableUserAuthenticationMethods = [.password]
    private let username: String
    private let password: String

    init(username: String, password: String) {
        self.username = username
        self.password = password
    }

    func requestReceived(
        request: NIOSSHUserAuthenticationRequest,
        responsePromise: EventLoopPromise<NIOSSHUserAuthenticationOutcome>
    ) {
        guard request.username == username,
              case .password(let credentials) = request.request,
              credentials.password == password else {
            responsePromise.succeed(.failure)
            return
        }
        responsePromise.succeed(.success)
    }
}

private struct EchoShell: ShellDelegate {
    func startShell(
        inbound: AsyncStream<ShellClientEvent>,
        outbound: ShellOutboundWriter,
        context: SSHShellContext
    ) async throws {
        outbound.write("PORTIX-READY\r\n")
        for await event in inbound {
            guard case .stdin(let buffer) = event else { continue }
            let text = String(decoding: Data(buffer.readableBytesView), as: UTF8.self)
            outbound.write("ECHO:" + text)
            outbound.write("\r\n")
        }
    }
}

private final class EventRecorder: @unchecked Sendable {
    private let stateLock = NSRecursiveLock()
    private let condition = NSCondition()
    private var events: [SSHTransportEvent] = []
    private var output = Data()
    private var sentCount = 0

    var outputText: String {
        stateLock.lock()
        defer { stateLock.unlock() }
        return String(decoding: output, as: UTF8.self)
    }

    var sentBytes: Int {
        stateLock.lock()
        defer { stateLock.unlock() }
        return sentCount
    }

    var containsConnected: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return events.contains {
            if case .stateChanged(.connected) = $0 { return true }
            return false
        }
    }

    var containsFailure: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return events.contains {
            if case .stateChanged(.failed) = $0 { return true }
            return false
        }
    }

    var containsHostKeyRejection: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return events.contains {
            guard case .stateChanged(.failed(.hostKeyRejected)) = $0 else { return false }
            return true
        }
    }

    func record(_ event: SSHTransportEvent) {
        stateLock.lock()
        events.append(event)
        switch event {
        case .received(let data, _):
            output.append(data)
        case .sent(let data, _):
            sentCount += data.count
        case .stateChanged:
            break
        }
        stateLock.unlock()
        condition.broadcast()
    }

    func wait(
        until predicate: (EventRecorder) -> Bool,
        timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            stateLock.lock()
            let satisfied = predicate(self)
            stateLock.unlock()
            if satisfied { return true }

            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { return false }

            condition.lock()
            _ = condition.wait(until: Date().addingTimeInterval(min(0.05, remaining)))
            condition.unlock()
        }
    }

    func snapshot() -> String {
        stateLock.lock()
        defer { stateLock.unlock() }
        return String(describing: events)
    }
}
