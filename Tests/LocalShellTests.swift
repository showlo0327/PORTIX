import Darwin
import Foundation

@main
struct PORTIXLocalShellTests {
    @MainActor
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "PORTIXLocalShellTests-\(UUID().uuidString)",
                isDirectory: true
            )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }

        testDefaultConfiguration(home: root)

        let probe = ShellProbe(configuration: makeConfiguration(home: root))
        defer { probe.transport.disconnect() }
        probe.start()
        let started = await probe.wait { probe.transport.currentState.isConnected }
        precondition(started, "真实 PTY 中的默认 Shell 应启动成功")
        let promptReady = await probe.wait {
            probe.emulator.cursorSnapshot.column > 0
                && !probe.emulator.screenText.contains("\n")
        }
        precondition(promptReady, "应渲染初始 Shell 提示符")

        try await testEmptyEnterAndPromptRendering(probe)
        try await testCommandExecutionAndUTF8(probe)
        try await testANSIOutput(probe)
        try await testControlCharacters(probe)
        try await testSuspendAndResume(probe)
        try await testResize(probe)
        try await testNormalExitAndRestart(probe)
        try await testSandboxCompatibility(home: root)

        let exitProbe = ShellProbe(configuration: makeConfiguration(home: root))
        defer { exitProbe.transport.disconnect() }
        exitProbe.start()
        let exitProbeStarted = await exitProbe.wait {
            exitProbe.transport.currentState.isConnected
        }
        precondition(exitProbeStarted)
        exitProbe.transport.send(Data("exit 7\n".utf8))
        let reportedExit = await exitProbe.wait { !exitProbe.exits.isEmpty }
        precondition(reportedExit, "Shell 应上报退出状态")
        precondition(exitProbe.exits.last?.reason == .exited(code: 7))

        for _ in 0..<4 {
            try await testRepeatedShutdown(root: root)
        }
        try await testImmediateTransportRelease(root: root)
        print("PORTIX local shell PTY tests passed.")
    }

    private static func makeConfiguration(
        home: URL
    ) -> LocalShellConfiguration {
        LocalShellConfiguration(
            shellPath: "/bin/zsh",
            workingDirectory: home.path,
            environment: [
                "HOME": home.path,
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                "SHELL": "/bin/zsh",
                "TERM": "xterm-256color",
                "COLORTERM": "truecolor",
                "LANG": "en_US.UTF-8"
            ],
            initialSize: TerminalWindowSize(columns: 97, rows: 31)
        )
    }

    private static func testDefaultConfiguration(home: URL) {
        let resolved = LocalShellConfiguration.resolvedShellPath(
            environment: ["SHELL": "/bin/sh"]
        )
        precondition(resolved == "/bin/sh")
        precondition(
            LocalShellConfiguration.resolvedShellPath(
                environment: ["SHELL": "/definitely/not/a/shell"]
            ) == "/bin/zsh"
        )
        let configuration = LocalShellConfiguration.currentUser(
            environment: [
                "SHELL": "/bin/sh",
                "PATH": "/usr/bin:/bin"
            ],
            homeDirectory: home
        )
        precondition(configuration.shellPath == "/bin/sh")
        precondition(configuration.workingDirectory == home.path)
        precondition(configuration.environment["TERM"] == "xterm-256color")
        precondition(configuration.environment["LANG"] == "en_US.UTF-8")
    }

    @MainActor
    private static func testCommandExecutionAndUTF8(
        _ probe: ShellProbe
    ) async throws {
        probe.transport.send(Data(
            "printf 'LOCAL_%s_OK\\n' PTY; printf '\\344\\270\\255\\346\\226\\207\\n'\n".utf8
        ))
        let executed = await probe.waitOutput("LOCAL_PTY_OK")
        precondition(executed, "命令应在真实 Shell 中执行并返回输出")
        let decodedChinese = await probe.waitOutput("中文")
        precondition(decodedChinese, "真实 Shell 的中文 UTF-8 输出应保持完整")
    }

    @MainActor
    private static func testEmptyEnterAndPromptRendering(
        _ probe: ShellProbe
    ) async throws {
        let prompt = probe.emulator.screenText
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let initialCursorColumn = probe.emulator.cursorSnapshot.column
        let originalPID = probe.transport.processIdentifier
        precondition(!prompt.isEmpty)

        for lineIndex in 1...5 {
            probe.transport.send(Data([0x0D]))
            let advanced = await probe.wait {
                probe.emulator.cursorSnapshot.lineIndex == lineIndex
            }
            precondition(advanced, "空 Enter 应产生下一行提示符")
            try? await Task.sleep(for: .milliseconds(50))
            let lines = probe.emulator.screenText.components(separatedBy: "\n")
            precondition(lines.count == lineIndex + 1)
            precondition(lines.allSatisfy {
                $0.trimmingCharacters(in: .whitespacesAndNewlines) == prompt
            })
            precondition(
                probe.emulator.cursorSnapshot.column == initialCursorColumn,
                "新提示符的光标列必须与初始提示符一致"
            )
        }
        precondition(probe.transport.currentState.isConnected)
        precondition(probe.transport.processIdentifier == originalPID)
        precondition(probe.exits.isEmpty, "空 Enter 不能被当作 EOF")

        probe.transport.send(Data("pwd\r".utf8))
        let executedPWD = await probe.wait {
            probe.emulator.screenText.contains(probe.workingDirectory)
        }
        precondition(executedPWD, "输入 pwd 并回车应执行命令")
        let pwdLine = probe.emulator.cursorSnapshot.lineIndex
        probe.transport.send(Data("printf 'PORTIX_TEST\\n'\r".utf8))
        let printedMarker = await probe.wait {
            probe.emulator.screenText.contains("\nPORTIX_TEST\n")
        }
        precondition(printedMarker, "printf 命令输出应显示在终端画布")

        let afterCommandLine = probe.emulator.cursorSnapshot.lineIndex
        probe.transport.send(Data([0x0D]))
        let emptyAfterCommand = await probe.wait {
            probe.emulator.cursorSnapshot.lineIndex == afterCommandLine + 1
        }
        precondition(emptyAfterCommand, "命令结束后的空 Enter 应再次换行")
        let finalPrompt = probe.emulator.screenText
            .components(separatedBy: "\n")
            .last?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        precondition(finalPrompt == prompt)
        precondition(
            probe.emulator.cursorSnapshot.column == initialCursorColumn
        )
        precondition(afterCommandLine >= pwdLine)

        let beforeEraseLine = probe.emulator.cursorSnapshot.lineIndex
        probe.transport.send(Data("typo".utf8))
        try? await Task.sleep(for: .milliseconds(80))
        probe.transport.send(Data([0x7F, 0x7F, 0x7F, 0x7F]))
        probe.transport.send(Data([0x0D]))
        let erasedThenEmpty = await probe.wait {
            probe.emulator.cursorSnapshot.lineIndex == beforeEraseLine + 1
        }
        precondition(erasedThenEmpty, "删除全部输入后按 Enter 应提交空行")
        precondition(probe.transport.currentState.isConnected)
        precondition(probe.exits.isEmpty)
    }

    @MainActor
    private static func testANSIOutput(
        _ probe: ShellProbe
    ) async throws {
        probe.transport.send(Data(
            "printf '\\033[31mANSI_RED\\033[0m\\n'\n".utf8
        ))
        let expected = Data([0x1B, 0x5B, 0x33, 0x31, 0x6D])
            + Data("ANSI_RED".utf8)
            + Data([0x1B, 0x5B, 0x30, 0x6D])
        let hasANSI = await probe.wait {
            probe.output.range(of: expected) != nil
        }
        precondition(hasANSI, "本地 PTY 输出应保留 ANSI 颜色控制序列")
    }

    @MainActor
    private static func testControlCharacters(
        _ probe: ShellProbe
    ) async throws {
        probe.transport.send(Data(
            "printf 'BEFORE_%s\\n' CTRL; sleep 30\n".utf8
        ))
        let startedForegroundCommand = await probe.waitOutput("BEFORE_CTRL")
        precondition(startedForegroundCommand, "Ctrl+C 测试命令应已开始执行")
        probe.transport.send(Data([0x03]))
        probe.transport.send(Data(
            "printf 'RESUMED_%s\\n' CTRL\n".utf8
        ))
        let resumedAfterInterrupt = await probe.waitOutput(
            "RESUMED_CTRL",
            timeout: 5
        )
        precondition(resumedAfterInterrupt, "Ctrl+C 应中断前台进程并恢复 Shell 输入")
    }

    @MainActor
    private static func testResize(
        _ probe: ShellProbe
    ) async throws {
        probe.transport.send(Data("stty size\n".utf8))
        let hasInitialSize = await probe.waitOutput("31 97")
        precondition(hasInitialSize, "初始 PTY 尺寸应与配置一致")
        probe.transport.resize(columns: 103, rows: 35)
        probe.transport.send(Data("stty size\n".utf8))
        let hasResizedDimensions = await probe.waitOutput("35 103")
        precondition(hasResizedDimensions, "resize 应通过 TIOCSWINSZ 更新真实 PTY 尺寸")
    }

    @MainActor
    private static func testSuspendAndResume(
        _ probe: ShellProbe
    ) async throws {
        probe.transport.send(Data("sleep 30\n".utf8))
        try? await Task.sleep(for: .milliseconds(150))
        probe.transport.send(Data([0x1A]))
        try? await Task.sleep(for: .milliseconds(250))
        probe.transport.send(Data("jobs\n".utf8))
        let suspended = await probe.waitOutput("suspended", timeout: 5)
        precondition(suspended, "Ctrl+Z 应暂停前台任务并交由 Shell 作业控制")

        probe.transport.send(Data("fg\n".utf8))
        try? await Task.sleep(for: .milliseconds(200))
        probe.transport.send(Data([0x03]))
        probe.transport.send(Data(
            "printf 'RESUMED_%s_OK\\n' JOB\n".utf8
        ))
        let resumed = await probe.waitOutput("RESUMED_JOB_OK", timeout: 5)
        precondition(resumed, "fg 恢复任务后 Ctrl+C 应使其返回 Shell 提示符")
    }

    @MainActor
    private static func testNormalExitAndRestart(
        _ probe: ShellProbe
    ) async throws {
        let firstProcessIdentifier = probe.transport.processIdentifier
        precondition(firstProcessIdentifier != nil)
        probe.transport.send(Data([0x04]))
        let exitedWithEOF = await probe.wait { !probe.exits.isEmpty }
        precondition(exitedWithEOF, "Ctrl+D 应结束空输入并让 Shell 正常退出")
        precondition(probe.exits.last?.reason == .exited(code: 0))
        precondition(probe.transport.currentState == .disconnected)

        probe.transport.reconnect()
        let restarted = await probe.wait {
            probe.transport.currentState.isConnected
                && probe.transport.processIdentifier != firstProcessIdentifier
        }
        precondition(restarted, "退出后应能重新启动本地 Shell")
        probe.transport.send(Data(
            "printf 'RESTART_%s_OK\\n' SHELL\n".utf8
        ))
        let restartedCommandWorked = await probe.waitOutput("RESTART_SHELL_OK")
        precondition(restartedCommandWorked, "重新启动的 Shell 应能继续执行命令")
    }

    @MainActor
    private static func testSandboxCompatibility(home: URL) async throws {
        var configuration = makeConfiguration(home: home)
        configuration = LocalShellConfiguration(
            shellPath: configuration.shellPath,
            workingDirectory: configuration.workingDirectory,
            environment: configuration.environment,
            initialSize: configuration.initialSize,
            disablesJobControl: true
        )
        let probe = ShellProbe(configuration: configuration)
        defer { probe.transport.disconnect() }
        probe.start()
        let connected = await probe.wait {
            probe.transport.currentState.isConnected
        }
        precondition(connected)
        let startupOutput = String(decoding: probe.output, as: UTF8.self)
        precondition(!startupOutput.contains("can't set tty pgrp"))

        probe.transport.send(Data("sleep 30\n".utf8))
        try? await Task.sleep(for: .milliseconds(150))
        probe.transport.send(Data([0x03]))
        probe.transport.send(Data(
            "printf 'SANDBOX_%s_OK\\n' CTRL_C\n".utf8
        ))
        let interrupted = await probe.waitOutput("SANDBOX_CTRL_C_OK", timeout: 5)
        precondition(interrupted, "沙盒兼容模式必须仍能通过 Ctrl+C 中断前台进程")

        let promptBeforeFlood = probe.emulator.screenText
            .components(separatedBy: "\n")
            .last?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        precondition(promptBeforeFlood?.isEmpty == false)

        probe.transport.send(Data(
            "yes 'ping: sendto: Operation not permitted' | head -n 100000\n".utf8
        ))
        let floodContained = await probe.waitOutput(
            "[PORTIX] ping 需要 ICMP 原始套接字",
            timeout: 5
        )
        precondition(floodContained, "沙盒 ping 权限错误必须被识别并阻止刷屏")
        let noticeData = Data("[PORTIX] ping 需要 ICMP 原始套接字".utf8)
        let noticeRange = probe.output.range(of: noticeData)
        precondition(noticeRange != nil)
        let noticeEnd = probe.output[noticeRange!.upperBound...]
            .firstIndex(of: 0x0A)
            .map { probe.output.index(after: $0) }
            ?? probe.output.endIndex
        let afterNotice = probe.output[noticeEnd...]
        precondition(
            afterNotice.range(of: Data("Operation not permitted".utf8)) == nil,
            "触发保护后不得继续把 ping 的重复权限错误送到界面"
        )
        let promptReturned = await probe.wait {
            probe.emulator.screenText
                .components(separatedBy: "\n")
                .last?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                == promptBeforeFlood
        }
        precondition(promptReturned, "停止输出洪峰后应立即恢复 Shell 提示符")
        probe.transport.send(Data(
            "printf 'FLOOD_%s_OK\\n' RECOVERED\n".utf8
        ))
        let recovered = await probe.waitOutput("FLOOD_RECOVERED_OK", timeout: 5)
        precondition(recovered, "输出洪峰中断后 Shell 应继续保持可用")
        let finalPromptReturned = await probe.wait {
            probe.emulator.screenText
                .components(separatedBy: "\n")
                .last?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                == promptBeforeFlood
        }
        precondition(finalPromptReturned, "中断后的新命令应正常执行完毕并返回提示符")

        probe.transport.send(Data(
            "yes FLOOD_LINE | head -n 100000\n".utf8
        ))
        let genericBurstContained = await probe.waitOutput(
            "[PORTIX] 命令输出过快",
            timeout: 10
        )
        precondition(
            genericBurstContained,
            "持续高速输出也必须被限制，不能压垮界面（已转发 \(probe.output.count) 字节）"
        )
        let genericNoticeData = Data("[PORTIX] 命令输出过快".utf8)
        let genericNoticeRange = probe.output.range(of: genericNoticeData)
        precondition(genericNoticeRange != nil)
        let genericNoticeEnd = probe.output[genericNoticeRange!.upperBound...]
            .firstIndex(of: 0x0A)
            .map { probe.output.index(after: $0) }
            ?? probe.output.endIndex
        let outputAfterBurstNotice = probe.output.count - genericNoticeEnd
        precondition(
            outputAfterBurstNotice < 128 * 1024,
            "停止高速子进程后只允许有限的尾部输出进入界面"
        )
        probe.transport.send(Data(
            "printf 'BURST_%s_OK\\n' RECOVERED\n".utf8
        ))
        let recoveredAfterBurst = await probe.waitOutput(
            "BURST_RECOVERED_OK",
            timeout: 5
        )
        precondition(recoveredAfterBurst, "高速输出保护后 Shell 必须继续可用")
    }

    @MainActor
    private static func testRepeatedShutdown(root: URL) async throws {
        let probe = ShellProbe(configuration: makeConfiguration(home: root))
        probe.start()
        let connected = await probe.wait {
            probe.transport.currentState.isConnected
        }
        precondition(connected)
        guard let pid = probe.transport.processIdentifier else {
            preconditionFailure("运行中的本地 Shell 必须有有效 PID")
        }
        probe.transport.disconnect()
        let reaped = await probe.wait(timeout: 5) {
            if kill(pid, 0) == 0 {
                return false
            }
            return errno == ESRCH
        }
        precondition(reaped, "关闭会话后本地 Shell 必须被回收，不能残留僵尸进程")
    }

    @MainActor
    private static func testImmediateTransportRelease(
        root: URL
    ) async throws {
        var childPID: pid_t = 0
        do {
            let probe = ShellProbe(configuration: makeConfiguration(home: root))
            probe.start()
            let connected = await probe.wait {
                probe.transport.currentState.isConnected
            }
            precondition(connected)
            guard let pid = probe.transport.processIdentifier else {
                preconditionFailure("运行中的本地 Shell 必须有有效 PID")
            }
            childPID = pid
            probe.transport.disconnect()
        }

        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if kill(childPID, 0) != 0, errno == ESRCH {
                return
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        preconditionFailure("会话对象立即释放时仍必须回收本地 Shell 进程")
    }
}

@MainActor
private final class ShellProbe {
    let transport: LocalShellTransport
    let emulator = TerminalEmulator()
    let workingDirectory: String
    private(set) var output = Data()
    private(set) var exits: [LocalShellExitStatus] = []

    init(configuration: LocalShellConfiguration) {
        transport = LocalShellTransport(configuration: configuration)
        workingDirectory = configuration.workingDirectory
        transport.eventHandler = { [weak self] event in
            guard let self else { return }
            switch event {
            case .received(let data, _):
                self.output.append(data)
                self.emulator.feed(data)
            case .exited(let status):
                self.exits.append(status)
            case .stateChanged, .sent, .error:
                break
            }
        }
    }

    func start() {
        transport.connect(to: .localShell)
    }

    func waitOutput(
        _ text: String,
        timeout: TimeInterval = 5
    ) async -> Bool {
        await wait(timeout: timeout) {
            String(decoding: self.output, as: UTF8.self).contains(text)
        }
    }

    func wait(
        timeout: TimeInterval = 5,
        _ condition: () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }
}
