import Darwin
import Foundation

struct LocalShellConfiguration: Equatable, Sendable {
    let shellPath: String
    let workingDirectory: String
    let environment: [String: String]
    let initialSize: TerminalWindowSize
    let disablesJobControl: Bool

    init(
        shellPath: String,
        workingDirectory: String,
        environment: [String: String],
        initialSize: TerminalWindowSize,
        disablesJobControl: Bool = false
    ) {
        self.shellPath = shellPath
        self.workingDirectory = workingDirectory
        self.environment = environment
        self.initialSize = initialSize
        self.disablesJobControl = disablesJobControl
    }

    static func currentUser(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL? = nil,
        initialSize: TerminalWindowSize = TerminalWindowSize(columns: 120, rows: 40)
    ) -> LocalShellConfiguration {
        let shellPath = resolvedShellPath(environment: environment)
        let home = homeDirectory
            ?? FileManager.default.homeDirectoryForCurrentUser
        var mergedEnvironment = environment
        mergedEnvironment["HOME"] = home.path
        mergedEnvironment["SHELL"] = shellPath
        mergedEnvironment["TERM"] = "xterm-256color"
        mergedEnvironment["COLORTERM"] = "truecolor"
        if mergedEnvironment["LANG"] == nil,
           mergedEnvironment["LC_ALL"] == nil,
           mergedEnvironment["LC_CTYPE"] == nil {
            mergedEnvironment["LANG"] = "en_US.UTF-8"
        }
        return LocalShellConfiguration(
            shellPath: shellPath,
            workingDirectory: home.path,
            environment: mergedEnvironment,
            initialSize: initialSize,
            disablesJobControl: environment["APP_SANDBOX_CONTAINER_ID"] != nil
        )
    }

    static func resolvedShellPath(
        environment: [String: String]
    ) -> String {
        let candidates = [
            environment["SHELL"],
            "/bin/zsh",
            "/bin/sh"
        ]
        for candidate in candidates.compactMap({ $0 }) {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(
                atPath: candidate,
                isDirectory: &isDirectory
            ),
               !isDirectory.boolValue,
               FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return "/bin/zsh"
    }
}

private enum LocalShellProcessEvent: Sendable {
    case started(shellPath: String, processIdentifier: Int32)
    case output(Data)
    case exited(LocalShellExitStatus)
    case failed(String)
    case writeFailed(String)
}

/// POSIX PTY owner. All descriptor access, process signalling and reaping is
/// serialized on one utility queue; UI state remains on the MainActor.
private final class LocalShellProcess: @unchecked Sendable {
    private enum SandboxOutputContainment {
        case none
        case pingDenied
        case outputBurst
    }

    let queue = DispatchQueue(
        label: "com.portix.local-shell",
        qos: .userInteractive
    )

    var eventSink: (@Sendable (LocalShellProcessEvent) -> Void)?

    private var masterDescriptor: Int32 = -1
    private var processIdentifier: pid_t = 0
    private var readSource: DispatchSourceRead?
    private var writeSource: DispatchSourceWrite?
    private var processSource: DispatchSourceProcess?
    private var pendingWrite = Data()
    private var pendingWriteOffset = 0
    private var isTerminating = false
    private var usesSandboxSignalFallback = false
    private var burstWindowStartedAt = Date.distantPast
    private var burstByteCount = 0
    private var sandboxOutputContainment = SandboxOutputContainment.none
    private var recentOutputTail = Data()
    private var suppressedProcessIdentifiers: [pid_t] = []
    private var pendingPingErrorLine: [UInt8] = []
    private var discardsPartialPingErrorLine = false

    func start(
        configuration: LocalShellConfiguration,
        eventSink: @escaping @Sendable (LocalShellProcessEvent) -> Void
    ) {
        self.eventSink = eventSink
        queue.async { [weak self] in
            self?.startOnQueue(configuration: configuration)
        }
    }

    func write(_ data: Data) {
        guard !data.isEmpty else { return }
        queue.async { [weak self] in
            guard let self, self.masterDescriptor >= 0 else { return }
            self.pendingWrite.append(data)
            self.drainPendingWrites()
            if self.usesSandboxSignalFallback, data.contains(0x03) {
                self.interruptChildProcesses()
            }
        }
    }

