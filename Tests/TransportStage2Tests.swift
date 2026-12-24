@preconcurrency import Citadel
import Foundation
import NIOCore
import NIOPosix
import PORTIXSSH
@preconcurrency import NIOSSH

@main
struct TransportStage2Tests {
    @MainActor
    static func main() async throws {
        try testSSHStateMapping()
        try await testSSHAdapterRoundTripAndEventOrder()
        try await testSSHInputOrdering()
        try await testRapidConnectIsRejectedWithoutRequestMixup()
        try await testDisconnectWhileConnectingSettlesWithoutStaleEvents()
        try await testDisconnectWhenClosedTabReleasesAdapter()
        try await testAcceptedInputDrainsBeforeDisconnect()
        try await testSendImmediatelyAfterDisconnectIsRejected()
        try await testInterleavedDisconnectAndReconnect()
        try await testReconnectWaitsForSlowDisconnectCompletion()
        try await testReconnectTimeoutReportsErrorWithoutExtraConnection()
        try await testEventsDoNotLeakAcrossAdapterLifecycles()
        try await testMultipleTerminalSessionsAreIndependent()
        try testBluetoothIngestionPreservesEventOrder()
        print("PORTIX transport stage 2 tests passed.")
    }

    @MainActor
    private static func testSSHStateMapping() throws {
        let request = SSHConnectionRequest(
            host: "nas.test",
            port: 22,
            username: "admin",
            password: "secret",
            terminalSize: TerminalWindowSize(columns: 100, rows: 30),
            timeout: 5,
            hostKeyHandler: { _ in true }
        )

        guard case .connecting(.establishingConnection(let connecting)) =
                SSHTerminalTransportAdapter.mapState(
                    .connecting(host: "nas.test", port: 22),
                    request: request
                ) else {
            throw TestFailure("connecting 映射错误")
        }
        try expect(connecting.title.contains("nas.test:22"))

        guard case .connecting(.authenticating(let authenticating)) =
                SSHTerminalTransportAdapter.mapState(
                    .authenticating(host: "nas.test", port: 22),
                    request: request
                ) else {
            throw TestFailure("authenticating 映射错误")
        }
        try expect(authenticating.detail == "admin@nas.test:22")

        guard case .connecting(.openingShell) =
                SSHTerminalTransportAdapter.mapState(
                    .openingShell(host: "nas.test", port: 22),
                    request: request
                ) else {
            throw TestFailure("openingShell 映射错误")
        }

        guard case .connected(let info) = SSHTerminalTransportAdapter.mapState(
            .connected(
                host: "nas.test",
                port: 22,
                terminalSize: SSHTerminalSize(columns: 100, rows: 30)
            ),
            request: request
        ) else {
            throw TestFailure("connected 映射错误")
        }
        try expect(info.kind == .ssh)
        try expect(info.endpoint == "ssh://admin@nas.test:22")
        try expect(info.detail?.contains("100×30") == true)

        let mappedFailure = SSHTerminalTransportAdapter.mapFailure(
            SSHFailure.handshakeOrAuthentication("bad password")
        )
        try expect(mappedFailure.category == .authentication)
        try expect(mappedFailure.message.contains("认证失败"))

        let rejectedKey = SSHFailure.hostKeyRejected(SSHHostKey(
            algorithm: "ssh-ed25519",
            openSSHPublicKey: "ssh-ed25519 AAAA",
            sha256Fingerprint: "SHA256:test"
        ))
        try expect(SSHTerminalTransportAdapter.mapFailure(rejectedKey).category == .hostKey)
    }

