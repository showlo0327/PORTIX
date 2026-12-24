import Darwin
import Foundation
import PORTIXSSH

@main
struct SSHProbe {
    private static let usage = """
    用法:
      portix-ssh-probe <主机> <端口> <用户名> [命令]
      portix-ssh-probe --interactive <主机> <端口> <用户名> [初始命令]

    密码从 PORTIX_SSH_PASSWORD 读取；未设置时在终端中隐藏输入。
    交互模式使用 Ctrl+] 退出 Probe；Ctrl+C 和 Ctrl+D 会发送给远端。
    """

    static func main() async {
        let output = ProbeOutputWriter()
        let parsed: ProbeArguments
        do {
            parsed = try ProbeArguments.parse(CommandLine.arguments)
        } catch {
            output.writeDiagnostic("\(error.localizedDescription)\n\(usage)\n")
            exit(64)
        }

        let password = passwordFromEnvironmentOrTerminal()
        let exitCode: Int32
        if parsed.interactive {
            exitCode = await runInteractive(parsed, password: password, output: output)
        } else {
            exitCode = await runLegacyOneShot(parsed, password: password, output: output)
        }
        fflush(nil)
        exit(exitCode)
    }

    /// The original command-line probe behavior is preserved: send at most one
    /// command, wait 1.5 seconds for output, then disconnect.
    private static func runLegacyOneShot(
        _ arguments: ProbeArguments,
        password: String,
        output: ProbeOutputWriter
    ) async -> Int32 {
        let recorder = ProbeEventRecorder(output: output)
        let transport = SSHTransport()
        await transport.setEventHandler { event in
            recorder.record(event)
        }

        do {
            try await transport.connect(
                to: SSHConnectionConfiguration(
                    host: arguments.host,
                    port: arguments.port,
                    username: arguments.username,
                    timeout: 20
                ),
                password: password,
                hostKeyHandler: hostKeyHandler(output: output)
            )

            guard recorder.wait(until: { $0.terminalState != nil }, timeout: 25) else {
                output.writeDiagnostic("等待 SSH 连接结果超时。\n")
                await transport.disconnect()
                return 2
            }

            if case .failed(let failure) = recorder.terminalState {
                output.writeDiagnostic("失败: \(failure.localizedDescription)\n")
                await transport.disconnect()
                return 1
            }

            if let command = arguments.command {
                try await transport.send(Data((command + "\r").utf8))
                _ = recorder.wait(until: { _ in false }, timeout: 1.5)
            }

            await transport.disconnect()
            if case .disconnected = await transport.currentState {
                output.writeDiagnostic("\nSSH 状态: 已断开\n")
            }
            return 0
        } catch {
            output.writeDiagnostic("失败: \(error.localizedDescription)\n")
            await transport.disconnect()
            return 1
        }
    }