    func resize(columns: Int, rows: Int) {
        guard columns > 0, rows > 0 else { return }
        queue.async { [weak self] in
            guard let self, self.masterDescriptor >= 0 else { return }
            var size = winsize(
                ws_row: UInt16(clamping: rows),
                ws_col: UInt16(clamping: columns),
                ws_xpixel: 0,
                ws_ypixel: 0
            )
            _ = Darwin.ioctl(self.masterDescriptor, TIOCSWINSZ, &size)
        }
    }

    /// Signals the Shell and closes the master descriptor before returning.
    /// Reaping remains asynchronous but is guaranteed by the process source.
    func terminate() {
        queue.sync {
            self.terminateOnQueue()
        }
    }

    deinit {
        terminateOnQueue()
    }

    private func startOnQueue(configuration: LocalShellConfiguration) {
        guard masterDescriptor < 0, processIdentifier == 0 else { return }
        isTerminating = false
        usesSandboxSignalFallback = configuration.disablesJobControl
        burstWindowStartedAt = .distantPast
        burstByteCount = 0
        resetSandboxOutputContainment()
        recentOutputTail.removeAll(keepingCapacity: false)
        pendingWrite.removeAll(keepingCapacity: false)
        pendingWriteOffset = 0

        let shellPointer = strdup(configuration.shellPath)
        let homePointer = strdup(configuration.workingDirectory)
        let shellName = URL(fileURLWithPath: configuration.shellPath).lastPathComponent
        var shellArguments = ["-\(shellName)"]
        if configuration.disablesJobControl,
           ["zsh", "bash", "sh"].contains(shellName) {
            shellArguments.append("+m")
        }
        let argvPointers = makeCStringArray(shellArguments)
        let environmentStrings = configuration.environment
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
        let envPointers = makeCStringArray(environmentStrings)
        defer {
            free(shellPointer)
            free(homePointer)
            freeCStringArray(argvPointers)
            freeCStringArray(envPointers)
        }

        var synchronizationPipe: [Int32] = [-1, -1]
        guard Darwin.pipe(&synchronizationPipe) == 0 else {
            let code = errno
            eventSink?(.failed("无法准备本地 Shell 启动通道（系统错误 \(code)）。"))
            return
        }

        var master: Int32 = -1
        var initialSize = winsize(
            ws_row: UInt16(clamping: max(1, configuration.initialSize.rows)),
            ws_col: UInt16(clamping: max(1, configuration.initialSize.columns)),
            ws_xpixel: 0,
            ws_ypixel: 0
        )
        let pid = Darwin.forkpty(
            &master,
            nil,
            nil,
            &initialSize
        )
        if pid == 0 {
            Darwin.close(synchronizationPipe[1])
            var ready: UInt8 = 0
            while Darwin.read(synchronizationPipe[0], &ready, 1) < 0,
                  errno == EINTR {}
            Darwin.close(synchronizationPipe[0])
            _ = Darwin.chdir(homePointer)
            _ = Darwin.execve(shellPointer, argvPointers, envPointers)
            Darwin._exit(127)
        }
        Darwin.close(synchronizationPipe[0])
        guard pid > 0 else {
            let code = errno
            Darwin.close(synchronizationPipe[1])
            if master >= 0 {
                Darwin.close(master)
            }
            eventSink?(.failed("无法启动本地 Shell（系统错误 \(code)）。"))
            return
        }

        // forkpty creates a new session led by the child. Setting the
        // foreground process group from the PTY owner avoids the sandboxed
        // Shell needing a separate TIOCSPGRP after exec.
        var foregroundProcessGroup = pid
        _ = Darwin.ioctl(
            master,
            TIOCSPGRP,
            &foregroundProcessGroup
        )
        configureSandboxCompatibleTerminal(master)
        var launchToken: UInt8 = 1
        _ = Darwin.write(synchronizationPipe[1], &launchToken, 1)
        Darwin.close(synchronizationPipe[1])

        masterDescriptor = master
        processIdentifier = pid
        let flags = Darwin.fcntl(master, F_GETFL, 0)
        if flags >= 0 {
            _ = Darwin.fcntl(master, F_SETFL, flags | O_NONBLOCK)
        }

        let readSource = DispatchSource.makeReadSource(
            fileDescriptor: master,
            queue: queue
        )
        readSource.setEventHandler { [weak self] in
            self?.readAvailableOutput()
        }
        self.readSource = readSource
        readSource.resume()

        let processSource = DispatchSource.makeProcessSource(
            identifier: pid,
            eventMask: .exit,
            queue: queue
        )
        // Retain the PTY owner until the child is reaped. This prevents a
        // closed tab from releasing the object before its asynchronous exit
        // notification can collect the process.
        processSource.setEventHandler { [self] in
            reapProcess()
        }
        self.processSource = processSource
        processSource.resume()

        eventSink?(.started(
            shellPath: configuration.shellPath,
            processIdentifier: pid
        ))
    }