    @MainActor
    private static func testSSHAdapterRoundTripAndEventOrder() async throws {
        let fixture = try await TestSSHServer.start()
        defer { Task { try? await fixture.server.close() } }

        let adapter = SSHTerminalTransportAdapter()
        let recorder = AdapterEventRecorder()
        adapter.eventHandler = { recorder.record($0) }

        var request = fixture.request(password: "correct-password")
        request.hostKeyHandler = { key in
            await MainActor.run {
                recorder.hostKeyInfo = key
            }
            return true
        }
        adapter.connect(to: .ssh(request))
        try await waitUntil("SSH 适配器未连接") {
            if case .connected = adapter.currentState { return true }
            return false
        }

        let stateEvents = recorder.stateEvents
        try expect(stateEvents.count >= 4)
        try expect(isEstablishing(stateEvents[0]))
        try expect(isAuthenticating(stateEvents[1]))
        try expect(isOpeningShell(stateEvents[2]))
        try expect(stateEvents[3].isConnected)
        try expect(recorder.hostKeyInfo?.algorithm == "ssh-ed25519")

        try expect(adapter.send(Data("hello ssh\r".utf8)))
        try await waitUntil("适配器未收到远端回显") {
            recorder.receivedText.contains("hello ssh\r")
        }
        try await waitUntil("适配器未发出 sent 事件") {
            recorder.sentEvents.contains(Data("hello ssh\r".utf8))
        }

        adapter.resize(columns: 132, rows: 43)
        try await waitUntil("远端未收到窗口尺寸") {
            await fixture.observation.windowSizes.contains(
                .init(columns: 132, rows: 43)
            )
        }

        adapter.disconnect()
        try await waitUntil("SSH 适配器未断开") {
            adapter.currentState == .disconnected
        }
        try await waitUntil("TerminalTransport 未收到断开事件") {
            recorder.stateEvents.last == .disconnected
        }
    }

    @MainActor
    private static func testDisconnectWhenClosedTabReleasesAdapter() async throws {
        let fixture = try await TestSSHServer.start()
        defer { Task { try? await fixture.server.close() } }

        let transport = SSHTransport()
        weak var releasedAdapter: SSHTerminalTransportAdapter?
        do {
            let adapter = SSHTerminalTransportAdapter(transport: transport)
            releasedAdapter = adapter
            let session = TerminalSession(title: "Closing", transport: adapter)
            session.connect(to: .ssh(fixture.request(password: "correct-password")))
            try await waitUntil("关闭标签测试连接失败") {
                session.transportState.isConnected
            }
            session.disconnect()
        }

        try await waitUntil("SSH 适配器未释放") {
            releasedAdapter == nil
        }
        try await waitUntil("关闭标签后底层 SSHTransport 未清理") {
            await transport.currentState == .disconnected
        }
    }

    @MainActor
    private static func testRapidConnectIsRejectedWithoutRequestMixup() async throws {
        let first = try await TestSSHServer.start()
        let second = try await TestSSHServer.start()
        defer {
            Task { try? await first.server.close() }
            Task { try? await second.server.close() }
        }

        let adapter = SSHTerminalTransportAdapter()
        let recorder = AdapterEventRecorder()
        adapter.eventHandler = { recorder.record($0) }

        let requestA = first.request(password: "correct-password", displayName: "A")
        let requestB = second.request(password: "correct-password", displayName: "B")
        adapter.connect(to: .ssh(requestA))
        adapter.connect(to: .ssh(requestB))

        try expect(recorder.errors.last?.category == .invalidConfiguration)
        try await waitUntil("首个 SSH 请求未完成连接") {
            adapter.currentState.isConnected
        }
        guard case .connected(let info) = adapter.currentState else {
            throw TestFailure("缺少 connected 状态")
        }
        try expect(info.endpoint == requestA.logIdentifier)
        try expect(info.endpoint != requestB.logIdentifier)

        try expect(adapter.send(Data("A-ONLY\r".utf8)))
        try await waitUntil("请求 A 未收到输入") {
            await first.observation.input == Data("A-ONLY\r".utf8)
        }
        try await Task.sleep(nanoseconds: 80_000_000)
        let secondInput = await second.observation.input
        try expect(secondInput.isEmpty, "被拒绝的请求 B 不应接收数据")

        adapter.disconnect()
        try await waitUntil("快速 connect 测试断开失败") {
            adapter.currentState == .disconnected
        }
    }