    private static func runInteractive(
        _ arguments: ProbeArguments,
        password: String,
        output: ProbeOutputWriter
    ) async -> Int32 {
        let (controlStream, controlContinuation) = AsyncStream<ProbeControlEvent>.makeStream()
        let activity = ProbeActivityFlag()
        let outputGate = output
        let transport = SSHTransport()

        await transport.setEventHandler { event in
            switch event {
            case .stateChanged(let state):
                // Status lines must not interrupt a full-screen remote program.
                if !activity.isRawTerminalActive {
                    outputGate.writeDiagnostic("SSH 状态: \(state)\n")
                }
                controlContinuation.yield(.state(state))
            case .received(let data, _):
                outputGate.writeRemote(data)
            case .sent:
                break
            }
        }

        let controlQueue = DispatchQueue(
            label: "com.portix.ssh-probe.control",
            qos: .userInteractive
        )
        let terminationMonitor = TerminationSignalMonitor(
            queue: controlQueue,
            continuation: controlContinuation
        )
        let connectionTimeoutTask = Task {
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            if !Task.isCancelled {
                controlContinuation.yield(.connectTimeout)
            }
        }

        var exitCode: Int32 = 0
        var finalDiagnostic: String?
        var connected = false
        var iterator = controlStream.makeAsyncIterator()
        var terminalMode: StdinTerminalMode?
        var inputReader: LocalInputReader?
        var inputContinuation: AsyncStream<LocalInputEvent>.Continuation?
        var inputTask: Task<Void, Never>?
        var windowMonitor: WindowChangeMonitor?

        do {
            try await transport.connect(
                to: SSHConnectionConfiguration(
                    host: arguments.host,
                    port: arguments.port,
                    username: arguments.username,
                    terminalSize: ProbeTerminal.currentSize() ?? SSHTerminalSize(),
                    timeout: 20
                ),
                password: password,
                hostKeyHandler: hostKeyHandler(output: output)
            )
        } catch {
            finalDiagnostic = "失败: \(error.localizedDescription)"
            exitCode = 1
        }

        while connected == false && exitCode == 0 {
            guard let event = await iterator.next() else {
                finalDiagnostic = "SSH 状态事件流意外结束。"
                exitCode = 1
                break
            }
            switch event {
            case .state(.connected):
                connected = true
            case .state(.failed(let failure)):
                finalDiagnostic = "失败: \(failure.localizedDescription)"
                exitCode = 1
            case .state(.disconnected):
                finalDiagnostic = "SSH 在进入交互模式前断开。"
                exitCode = 1
            case .connectTimeout:
                finalDiagnostic = "等待 SSH 连接结果超时。"
                exitCode = 2
            case .terminateSignal(let signalNumber):
                finalDiagnostic = "收到终止信号 \(signalNumber)，正在清理 SSH 会话。"
                exitCode = 128 + signalNumber
            case .localEscape, .inputClosed, .inputFailure, .windowChanged, .state:
                break
            }
        }
        connectionTimeoutTask.cancel()

        if connected && exitCode == 0 {
            do {
                let mode = try StdinTerminalMode()
                try mode.enterRaw()
                terminalMode = mode
                activity.setRawTerminalActive(true)

                if let command = arguments.command {
                    try await transport.send(Data((command + "\r").utf8))
                }

                windowMonitor = WindowChangeMonitor(
                    queue: controlQueue,
                    continuation: controlContinuation
                )
                if let size = ProbeTerminal.currentSize() {
                    controlContinuation.yield(.windowChanged(size))
                }

                let (inputStream, continuation) = AsyncStream<LocalInputEvent>.makeStream()
                inputContinuation = continuation
                let reader = LocalInputReader { event in
                    continuation.yield(event)
                }
                inputReader = reader
                reader.start()

                inputTask = Task {
                    for await input in inputStream {
                        if Task.isCancelled {
                            return
                        }
                        switch input {
                        case .data(let data):
                            if let escapeIndex = data.firstIndex(of: 0x1D) {
                                let prefix = Data(data[..<escapeIndex])
                                if !prefix.isEmpty {
                                    do {
                                        try await transport.send(prefix)
                                    } catch {
                                        controlContinuation.yield(
                                            .inputFailure(error.localizedDescription)
                                        )
                                        return
                                    }
                                }
                                controlContinuation.yield(.localEscape)
                                return
                            }
                            if !data.isEmpty {
                                do {
                                    try await transport.send(data)
                                } catch {
                                    controlContinuation.yield(
                                        .inputFailure(error.localizedDescription)
                                    )
                                    return
                                }
                            }
                        case .ended:
                            controlContinuation.yield(.inputClosed)
                            return
                        case .failed(let message):
                            controlContinuation.yield(.inputFailure(message))
                            return
                        }
                    }
                }

                sessionLoop: while exitCode == 0 {
                    guard let event = await iterator.next() else {
                        finalDiagnostic = "SSH 控制事件流意外结束。"
                        exitCode = 1
                        break sessionLoop
                    }
                    switch event {
                    case .windowChanged(let size):
                        do {
                            try await transport.resize(to: size)
                        } catch {
                            finalDiagnostic = "同步终端窗口尺寸失败: \(error.localizedDescription)"
                            exitCode = 1
                            break sessionLoop
                        }
                    case .localEscape:
                        finalDiagnostic = "收到 Ctrl+]，正在退出 Probe。"
                        exitCode = 0
                        break sessionLoop
                    case .inputClosed:
                        finalDiagnostic = "本地标准输入已关闭，正在退出 Probe。"
                        exitCode = 0
                        break sessionLoop
                    case .inputFailure(let message):
                        finalDiagnostic = "发送本地输入失败: \(message)"
                        exitCode = 1
                        break sessionLoop
                    case .terminateSignal(let signalNumber):
                        finalDiagnostic = "收到终止信号 \(signalNumber)，正在清理 SSH 会话。"
                        exitCode = 128 + signalNumber
                        break sessionLoop
                    case .state(.disconnected):
                        finalDiagnostic = "SSH 远端 Shell 已退出。"
                        exitCode = 0
                        break sessionLoop
                    case .state(.failed(let failure)):
                        finalDiagnostic = "SSH 连接异常: \(failure.localizedDescription)"
                        exitCode = 1
                        break sessionLoop
                    case .connectTimeout, .state:
                        break
                    }
                }
            } catch {
                finalDiagnostic = "交互模式错误: \(error.localizedDescription)"
                exitCode = 1
            }
        }

        connectionTimeoutTask.cancel()
        inputReader?.stopAndWait()
        inputContinuation?.finish()
        inputTask?.cancel()
        windowMonitor?.stop()

        let terminalRestored = terminalMode?.restore() ?? true
        activity.setRawTerminalActive(false)
        terminationMonitor.stop()

        await transport.disconnect()
        if let inputTask {
            await inputTask.value
        }

        if let finalDiagnostic {
            output.writeDiagnostic(finalDiagnostic + "\n")
        }
        if !terminalRestored {
            output.writeDiagnostic("警告: 无法恢复本地终端原始设置。\n")
            return 1
        }
        return exitCode
    }