    private func readAvailableOutput() {
        var bytes = [UInt8](repeating: 0, count: 16_384)
        var collected = Data()
        let maximumBytesPerReadEvent = 64 * 1024
        while masterDescriptor >= 0, collected.count < maximumBytesPerReadEvent {
            let count = bytes.withUnsafeMutableBytes { buffer in
                Darwin.read(
                    masterDescriptor,
                    buffer.baseAddress,
                    buffer.count
                )
            }
            if count > 0 {
                collected.append(contentsOf: bytes.prefix(count))
                continue
            }
            if count == 0 {
                cancelReadSource()
                break
            }
            if errno == EINTR {
                continue
            }
            if errno == EAGAIN || errno == EWOULDBLOCK {
                break
            }
            cancelReadSource()
            break
        }
        if !collected.isEmpty {
            processOutput(collected)
        }
    }

    private func processOutput(_ data: Data) {
        guard usesSandboxSignalFallback else {
            eventSink?(.output(data))
            return
        }

        let now = Date()
        if now.timeIntervalSince(burstWindowStartedAt) >= 1 {
            if sandboxOutputContainment == .outputBurst,
               suppressedProcessIdentifiers.contains(where: isProcessAlive) {
                return
            }
            burstWindowStartedAt = now
            burstByteCount = 0
            resetSandboxOutputContainment()
            recentOutputTail.removeAll(keepingCapacity: false)
        }
        burstByteCount += data.count
        recentOutputTail.append(data)
        if recentOutputTail.count > 512 {
            recentOutputTail.removeFirst(recentOutputTail.count - 512)
        }

        let recentText = String(decoding: recentOutputTail, as: UTF8.self)
        let pingWasDenied = recentText.contains("ping:")
            && recentText.contains("Operation not permitted")
        // UTF-8 terminal output is parsed on the main actor. Keep ordinary
        // large command output working, but stop a runaway producer before it
        // can build an unbounded main-queue backlog.
        let outputBurstExceeded = burstByteCount >= 1024 * 1024

        switch sandboxOutputContainment {
        case .pingDenied:
            let filtered = filterSandboxPingErrors(from: data)
            if !filtered.isEmpty {
                eventSink?(.output(filtered))
                // Once the denied child is gone, keep non-error lines such as
                // ping's summary and the Shell prompt, then start a fresh
                // output budget for the next command.
                if !suppressedProcessIdentifiers.contains(where: isProcessAlive) {
                    sandboxOutputContainment = .none
                    suppressedProcessIdentifiers.removeAll(keepingCapacity: false)
                    pendingPingErrorLine.removeAll(keepingCapacity: true)
                    discardsPartialPingErrorLine = false
                    burstWindowStartedAt = now
                    burstByteCount = 0
                    recentOutputTail.removeAll(keepingCapacity: false)
                }
            }
            return

        case .outputBurst:
            // Keep draining the PTY, but do not queue the foreground child's
            // remaining output on the main actor. Once the child is reaped its
            // final chunk contains the Shell prompt and normal output resumes.
            if !suppressedProcessIdentifiers.contains(where: isProcessAlive) {
                resetSandboxOutputContainment()
                burstWindowStartedAt = now
                burstByteCount = 0
                recentOutputTail.removeAll(keepingCapacity: false)
                eventSink?(.output(data))
            }
            return

        case .none:
            break
        }

        guard pingWasDenied || outputBurstExceeded else {
            eventSink?(.output(data))
            return
        }

        let notice: String
        if pingWasDenied {
            suppressedProcessIdentifiers = childProcessIdentifiers()
            sandboxOutputContainment = .pingDenied
            // The triggering chunk is dropped because it contains the first
            // salvo of errors. Its final partial line must be discarded too,
            // otherwise the remainder could look like ordinary output.
            if let lastByte = data.last, lastByte != 0x0A {
                discardsPartialPingErrorLine = true
            }
            notice = "[PORTIX] ping 需要 ICMP 原始套接字，但当前运行环境拒绝该操作；已停止当前命令。\r\n"
        } else {
            suppressedProcessIdentifiers = childProcessIdentifiers()
            sandboxOutputContainment = .outputBurst
            notice = "[PORTIX] 命令输出过快，已停止当前命令以避免终端无响应。\r\n"
        }
        interruptChildProcesses()
        eventSink?(.output(Data(notice.utf8)))
    }