    @MainActor
    private static func testDisconnectWhileConnectingSettlesWithoutStaleEvents() async throws {
        let fixture = try await TestSSHServer.start()
        defer { Task { try? await fixture.server.close() } }

        let transport = SSHTransport()
        let adapter = SSHTerminalTransportAdapter(transport: transport)
        let recorder = AdapterEventRecorder()
        adapter.eventHandler = { recorder.record($0) }

        adapter.connect(to: .ssh(fixture.request(password: "correct-password")))
        adapter.disconnect()
        try expect(!adapter.send(Data("too-late\r".utf8)))

        try await waitUntil("握手期间断开未进入明确终态") {
            adapter.currentState == .disconnected
        }
        let settledStateCount = recorder.stateEvents.count
        let settledOutputCount = recorder.received.count
        let settledErrorCount = recorder.errors.count

        // Wait beyond the point where a stale handshake event could arrive.
        try await Task.sleep(nanoseconds: 500_000_000)
        try expect(recorder.stateEvents.count == settledStateCount)
        try expect(recorder.received.count == settledOutputCount)
        try expect(recorder.errors.count == settledErrorCount)
        try expect(adapter.currentState == .disconnected)
        let underlyingState = await transport.currentState
        try expect(underlyingState == .disconnected)
    }

    @MainActor
    private static func testAcceptedInputDrainsBeforeDisconnect() async throws {
        let fixture = try await TestSSHServer.start()
        defer { Task { try? await fixture.server.close() } }

        let adapter = SSHTerminalTransportAdapter()
        let recorder = AdapterEventRecorder()
        adapter.eventHandler = { recorder.record($0) }
        adapter.connect(to: .ssh(fixture.request(password: "correct-password")))
        try await waitUntil("排空测试连接失败") {
            adapter.currentState.isConnected
        }

        let chunks = [
            Data("ONE\r".utf8),
            Data("TWO\r".utf8),
            Data("THREE\r".utf8)
        ]
        for chunk in chunks {
            try expect(adapter.send(chunk))
        }
        adapter.disconnect()
        try expect(!adapter.send(Data("REJECTED\r".utf8)))

        try await waitUntil("排空测试断开失败") {
            adapter.currentState == .disconnected
        }
        try expect(recorder.sentEvents == chunks)
        let receivedByServer = await fixture.observation.input
        try expect(receivedByServer == chunks.reduce(into: Data()) { $0.append($1) })
        try expect(!String(decoding: receivedByServer, as: UTF8.self).contains("REJECTED"))
        try expect(Array(recorder.stateEvents.suffix(2)) == [.disconnecting, .disconnected])
    }

    @MainActor
    private static func testSendImmediatelyAfterDisconnectIsRejected() async throws {
        let fixture = try await TestSSHServer.start()
        defer { Task { try? await fixture.server.close() } }

        let adapter = SSHTerminalTransportAdapter()
        let recorder = AdapterEventRecorder()
        adapter.eventHandler = { recorder.record($0) }
        adapter.connect(to: .ssh(fixture.request(password: "correct-password")))
        try await waitUntil("断开拒绝测试连接失败") {
            adapter.currentState.isConnected
        }

        adapter.disconnect()
        adapter.disconnect()
        try expect(!adapter.send(Data("AFTER-DISCONNECT\r".utf8)))
        try expect(recorder.stateEvents.filter { $0 == .disconnecting }.count == 1)

        try await waitUntil("断开拒绝测试未完成") {
            adapter.currentState == .disconnected
        }
        try expect(recorder.stateEvents.filter { $0 == .disconnected }.count == 1)
        try expect(!recorder.sentEvents.contains(Data("AFTER-DISCONNECT\r".utf8)))
        let serverInput = await fixture.observation.input
        try expect(serverInput.isEmpty)
    }