    private static func hostKeyHandler(output: ProbeOutputWriter) -> SSHHostKeyHandler {
        { key in
            output.writeDiagnostic("主机密钥: \(key.algorithm) \(key.sha256Fingerprint)\n")
            if let expected = ProcessInfo.processInfo.environment["PORTIX_SSH_EXPECTED_HOST_KEY"],
               !expected.isEmpty {
                let accepted = expected == key.sha256Fingerprint
                    || expected == key.openSSHPublicKey
                if !accepted {
                    output.writeDiagnostic("主机密钥与 PORTIX_SSH_EXPECTED_HOST_KEY 不匹配。\n")
                }
                return accepted
            }
            if ProcessInfo.processInfo.environment["PORTIX_SSH_TRUST_NEW_HOST_KEY"] == "1" {
                return true
            }
            output.writeDiagnostic(
                "未信任该主机密钥。请将上面的 SHA256 指纹写入 PORTIX_SSH_EXPECTED_HOST_KEY；"
                    + "仅首次诊断时可显式设置 PORTIX_SSH_TRUST_NEW_HOST_KEY=1。\n"
            )
            return false
        }
    }

    private static func passwordFromEnvironmentOrTerminal() -> String {
        if let value = ProcessInfo.processInfo.environment["PORTIX_SSH_PASSWORD"] {
            return value
        }
        guard let pointer = getpass("SSH 密码: ") else {
            return ""
        }
        return String(cString: pointer)
    }
}

private struct ProbeArguments {
    let host: String
    let port: Int
    let username: String
    let command: String?
    let interactive: Bool

    static func parse(_ rawArguments: [String]) throws -> ProbeArguments {
        var interactive = false
        var positional: [String] = []
        for argument in rawArguments.dropFirst() {
            if argument == "--interactive" {
                interactive = true
            } else {
                positional.append(argument)
            }
        }

        guard positional.count == 3 || positional.count == 4,
              let port = Int(positional[1]),
              (1...65_535).contains(port) else {
            throw ProbeInputError.invalidArguments
        }

        return ProbeArguments(
            host: positional[0],
            port: port,
            username: positional[2],
            command: positional.count == 4 ? positional[3] : nil,
            interactive: interactive
        )
    }
}

private enum ProbeInputError: LocalizedError {
    case invalidArguments

    var errorDescription: String? {
        "无效的命令行参数。"
    }
}

private enum ProbeRuntimeError: LocalizedError {
    case terminal(String)

    var errorDescription: String? {
        switch self {
        case .terminal(let message):
            return message
        }
    }
}

private enum LocalInputEvent: Sendable {
    case data(Data)
    case ended
    case failed(String)
}

private enum ProbeControlEvent: Sendable {
    case state(SSHConnectionState)
    case terminateSignal(Int32)
    case connectTimeout
    case localEscape
    case inputClosed
    case inputFailure(String)
    case windowChanged(SSHTerminalSize)
}