    private func resetSandboxOutputContainment() {
        sandboxOutputContainment = .none
        suppressedProcessIdentifiers.removeAll(keepingCapacity: false)
        pendingPingErrorLine.removeAll(keepingCapacity: true)
        discardsPartialPingErrorLine = false
    }

    /// ping retries its denied raw socket continuously. Drop only its repeated
    /// permission-error lines while the interrupted process drains; the zsh
    /// prompt, command statistics and all unrelated output are still delivered.
    private func filterSandboxPingErrors(from data: Data) -> Data {
        var output = Data()
        var index = data.startIndex

        if discardsPartialPingErrorLine {
            guard let newline = data[index...].firstIndex(of: 0x0A) else {
                return output
            }
            discardsPartialPingErrorLine = false
            index = data.index(after: newline)
        }

        while index < data.endIndex {
            let byte = data[index]
            index = data.index(after: index)
            if byte == 0x0A {
                let line = String(decoding: pendingPingErrorLine, as: UTF8.self)
                if !isSandboxPingErrorLine(line) {
                    output.append(contentsOf: pendingPingErrorLine)
                    output.append(0x0A)
                }
                pendingPingErrorLine.removeAll(keepingCapacity: true)
            } else {
                pendingPingErrorLine.append(byte)
                if !isPossibleSandboxPingErrorPrefix(pendingPingErrorLine) {
                    output.append(contentsOf: pendingPingErrorLine)
                    pendingPingErrorLine.removeAll(keepingCapacity: true)
                }
            }
        }
        return output
    }

    private func isSandboxPingErrorLine(_ line: String) -> Bool {
        line.contains("Operation not permitted") || line.hasPrefix("ping:")
    }

    private func isPossibleSandboxPingErrorPrefix(_ bytes: [UInt8]) -> Bool {
        let prefix = String(decoding: bytes, as: UTF8.self)
        return "ping:".hasPrefix(prefix)
            || prefix.hasPrefix("ping:")
            || "Operation not permitted".hasPrefix(prefix)
            || prefix.hasPrefix("Operation not permitted")
    }

    private func isProcessAlive(_ processIdentifier: pid_t) -> Bool {
        Darwin.kill(processIdentifier, 0) == 0 || errno == EPERM
    }

    private func drainPendingWrites() {
        while masterDescriptor >= 0, pendingWriteOffset < pendingWrite.count {
            let remaining = pendingWrite.count - pendingWriteOffset
            let written = pendingWrite.withUnsafeBytes { buffer -> Int in
                guard let base = buffer.baseAddress else { return 0 }
                return Darwin.write(
                    masterDescriptor,
                    base.advanced(by: pendingWriteOffset),
                    remaining
                )
            }
            if written > 0 {
                pendingWriteOffset += written
                continue
            }
            if written < 0, errno == EINTR {
                continue
            }
            if written < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                ensureWriteSource()
                return
            }
            pendingWrite.removeAll(keepingCapacity: false)
            pendingWriteOffset = 0
            cancelWriteSource()
            if written < 0, errno != EIO {
                eventSink?(.writeFailed("无法向本地 Shell 写入输入。"))
            }
            return
        }

        if pendingWriteOffset >= pendingWrite.count {
            pendingWrite.removeAll(keepingCapacity: false)
            pendingWriteOffset = 0
            cancelWriteSource()
        }
    }

    private func ensureWriteSource() {
        guard writeSource == nil, masterDescriptor >= 0 else { return }
        let source = DispatchSource.makeWriteSource(
            fileDescriptor: masterDescriptor,
            queue: queue
        )
        source.setEventHandler { [weak self] in
            self?.drainPendingWrites()
        }
        writeSource = source
        source.resume()
    }

