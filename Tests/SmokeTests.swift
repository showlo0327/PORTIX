import AppKit
import Foundation
import SwiftUI

@main
struct PORTIXSmokeTests {
    @MainActor
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PORTIXSmoke-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try testDatabase(root: root)
        try testLogFolderStore(root: root)
        try await testLogger(root: root)
        await testTerminal()
        testRemoteConnectionDraft()
        testTerminalInput()
        testTerminalTheme()
        await testScrollCoordinator()
        print("PORTIX smoke tests passed.")
    }

    private static func testDatabase(root: URL) throws {
        let database = try Database(fileURL: root.appendingPathComponent("test.sqlite3"))
        let groups = try database.loadGroups()
        precondition(groups.count == 5, "应自动创建五个默认分组")

        let core = try XCTUnwrap(groups.first(where: { $0.name == "核心交换机" }))
        let other = try XCTUnwrap(groups.first(where: { $0.name == "其他设备" }))
        let device = try database.addDevice(
            name: "WF610Pro 测试",
            address: "aa-bb-cc-dd-ee-ff",
            groupID: core.id
        )
        precondition(device.address == "AA:BB:CC:DD:EE:FF", "地址应规范化为大写")

        try database.setFavorite(address: device.address, isFavorite: true)
        var updated = try XCTUnwrap(database.loadDevices().first)
        updated.notes = "核心机房 Console"
        try database.saveDevice(updated)
        try database.updateLastConnected(address: device.address, date: Date())

        let restored = try XCTUnwrap(database.loadDevices().first)
        precondition(restored.isFavorite)
        precondition(restored.notes == "核心机房 Console")
        precondition(restored.lastConnectedAt != nil)

        try database.deleteGroup(id: core.id)
        let moved = try XCTUnwrap(database.loadDevices().first)
        precondition(moved.groupID == other.id, "删除分组后设备应迁移到其他设备")

        let started = Date()
        try database.insertLogHistory(
            path: "/tmp/sample.log",
            deviceAddress: device.address,
            deviceName: device.name,
            startedAt: started
        )
        let history = try database.loadLogHistory()
        precondition(history.count == 1)
        precondition(history.first?.deviceAddress == device.address)
    }

    private static func testLogFolderStore(root: URL) throws {
        let suiteName = "PORTIXSmoke.LogFolderStore.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let defaultFolder = root.appendingPathComponent("Downloads", isDirectory: true)
        let customFolder = root.appendingPathComponent("CustomLogs", isDirectory: true)
        try FileManager.default.createDirectory(at: defaultFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: customFolder, withIntermediateDirectories: true)

        let store = LogFolderStore(defaults: defaults)
        precondition(
            store.load(defaultURL: defaultFolder).standardizedFileURL.path
                == defaultFolder.standardizedFileURL.path
        )

        store.save(customFolder)
        let restored = store.load(defaultURL: defaultFolder)
        precondition(
            restored.resolvingSymlinksInPath().path
                == customFolder.resolvingSymlinksInPath().path
        )

        store.clear()
        precondition(
            store.load(defaultURL: defaultFolder).standardizedFileURL.path
                == defaultFolder.standardizedFileURL.path
        )
    }

    @MainActor
    private static func testLogger(root: URL) async throws {
        let logs = root.appendingPathComponent("Logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let logger = SessionLogger()
        let fileURL = try XCTUnwrap(logger.start(
            deviceName: "WF610Pro",
            deviceAddress: "AA:BB:CC:DD:EE:FF",
            folder: logs
        ))
        precondition(fileURL.pathExtension == "log")
        let generatedName = fileURL.deletingPathExtension().lastPathComponent
        precondition(generatedName.hasPrefix("WF610Pro_"))
        let generatedTimestamp = String(generatedName.dropFirst("WF610Pro_".count))
        let timestampCharacters = Array(generatedTimestamp)
        precondition(timestampCharacters.count == 15)
        precondition(timestampCharacters[8] == "_")
        let initialContent = try readLog(fileURL)
        precondition(initialContent.isEmpty)

        logger.recordOutput(
            Data("\u{1B}[32m[Server-Switch]\u{1B}[0m".utf8),
            timestamp: Date()
        )
        try await waitForLog(fileURL, toEqual: "[Server-Switch]")

        logger.recordInput(Data("display vers".utf8), timestamp: Date())
        logger.recordOutput(Data("display vers".utf8), timestamp: Date())
        logger.recordInput(Data([0x7F]), timestamp: Date())
        logger.recordOutput(Data("\u{08} \u{08}sion".utf8), timestamp: Date())
        let editedCommand = "[Server-Switch]display version"
        try await waitForLog(fileURL, toEqual: editedCommand)

        logger.recordInput(Data("\r\n".utf8), timestamp: Date())
        logger.recordOutput(Data("\r\n".utf8), timestamp: Date())
        let pagerSpaces = String(repeating: " ", count: 42)
        logger.recordOutput(Data(
            (
                "vlan 23\r\n" +
                " description XSKY\r\n" +
                " ---- More ----\u{1B}[42D" +
                pagerSpaces +
                "\u{1B}[42Dname MZ\r\n"
            ).utf8
        ), timestamp: Date())
        let afterPager = editedCommand + "\n" +
            "vlan 23\n" +
            " description XSKY\n" +
            "name MZ\n"
        try await waitForLog(fileURL, toEqual: afterPager)

        logger.recordInput(Data("Secret123\r\n".utf8), timestamp: Date())
        logger.recordOutput(Data("Secret123\r\n".utf8), timestamp: Date())
        logger.recordOutput(Data("Login successful\r\n".utf8), timestamp: Date())
        let beforePause = afterPager + "Secret123\nLogin successful\n"
        try await waitForLog(fileURL, toEqual: beforePause)

        logger.pause()
        logger.recordInput(Data("ignored\r\n".utf8), timestamp: Date())
        logger.recordOutput(Data("ignored\r\n".utf8), timestamp: Date())
        try await Task.sleep(for: .milliseconds(100))
        let pausedContent = try readLog(fileURL)
        precondition(pausedContent == beforePause)

        logger.resume()
        logger.recordOutput(Data("after-pause\r\n".utf8), timestamp: Date())
        let expected = beforePause + "after-pause\n"
        try await waitForLog(fileURL, toEqual: expected)
        logger.stop()
        try await Task.sleep(for: .milliseconds(80))

        let content = try readLog(fileURL)
        precondition(content == expected)
        precondition(!content.contains("HEX"))
        precondition(!content.contains("TX"))
        precondition(!content.contains("RX"))
        precondition(!content.contains("PORTIX Session Log"))
        precondition(!content.contains("\\r\\n"))
        precondition(!content.contains("\u{1B}"))
        precondition(!content.contains("<interactive input redacted>"))
        precondition(!content.contains("Transport:"))
        precondition(logger.recordCount >= 8)
        precondition(logger.lastError == nil)
    }

    @MainActor
    private static func testTerminal() async {
        let terminal = TerminalEmulator()
        terminal.feed(Data("\u{1B}[31mERR\u{1B}[0m\r\nOK".utf8))
        try? await Task.sleep(for: .milliseconds(80))
        precondition(terminal.display.string.contains("ERR"))
        precondition(terminal.display.string.contains("OK"))
        precondition(terminal.cursorSnapshot == TerminalCursorSnapshot(
            lineIndex: 1,
            column: 2,
            utf16Offset: 6
        ))

        terminal.feed(Data("HEX-BYTES".utf8))
        try? await Task.sleep(for: .milliseconds(80))
        precondition(terminal.display.string == "ERR\nOKHEX-BYTES")
        precondition(!terminal.display.string.contains("48 45 58 2D 42 59 54 45 53"))
        precondition(terminal.cursorSnapshot.lineIndex == 1)
        precondition(terminal.cursorSnapshot.column == 11)
        precondition(terminal.cursorSnapshot.utf16Offset == 15)

        terminal.feed(Data("\u{1B}[?1h\u{1B}[?25l".utf8))
        try? await Task.sleep(for: .milliseconds(80))
        precondition(terminal.applicationCursorKeys)
        precondition(!terminal.isCursorVisible)
        terminal.feed(Data("\u{1B}[?1l\u{1B}[?25h".utf8))
        try? await Task.sleep(for: .milliseconds(80))
        precondition(!terminal.applicationCursorKeys)
        precondition(terminal.isCursorVisible)

        let found = terminal.findNext(query: "ERR")
        precondition(found)
        precondition(terminal.selectedRange.length == 3)

        terminal.clear()
        precondition(terminal.display.length == 0)
        precondition(terminal.cursorSnapshot.utf16Offset == 0)
        precondition(terminal.findNext(query: "ERR") == false)

        let editor = TerminalEmulator()
        editor.feed(Data("abc\rXY\u{08}Z".utf8))
        try? await Task.sleep(for: .milliseconds(80))
        precondition(editor.display.string == "XZc")
        precondition(editor.cursorSnapshot.column == 2)
        precondition(editor.cursorSnapshot.utf16Offset == 2)
    }

    private static func testTerminalInput() {
        let configuration = TerminalInputConfiguration.console
        precondition(
            TerminalInputEncoder.bytes(for: .returnKey, configuration: configuration)
                == Data([0x0D, 0x0A])
        )
        precondition(TerminalInputEncoder.bytes(for: .tab) == Data([0x09]))
        precondition(
            TerminalInputEncoder.bytes(for: .backspace, configuration: configuration)
                == Data([0x7F])
        )
        precondition(TerminalInputEncoder.bytes(for: .escape) == Data([0x1B]))
        precondition(TerminalInputEncoder.controlByte(for: "c") == 0x03)
        precondition(TerminalInputEncoder.controlByte(for: "D") == 0x04)
        precondition(TerminalInputEncoder.controlByte(for: "z") == 0x1A)
        precondition(
            TerminalInputEncoder.bytes(for: .arrow(.up)) == Data([0x1B, 0x5B, 0x41])
        )
        precondition(
            TerminalInputEncoder.bytes(for: .arrow(.down)) == Data([0x1B, 0x5B, 0x42])
        )
        precondition(
            TerminalInputEncoder.bytes(for: .arrow(.right)) == Data([0x1B, 0x5B, 0x43])
        )
        precondition(
            TerminalInputEncoder.bytes(for: .arrow(.left)) == Data([0x1B, 0x5B, 0x44])
        )
        precondition(
            TerminalInputEncoder.bytes(
                for: .arrow(.up),
                applicationCursorKeys: true
            ) == Data([0x1B, 0x4F, 0x41])
        )
        precondition(
            TerminalInputEncoder.pastedBytes(from: "one\r\ntwo\rthree\n", configuration: configuration)
                == Data("one\r\ntwo\r\nthree\r\n".utf8)
        )
    }

    private static func testRemoteConnectionDraft() {
        var draft = RemoteConnectionDraft()
        precondition(draft.selectedProtocol == .ssh)
        precondition(draft.portText == "22")
        precondition(draft.parsedPort == 22)
        precondition(!draft.canConnect, "空主机地址不能连接")

        draft.portText = "2222"
        draft.selectProtocol(.telnet)
        precondition(draft.portText == "23")
        precondition(draft.parsedPort == 23)

        draft.portText = "2323"
        draft.selectProtocol(.telnet)
        precondition(draft.portText == "2323", "重复选择同一协议不应覆盖手动端口")

        draft.selectProtocol(.ssh)
        precondition(draft.portText == "22")

        draft.portText = "0"
        precondition(!draft.isPortValid)
        draft.portText = "65536"
        precondition(!draft.isPortValid)
        draft.portText = "65535"
        precondition(draft.isPortValid)
        draft.host = "  switch.example.com  "
        precondition(draft.trimmedHost == "switch.example.com")
        precondition(draft.canConnect)
    }

    @MainActor
    private static func testTerminalTheme() {
        let aqua = NSAppearance(named: .aqua)!
        let dark = NSAppearance(named: .darkAqua)!
        let lightBackground = resolved(TerminalTheme.background, in: aqua)
        let darkBackground = resolved(TerminalTheme.background, in: dark)
        let lightForeground = resolved(TerminalTheme.foreground, in: aqua)
        let darkForeground = resolved(TerminalTheme.foreground, in: dark)
        let lightWorkspace = resolved(TerminalTheme.workspaceBackground, in: aqua)
        let darkWorkspace = resolved(TerminalTheme.workspaceBackground, in: dark)

        precondition(lightBackground.brightnessComponent > darkBackground.brightnessComponent + 0.5)
        precondition(lightForeground.brightnessComponent < 0.3)
        precondition(darkForeground.brightnessComponent > 0.75)
        precondition(lightBackground.brightnessComponent > lightWorkspace.brightnessComponent + 0.05)
        precondition(darkBackground.brightnessComponent < darkWorkspace.brightnessComponent - 0.03)
    }

    @MainActor
    private static func resolved(_ color: NSColor, in appearance: NSAppearance) -> NSColor {
        var resolvedColor: NSColor?
        appearance.performAsCurrentDrawingAppearance {
            resolvedColor = color.usingColorSpace(.sRGB)
        }
        return resolvedColor!
    }

    @MainActor
    private static func testScrollCoordinator() async {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 220))
        scrollView.hasVerticalScroller = true
        scrollView.contentView.postsBoundsChangedNotifications = true

        let textView = TerminalCanvasTextView()
        textView.frame = NSRect(x: 0, y: 0, width: 420, height: 220)
        textView.isEditable = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.string = (0..<600)
            .map { "line \($0) — PORTIX scroll coordinator" }
            .joined(separator: "\n")

        if let container = textView.textContainer,
           let layoutManager = textView.layoutManager {
            layoutManager.ensureLayout(for: container)
            let used = layoutManager.usedRect(for: container)
            textView.setFrameSize(NSSize(
                width: max(420, used.width + 32),
                height: max(220, used.height + 28)
            ))
        }
        scrollView.documentView = textView
        scrollView.layoutSubtreeIfNeeded()

        var scrollState = TerminalScrollState.following
        let binding = Binding(
            get: { scrollState },
            set: { scrollState = $0 }
        )
        let coordinator = TerminalTextView.Coordinator()
        coordinator.attach(
            scrollView: scrollView,
            textView: textView,
            scrollState: binding
        )

        coordinator.scrollToBottom(scrollView)
        await Task.yield()
        precondition(scrollView.contentView.bounds.origin.y > 0)

        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        await Task.yield()
        precondition(scrollState == .detached, "手动向上滚动后应暂停自动跟随")

        coordinator.scrollToBottom(scrollView)
        await Task.yield()
        precondition(scrollState == .following, "回到底部后应恢复自动跟随")

        scrollState = .paused
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        await Task.yield()
        precondition(scrollState == .paused, "显式暂停不应被滚动手势解除")
        coordinator.scrollToBottom(scrollView)
        await Task.yield()
        precondition(scrollState == .paused, "暂停状态下到达底部仍应等待恢复显示")
        withExtendedLifetime(coordinator) {}
    }

    private enum SmokeError: Error {
        case missing(String)
    }

    private static func readLog(_ url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    private static func waitForLog(
        _ url: URL,
        toEqual expected: String
    ) async throws {
        for _ in 0..<30 {
            if try readLog(url) == expected {
                return
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        let actual = try readLog(url)
        precondition(
            actual == expected,
            "日志内容不匹配\nexpected: \(expected.debugDescription)\nactual: \(actual.debugDescription)"
        )
    }

    private static func XCTUnwrap<T>(_ value: T?) throws -> T {
        guard let value else { throw SmokeError.missing("测试值不存在") }
        return value
    }
}