/// Serializes all reads and writes to the local terminal.
private final class ProbeOutputWriter: @unchecked Sendable {
    private let queue = DispatchQueue(
        label: "com.portix.ssh-probe.output",
        qos: .userInteractive
    )

    func writeRemote(_ data: Data) {
        guard !data.isEmpty else { return }
        queue.sync {
            Self.writeAll(fileDescriptor: STDOUT_FILENO, data: data)
        }
    }

    func writeDiagnostic(_ string: String) {
        guard !string.isEmpty else { return }
        let data = Data(string.utf8)
        queue.sync {
            Self.writeAll(fileDescriptor: STDERR_FILENO, data: data)
        }
    }

    private static func writeAll(fileDescriptor: Int32, data: Data) {
        data.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            var offset = 0
            while offset < rawBuffer.count {
                let written = Darwin.write(
                    fileDescriptor,
                    baseAddress.advanced(by: offset),
                    rawBuffer.count - offset
                )
                if written > 0 {
                    offset += written
                } else if written < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
        }
    }
}

private final class ProbeActivityFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var rawTerminalActive = false

    var isRawTerminalActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return rawTerminalActive
    }

    func setRawTerminalActive(_ active: Bool) {
        lock.lock()
        rawTerminalActive = active
        lock.unlock()
    }
}

private final class ProbeEventRecorder: @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private let condition = NSCondition()
    private let output: ProbeOutputWriter
    private(set) var terminalState: SSHConnectionState?

    init(output: ProbeOutputWriter) {
        self.output = output
    }

    func record(_ event: SSHTransportEvent) {
        lock.lock()
        switch event {
        case .stateChanged(let state):
            output.writeDiagnostic("SSH 状态: \(state)\n")
            if case .connected = state {
                terminalState = state
                condition.broadcast()
            } else if case .failed = state {
                terminalState = state
                condition.broadcast()
            } else if case .disconnected = state {
                terminalState = state
                condition.broadcast()
            }
        case .received(let data, _):
            output.writeRemote(data)
        case .sent:
            break
        }
        lock.unlock()
    }

    func wait(
        until predicate: @escaping (ProbeEventRecorder) -> Bool,
        timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            lock.lock()
            let satisfied = predicate(self)
            lock.unlock()
            if satisfied { return true }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { return false }

            condition.lock()
            _ = condition.wait(until: Date().addingTimeInterval(min(0.05, remaining)))
            condition.unlock()
        }
    }
}

/// Saves the original macOS termios state and restores it exactly once.
private final class StdinTerminalMode {
    private let fileDescriptor: Int32
    private var original = termios()
    private var rawEnabled = false
    private var restored = false

    init(fileDescriptor: Int32 = STDIN_FILENO) throws {
        guard isatty(fileDescriptor) == 1 else {
            throw ProbeRuntimeError.terminal(
                "交互模式需要终端标准输入；当前标准输入不是 TTY。"
            )
        }
        self.fileDescriptor = fileDescriptor
        guard tcgetattr(fileDescriptor, &original) == 0 else {
            throw ProbeRuntimeError.terminal(
                "读取终端设置失败: \(Self.errorDescription())"
            )
        }
    }

    func enterRaw() throws {
        var raw = original
        raw.c_iflag &= ~tcflag_t(
            IGNBRK | BRKINT | PARMRK | ISTRIP | INLCR | IGNCR | ICRNL | IXON
        )
        raw.c_oflag &= ~tcflag_t(OPOST)
        raw.c_lflag &= ~tcflag_t(ECHO | ECHONL | ICANON | ISIG | IEXTEN)
        raw.c_cflag &= ~tcflag_t(CSIZE | PARENB)
        raw.c_cflag |= tcflag_t(CS8)
        raw.c_cc.16 = 1 // VMIN: return as soon as at least one byte is available.
        raw.c_cc.17 = 0 // VTIME: no read timeout.

        guard tcsetattr(fileDescriptor, TCSAFLUSH, &raw) == 0 else {
            throw ProbeRuntimeError.terminal(
                "设置终端 raw 模式失败: \(Self.errorDescription())"
            )
        }
        rawEnabled = true
        restored = false
    }

    @discardableResult
    func restore() -> Bool {
        guard rawEnabled, !restored else { return true }
        var original = self.original
        let result = tcsetattr(fileDescriptor, TCSANOW, &original)
        if result == 0 {
            restored = true
            rawEnabled = false
            return true
        }
        return false
    }