    private func cancelWriteSource() {
        writeSource?.cancel()
        writeSource = nil
    }

    private func cancelReadSource() {
        readSource?.cancel()
        readSource = nil
    }

    /// App Sandbox denies job-control terminal ioctls to child processes.
    /// The PTY owner can still signal its own children, so map Ctrl+C to the
    /// shell's direct foreground children while keeping the Shell alive.
    private func interruptChildProcesses() {
        let children = childProcessIdentifiers()
        // In sandbox compatibility mode zsh runs without job control, so the
        // Shell and its direct children share one process group. zsh ignores
        // SIGINT in interactive mode while the foreground child can handle it.
        if processIdentifier > 0 {
            _ = Darwin.kill(-processIdentifier, SIGINT)
        }
        guard !children.isEmpty else { return }
        for pid in children {
            _ = Darwin.kill(pid, SIGINT)
        }
        queue.asyncAfter(deadline: .now() + .milliseconds(80)) {
            for pid in children where Darwin.kill(pid, 0) == 0 {
                _ = Darwin.kill(pid, SIGTERM)
            }
        }
    }

    private func childProcessIdentifiers() -> [pid_t] {
        let parent = processIdentifier
        guard parent > 0 else { return [] }
        let capacity = max(4, Int(Darwin.proc_listchildpids(parent, nil, 0)) + 8)
        var children = [pid_t](repeating: 0, count: capacity)
        let count = children.withUnsafeMutableBytes { buffer in
            Darwin.proc_listchildpids(
                parent,
                buffer.baseAddress,
                Int32(buffer.count)
            )
        }
        guard count > 0 else { return [] }
        return Array(children.prefix(min(Int(count), capacity))).filter { $0 > 0 }
    }

    private func configureSandboxCompatibleTerminal(_ descriptor: Int32) {
        var settings = termios()
        guard Darwin.tcgetattr(descriptor, &settings) == 0 else { return }
        Darwin.cfmakeraw(&settings)
        settings.c_lflag |= tcflag_t(ISIG)
        settings.c_oflag |= tcflag_t(OPOST | ONLCR)
        _ = Darwin.tcsetattr(descriptor, TCSANOW, &settings)
    }

    private func reapProcess() {
        let pid = processIdentifier
        guard pid > 0 else { return }
        readAvailableOutput()

        var waitStatus: Int32 = 0
        let result = Darwin.waitpid(pid, &waitStatus, WNOHANG)
        if result == 0 {
            queue.asyncAfter(deadline: .now() + .milliseconds(10)) { [weak self] in
                self?.reapProcess()
            }
            return
        }

        let status: LocalShellExitStatus
        if result == pid {
            status = LocalShellExitStatus(waitStatus: waitStatus)
        } else {
            status = LocalShellExitStatus(reason: .unknown)
        }

        processIdentifier = 0
        cancelReadSource()
        cancelWriteSource()
        processSource?.setEventHandler {}
        processSource?.cancel()
        processSource = nil
        pendingWrite.removeAll(keepingCapacity: false)
        pendingWriteOffset = 0
        if masterDescriptor >= 0 {
            Darwin.close(masterDescriptor)
            masterDescriptor = -1
        }
        isTerminating = false
        eventSink?(.exited(status))
    }

    private func terminateOnQueue() {
        guard masterDescriptor >= 0 || processIdentifier > 0 else { return }
        isTerminating = true
        let pid = processIdentifier
        cancelWriteSource()
        pendingWrite.removeAll(keepingCapacity: false)
        pendingWriteOffset = 0
        cancelReadSource()

        if masterDescriptor >= 0 {
            Darwin.close(masterDescriptor)
            masterDescriptor = -1
        }
        if pid > 0 {
            _ = Darwin.kill(-pid, SIGHUP)
            _ = Darwin.kill(-pid, SIGTERM)
            _ = Darwin.kill(pid, SIGTERM)
            queue.asyncAfter(deadline: .now() + .milliseconds(350)) { [weak self] in
                guard let self, self.processIdentifier == pid else { return }
                _ = Darwin.kill(-pid, SIGKILL)
                _ = Darwin.kill(pid, SIGKILL)
            }
        }
    }