    @MainActor
    private static func testInterleavedDisconnectAndReconnect() async throws {
        let fixture = try await TestSSHServer.start()
        defer { Task { try? await fixture.server.close() } }

        let adapter = SSHTerminalTransportAdapter()
        let recorder = AdapterEventRecorder()
        adapter.eventHandler = { recorder.record($0) }
        let request = fixture.request(password: "correct-password")
        adapter.connect(to: .ssh(request))
        try await waitUntil("交错测试首次连接失败") {
            adapter.currentState.isConnected
        }
        try await waitUntil("首个 Shell 未启动") {
            await fixture.observation.shellStarts == 1
        }

        // Explicit reconnect while connected: actual disconnect completion
        // must drive the second connection.
        adapter.reconnect()
        adapter.reconnect()
        try await waitUntil("connected 状态下的重连未完成") {
            recorder.connectedCount == 2 && adapter.currentState.isConnected
        }
        let startsAfterReconnect = await fixture.observation.shellStarts
        try expect(startsAfterReconnect == 2)

        // Explicit disconnect followed immediately by reconnect: last intent
        // wins and no fixed-delay retry is needed.
        adapter.disconnect()
        adapter.reconnect()
        try await waitUntil("断开后立即重连未完成") {
            recorder.connectedCount == 3 && adapter.currentState.isConnected
        }
        let startsAfterDisconnectReconnect = await fixture.observation.shellStarts
        try expect(startsAfterDisconnectReconnect == 3)

        // Reconnect followed immediately by explicit disconnect: disconnect wins.
        adapter.reconnect()
        adapter.disconnect()
        try await waitUntil("最终显式断开未完成") {
            adapter.currentState == .disconnected
        }
        try await Task.sleep(nanoseconds: 450_000_000)
        let finalStarts = await fixture.observation.shellStarts
        try expect(finalStarts == 3, "取消的重连不应建立额外连接")
        try expect(adapter.currentState == .disconnected)
    }

    @MainActor
    private static func testReconnectWaitsForSlowDisconnectCompletion() async throws {
        let fixture = try await TestSSHServer.start()
        defer { Task { try? await fixture.server.close() } }

        let gate = DisconnectDelayGate(delayNanoseconds: 650_000_000)
        let adapter = SSHTerminalTransportAdapter(
            beforeDisconnect: {
                await gate.run()
            }
        )
        let recorder = AdapterEventRecorder()
        adapter.eventHandler = { recorder.record($0) }
        adapter.connect(to: .ssh(fixture.request(password: "correct-password")))
        try await waitUntil("慢断开测试连接失败") {
            adapter.currentState.isConnected
        }

        adapter.reconnect()
        try await waitUntil("断开延迟未开始") {
            await gate.hasStarted
        }
        try await Task.sleep(nanoseconds: 450_000_000)
        let finishedBeforeDisconnectCompleted = await gate.hasFinished
        try expect(!finishedBeforeDisconnectCompleted)
        try expect(adapter.currentState == .disconnecting)
        try expect(recorder.connectedCount == 1, "真实断开完成前不得发起重连")

        try await waitUntil("慢断开完成后未重连") {
            recorder.connectedCount == 2 && adapter.currentState.isConnected
        }
        let finished = await gate.hasFinished
        try expect(finished)
        try expect(recorder.stateEvents.contains(.disconnecting))
        try expect(recorder.stateEvents.contains(.disconnected))
    }