    private static func errorDescription() -> String {
        String(cString: strerror(errno))
    }
}

/// Reads raw bytes without readLine()/canonical mode. A short poll interval
/// allows clean cancellation without closing stdin or leaving a blocked thread.
private final class LocalInputReader: @unchecked Sendable {
    private let queue = DispatchQueue(
        label: "com.portix.ssh-probe.stdin",
        qos: .userInteractive
    )
    private let group = DispatchGroup()
    private let lock = NSLock()
    private var stopped = false
    private let onEvent: @Sendable (LocalInputEvent) -> Void

    init(onEvent: @escaping @Sendable (LocalInputEvent) -> Void) {
        self.onEvent = onEvent
    }

    func start() {
        group.enter()
        queue.async {
            self.readLoop()
            self.group.leave()
        }
    }

    func stopAndWait() {
        lock.lock()
        stopped = true
        lock.unlock()
        group.wait()
    }

    private var shouldStop: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func readLoop() {
        while !shouldStop {
            var descriptor = pollfd(
                fd: STDIN_FILENO,
                events: Int16(POLLIN),
                revents: 0
            )
            let result = Darwin.poll(&descriptor, 1, 100)
            if result < 0 {
                if errno == EINTR { continue }
                onEvent(.failed(String(cString: strerror(errno))))
                return
            }
            if result == 0 {
                continue
            }
            if shouldStop {
                return
            }

            let revents = descriptor.revents
            if revents & Int16(POLLIN) != 0 {
                var buffer = [UInt8](repeating: 0, count: 4096)
                let count = buffer.withUnsafeMutableBytes { rawBuffer in
                    Darwin.read(STDIN_FILENO, rawBuffer.baseAddress, rawBuffer.count)
                }
                if count > 0 {
                    onEvent(.data(Data(buffer.prefix(Int(count)))))
                    continue
                }
                if count == 0 {
                    onEvent(.ended)
                    return
                }
                if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK {
                    continue
                }
                onEvent(.failed(String(cString: strerror(errno))))
                return
            }

            let terminalEvents = Int16(POLLHUP) | Int16(POLLERR) | Int16(POLLNVAL)
            if revents & terminalEvents != 0 {
                onEvent(.ended)
                return
            }
        }
    }
}

private enum ProbeTerminal {
    static func currentSize() -> SSHTerminalSize? {
        for fileDescriptor in [STDOUT_FILENO, STDIN_FILENO, STDERR_FILENO] {
            var window = winsize()
            guard ioctl(fileDescriptor, TIOCGWINSZ, &window) == 0 else {
                continue
            }
            guard window.ws_col > 0, window.ws_row > 0 else {
                continue
            }
            return SSHTerminalSize(
                columns: Int(window.ws_col),
                rows: Int(window.ws_row),
                pixelWidth: Int(window.ws_xpixel),
                pixelHeight: Int(window.ws_ypixel)
            )
        }
        return nil
    }
}

private final class WindowChangeMonitor {
    private let source: DispatchSourceSignal

    init(
        queue: DispatchQueue,
        continuation: AsyncStream<ProbeControlEvent>.Continuation
    ) {
        Darwin.signal(SIGWINCH, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGWINCH, queue: queue)
        source.setEventHandler {
            if let size = ProbeTerminal.currentSize() {
                continuation.yield(.windowChanged(size))
            }
        }
        self.source = source
        source.resume()
    }

    func stop() {
        source.cancel()
        Darwin.signal(SIGWINCH, SIG_DFL)
    }
}

private final class TerminationSignalMonitor {
    private static let signals: [Int32] = [SIGHUP, SIGINT, SIGQUIT, SIGTERM]
    private var sources: [DispatchSourceSignal] = []

    init(
        queue: DispatchQueue,
        continuation: AsyncStream<ProbeControlEvent>.Continuation
    ) {
        for signalNumber in Self.signals {
            Darwin.signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(
                signal: signalNumber,
                queue: queue
            )
            source.setEventHandler {
                continuation.yield(.terminateSignal(signalNumber))
            }
            sources.append(source)
            source.resume()
        }
    }

    func stop() {
        sources.forEach { $0.cancel() }
        sources.removeAll()
        Self.signals.forEach { Darwin.signal($0, SIG_DFL) }
    }
}