    private func makeCStringArray(
        _ values: [String]
    ) -> UnsafeMutablePointer<UnsafeMutablePointer<CChar>?> {
        let pointer = UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>.allocate(
            capacity: values.count + 1
        )
        for (index, value) in values.enumerated() {
            pointer[index] = strdup(value)
        }
        pointer[values.count] = nil
        return pointer
    }

    private func freeCStringArray(
        _ pointer: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>
    ) {
        var index = 0
        while let value = pointer[index] {
            free(value)
            index += 1
        }
        pointer.deallocate()
    }
}

@MainActor
final class LocalShellTransport: TerminalTransport {
    var eventHandler: ((TerminalTransportEvent) -> Void)?
    let capabilities: TerminalTransportCapabilities = .localShell

    private let configuration: LocalShellConfiguration
    private let process = LocalShellProcess()
    private(set) var currentState: TerminalConnectionState = .disconnected
    private(set) var processIdentifier: Int32?
    private var expectsManualTermination = false

    init(configuration: LocalShellConfiguration = .currentUser()) {
        self.configuration = configuration
        process.eventSink = { [weak self] event in
            DispatchQueue.main.async { [weak self] in
                self?.consume(event)
            }
        }
    }

    deinit {
        process.terminate()
    }

    var canReconnect: Bool { true }

    func connect(to request: TerminalConnectionRequest) {
        guard case .localShell = request else {
            failInvalidRequest("本地 Shell 传输收到了不匹配的连接请求。")
            return
        }
        startShell()
    }

    func reconnect() {
        guard !currentState.isBusy, !currentState.isConnected else { return }
        startShell()
    }

    func disconnect() {
        guard currentState.isConnected || currentState.isBusy else { return }
        expectsManualTermination = true
        currentState = .disconnecting
        eventHandler?(.stateChanged(.disconnecting))
        process.terminate()
    }

    @discardableResult
    func send(_ data: Data) -> Bool {
        guard currentState.isConnected, !data.isEmpty else { return false }
        process.write(data)
        eventHandler?(.sent(data, Date()))
        return true
    }

    func resize(columns: Int, rows: Int) {
        guard columns > 0, rows > 0 else { return }
        process.resize(columns: columns, rows: rows)
    }

    private func startShell() {
        switch currentState {
        case .disconnected, .failed:
            break
        default:
            return
        }
        expectsManualTermination = false
        processIdentifier = nil
        let progress = TerminalConnectionProgress.openingShell(
            TerminalConnectionDetail(
                title: "正在启动本地 Shell…",
                detail: configuration.shellPath
            )
        )
        currentState = .connecting(progress)
        eventHandler?(.stateChanged(currentState))
        process.start(configuration: configuration) { [weak self] event in
            DispatchQueue.main.async { [weak self] in
                self?.consume(event)
            }
        }
    }

    private func consume(_ event: LocalShellProcessEvent) {
        switch event {
        case .started(let shellPath, let processIdentifier):
            guard !expectsManualTermination else { return }
            self.processIdentifier = processIdentifier
            let info = TerminalConnectionInfo(
                kind: .localShell,
                endpoint: "local://shell",
                title: "本地 Shell",
                detail: shellPath
            )
            currentState = .connected(info)
            eventHandler?(.stateChanged(currentState))

        case .output(let data):
            guard !data.isEmpty else { return }
            eventHandler?(.received(data, Date()))

        case .exited(let status):
            let manual = expectsManualTermination
            expectsManualTermination = false
            processIdentifier = nil
            currentState = .disconnected
            if !manual {
                eventHandler?(.exited(status))
            }
            eventHandler?(.stateChanged(.disconnected))

        case .failed(let message):
            let failure = TerminalTransportFailure(
                category: .connection,
                message: message
            )
            currentState = .failed(failure)
            eventHandler?(.stateChanged(currentState))
            eventHandler?(.error(failure))

        case .writeFailed(let message):
            eventHandler?(.error(TerminalTransportFailure(
                category: .write,
                message: message
            )))
        }
    }

    private func failInvalidRequest(_ message: String) {
        let failure = TerminalTransportFailure(
            category: .invalidConfiguration,
            message: message
        )
        currentState = .failed(failure)
        eventHandler?(.stateChanged(currentState))
        eventHandler?(.error(failure))
    }
}