    @MainActor
    private static func testReconnectTimeoutReportsErrorWithoutExtraConnection() async throws {
        let fixture = try await TestSSHServer.start()
        defer { Task { try? await fixture.server.close() } }

        let gate = DisconnectDelayGate(delayNanoseconds: 1_800_000_000)
        let adapter = SSHTerminalTransportAdapter(
            beforeDisconnect: {
                await gate.run()
            }
        )
        let recorder = AdapterEventRecorder()
        adapter.eventHandler = { recorder.record($0) }
        var request = fixture.request(password: "correct-password")
        request.timeout = 1.2
        adapter.connect(to: .ssh(request))
        try await waitUntil("超时测试连接失败", timeout: 5) {
            adapter.currentState.isConnected
        }

        adapter.reconnect()
        try await waitUntil("重连等待超时未返回明确错误", timeout: 3) {
            recorder.errors.contains { $0.category == .timeout }
        }
        try expect(recorder.connectedCount == 1)

        try await waitUntil("超时后底层断开未完成", timeout: 4) {
            adapter.currentState == .disconnected
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        try expect(recorder.connectedCount == 1, "重连超时后不得静默建立额外连接")
        try expect(adapter.currentState == .disconnected)
    }

    @MainActor
    private static func testEventsDoNotLeakAcrossAdapterLifecycles() async throws {
        let first = try await TestSSHServer.start()
        let second = try await TestSSHServer.start()
        defer {
            Task { try? await first.server.close() }
            Task { try? await second.server.close() }
        }

        let adapter = SSHTerminalTransportAdapter()
        let recorder = AdapterEventRecorder()
        adapter.eventHandler = { recorder.record($0) }

        let requestA = first.request(password: "correct-password", displayName: "A")
        adapter.connect(to: .ssh(requestA))
        try await waitUntil("跨生命周期 A 未连接") {
            adapter.currentState.isConnected
        }
        try expect(adapter.send(Data("ALPHA-EVENT\r".utf8)))
        try await waitUntil("A 事件未接收") {
            recorder.receivedText.contains("ALPHA-EVENT")
        }
        adapter.disconnect()
        try await waitUntil("A 未断开") {
            adapter.currentState == .disconnected
        }
        let boundary = recorder.timeline.count

        let requestB = second.request(password: "correct-password", displayName: "B")
        adapter.connect(to: .ssh(requestB))
        try await waitUntil("跨生命周期 B 未连接") {
            adapter.currentState.isConnected
        }
        try expect(adapter.send(Data("BETA-EVENT\r".utf8)))
        try await waitUntil("B 事件未接收") {
            recorder.receivedText.contains("BETA-EVENT")
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        let secondLifecycleTimeline = recorder.timeline.dropFirst(boundary)
        try expect(!secondLifecycleTimeline.contains(where: { $0.contains("ALPHA-EVENT") }))
        try expect(secondLifecycleTimeline.contains(where: { $0.contains("BETA-EVENT") }))
        let firstInput = await first.observation.input
        let secondInput = await second.observation.input
        try expect(String(decoding: firstInput, as: UTF8.self).contains("ALPHA-EVENT"))
        try expect(!String(decoding: firstInput, as: UTF8.self).contains("BETA-EVENT"))
        try expect(String(decoding: secondInput, as: UTF8.self).contains("BETA-EVENT"))
        try expect(!String(decoding: secondInput, as: UTF8.self).contains("ALPHA-EVENT"))

        adapter.disconnect()
        try await waitUntil("跨生命周期 B 未断开") {
            adapter.currentState == .disconnected
        }
    }

    @MainActor
    private static func testSSHInputOrdering() async throws {
        let fixture = try await TestSSHServer.start()
        defer { Task { try? await fixture.server.close() } }

        let adapter = SSHTerminalTransportAdapter()
        let recorder = AdapterEventRecorder()
        adapter.eventHandler = { recorder.record($0) }
        adapter.connect(to: .ssh(fixture.request(password: "correct-password")))
        try await waitUntil("输入顺序测试连接失败") {
            adapter.currentState.isConnected
        }

        let chunks = ["A", "B", "C", "1", "2", "3", "\r", "Z"]
        for chunk in chunks {
            try expect(adapter.send(Data(chunk.utf8)))
        }

        let expected = chunks.joined()
        try await waitUntil("远端回显顺序不正确: \(recorder.receivedText)") {
            recorder.receivedText.contains(expected)
        }
        try await waitUntil("sent 事件数量不足") {
            recorder.sentEvents.count == chunks.count
        }
        try expect(recorder.sentEvents == chunks.map { Data($0.utf8) })

        adapter.disconnect()
        try await waitUntil("输入顺序测试断开失败") {
            adapter.currentState == .disconnected
        }
    }

    @MainActor
    private static func testBluetoothIngestionPreservesEventOrder() throws {
        let adapter = BluetoothTerminalTransportAdapter()
        let recorder = AdapterEventRecorder()
        adapter.eventHandler = { recorder.record($0) }
        let now = Date()

        // RFCOMM data callbacks can arrive before the main-queued connected
        // notification. The adapter must buffer until connected is published.
        adapter.ingest(.received(Data("A".utf8), now))
        adapter.ingest(.received(Data("B".utf8), now))
        try expect(recorder.received.isEmpty)

        adapter.ingest(.stateChanged(.connected(
            channelID: 1,
            mtu: 512,
            compatibilityFallback: false
        )))
        adapter.ingest(.received(Data("C".utf8), now))
        adapter.ingest(.sent(Data("X".utf8), now))
        adapter.ingest(.sent(Data("Y".utf8), now))
        adapter.ingest(.received(Data("D".utf8), now))

        try expect(recorder.orderedPayloads == [
            "state:connected",
            "rx:A",
            "rx:B",
            "rx:C",
            "tx:X",
            "tx:Y",
            "rx:D"
        ])
    }

    @MainActor
    private static func testMultipleTerminalSessionsAreIndependent() async throws {
        let fixture = try await TestSSHServer.start()
        defer { Task { try? await fixture.server.close() } }

        let alphaAdapter = SSHTerminalTransportAdapter()
        let betaAdapter = SSHTerminalTransportAdapter()
        let alpha = TerminalSession(title: "Alpha", transport: alphaAdapter)
        let beta = TerminalSession(title: "Beta", transport: betaAdapter)

        alpha.connect(to: .ssh(fixture.request(
            password: "correct-password",
            displayName: "Alpha"
        )))
        beta.connect(to: .ssh(fixture.request(
            password: "correct-password",
            displayName: "Beta"
        )))

        try await waitUntil("两个 TerminalSession 未同时连接") {
            alpha.transportState.isConnected && beta.transportState.isConnected
        }
        try expect(alpha.id != beta.id)
        try expect(alpha.inputConfiguration == .ssh)
        try expect(alphaAdapter !== betaAdapter)

        try expect(alpha.sendTerminalInput(Data("ALPHA-ONLY\r".utf8)))
        try expect(beta.sendTerminalInput(Data("BETA-ONLY\r".utf8)))
        try await waitUntil("Alpha 会话未收到独立输出") {
            alpha.terminal.screenText.contains("ALPHA-ONLY")
        }
        try await waitUntil("Beta 会话未收到独立输出") {
            beta.terminal.screenText.contains("BETA-ONLY")
        }
        try expect(!alpha.terminal.screenText.contains("BETA-ONLY"))
        try expect(!beta.terminal.screenText.contains("ALPHA-ONLY"))
        try expect(alpha.rxBytes > 0 && alpha.txBytes > 0)
        try expect(beta.rxBytes > 0 && beta.txBytes > 0)

        alpha.disconnect()
        try await waitUntil("Alpha 断开失败") {
            alpha.transportState == .disconnected
        }
        try expect(beta.transportState.isConnected)
        try expect(beta.sendTerminalInput(Data("BETA-AFTER\r".utf8)))
        try await waitUntil("Alpha 断开影响了 Beta") {
            beta.terminal.screenText.contains("BETA-AFTER")
        }

        beta.disconnect()
        try await waitUntil("Beta 断开失败") {
            beta.transportState == .disconnected
        }
    }

    private static func isEstablishing(_ state: TerminalConnectionState) -> Bool {
        if case .connecting(.establishingConnection) = state { return true }
        return false
    }

    private static func isAuthenticating(_ state: TerminalConnectionState) -> Bool {
        if case .connecting(.authenticating) = state { return true }
        return false
    }

    private static func isOpeningShell(_ state: TerminalConnectionState) -> Bool {
        if case .connecting(.openingShell) = state { return true }
        return false
    }

    @MainActor
    private static func waitUntil(
        _ message: String,
        timeout: TimeInterval = 8,
        condition: @escaping @MainActor () async -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !(await condition()) {
            if Date() >= deadline {
                throw TestFailure(message)
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

private struct TestFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

private func expect(
    _ condition: @autoclosure () -> Bool,
    _ message: @autoclosure () -> String = "测试断言失败"
) throws {
    guard condition() else {
        throw TestFailure(message())
    }
}

@MainActor
private final class AdapterEventRecorder {
    private(set) var stateEvents: [TerminalConnectionState] = []
    private(set) var sentEvents: [Data] = []
    private(set) var errors: [TerminalTransportFailure] = []
    private(set) var received = Data()
    private(set) var timeline: [String] = []
    private(set) var orderedPayloads: [String] = []
    var hostKeyInfo: TerminalHostKeyInfo?

    var receivedText: String {
        String(decoding: received, as: UTF8.self)
    }

    var connectedCount: Int {
        stateEvents.filter(\.isConnected).count
    }

    func record(_ event: TerminalTransportEvent) {
        switch event {
        case .stateChanged(let state):
            stateEvents.append(state)
            timeline.append("state:\(state)")
            if state.isConnected {
                orderedPayloads.append("state:connected")
            }
        case .received(let data, _):
            received.append(data)
            let text = String(decoding: data, as: UTF8.self)
            timeline.append("rx:\(text)")
            orderedPayloads.append("rx:\(text)")
        case .sent(let data, _):
            sentEvents.append(data)
            let text = String(decoding: data, as: UTF8.self)
            timeline.append("tx:\(text)")
            orderedPayloads.append("tx:\(text)")
        case .error(let failure):
            errors.append(failure)
            timeline.append("error:\(failure.category)")
        case .exited:
            break
        }
    }
}

private actor DisconnectDelayGate {
    private let delayNanoseconds: UInt64
    private(set) var hasStarted = false
    private(set) var hasFinished = false

    init(delayNanoseconds: UInt64) {
        self.delayNanoseconds = delayNanoseconds
    }

    func run() async {
        hasStarted = true
        try? await Task.sleep(nanoseconds: delayNanoseconds)
        hasFinished = true
    }
}

private struct TestPasswordAuthenticationDelegate: NIOSSHServerUserAuthenticationDelegate, Sendable {
    let username: String
    let password: String
    var supportedAuthenticationMethods: NIOSSHAvailableUserAuthenticationMethods {
        [.password]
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

private actor ShellObservation {
    private(set) var windowSizes: [TerminalWindowSize] = []
    private(set) var input = Data()
    private(set) var shellStarts = 0

    func recordWindow(_ size: TerminalWindowSize) {
        windowSizes.append(size)
    }

    func recordInput(_ data: Data) {
        input.append(data)
    }

    func recordShellStart() {
        shellStarts += 1
    }
}

private struct TestEchoShell: ShellDelegate {
    let observation: ShellObservation

    func startShell(
        inbound: AsyncStream<ShellClientEvent>,
        outbound: ShellOutboundWriter,
        context: SSHShellContext
    ) async throws {
        await observation.recordShellStart()
        outbound.write("READY\r\n")

        let windowTask = Task {
            for await window in context.windowSize {
                await observation.recordWindow(TerminalWindowSize(
                    columns: window.columns,
                    rows: window.rows
                ))
            }
        }
        defer { windowTask.cancel() }

        for await event in inbound {
            guard case .stdin(let buffer) = event else { continue }
            let data = Data(buffer.readableBytesView)
            await observation.recordInput(data)
            outbound.write(Array(data))
        }
    }
}

private struct TestSSHServer {
    let server: SSHServer
    let port: Int
    let observation: ShellObservation

    static func start() async throws -> TestSSHServer {
        var lastError: Error?
        for _ in 0..<8 {
            let port = Int.random(in: 30_000...50_000)
            let observation = ShellObservation()
            do {
                let server = try await SSHServer.host(
                    host: "127.0.0.1",
                    port: port,
                    hostKeys: [NIOSSHPrivateKey(ed25519Key: .init())],
                    authenticationDelegate: TestPasswordAuthenticationDelegate(
                        username: "netadmin",
                        password: "correct-password"
                    ),
                    group: MultiThreadedEventLoopGroup.singleton
                )
                server.enableShell(withDelegate: TestEchoShell(observation: observation))
                return TestSSHServer(server: server, port: port, observation: observation)
            } catch {
                lastError = error
            }
        }
        throw lastError ?? TestFailure("无法启动本地 SSH 测试服务")
    }

    func request(password: String, displayName: String? = nil) -> SSHConnectionRequest {
        SSHConnectionRequest(
            displayName: displayName,
            host: "127.0.0.1",
            port: port,
            username: "netadmin",
            password: password,
            terminalSize: TerminalWindowSize(columns: 120, rows: 40),
            timeout: 5,
            hostKeyHandler: { _ in true }
        )
    }
}
