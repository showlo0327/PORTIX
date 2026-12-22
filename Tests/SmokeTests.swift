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
        try await testLogger(root: root)
        await testTerminal()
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

    @MainActor
    private static func testLogger(root: URL) async throws {
        let logs = root.appendingPathComponent("Logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let logger = SessionLogger()
        let fileURL = try XCTUnwrap(logger.start(
            deviceName: "WF610Pro",
            deviceAddress: "AA:BB:CC:DD:EE:FF",
            folder: logs,
            format: .txt
        ))
        logger.append(direction: .rx, data: Data([0x03, 0x4F, 0x4B, 0x0D, 0x0A]))
        logger.append(direction: .tx, data: Data("show version\r\n".utf8))
        try await Task.sleep(for: .milliseconds(120))
        logger.stop()
        try await Task.sleep(for: .milliseconds(120))

        let content = try String(contentsOf: fileURL, encoding: .utf8)
        precondition(content.contains("Transport: Bluetooth Classic SPP / RFCOMM"))
        precondition(content.contains("RX 5B"))
        precondition(content.contains("\\x03OK\\r\\n"))
        precondition(content.contains("TX 14B"))
        precondition(content.contains("show version\\r\\n"))
        precondition(logger.lastError == nil)
    }

    @MainActor
    private static func testTerminal() async {
        let terminal = TerminalEmulator()
        terminal.feed(Data("\u{1B}[31mERR\u{1B}[0m\r\nOK".utf8))
        try? await Task.sleep(for: .milliseconds(80))
        precondition(terminal.display.string.contains("ERR"))
        precondition(terminal.display.string.contains("OK"))

        terminal.setDisplayMode(.hex)
        precondition(terminal.display.string.contains("45 52 52"))
        terminal.feed(Data("HEX-BYTES".utf8))
        try? await Task.sleep(for: .milliseconds(80))
        precondition(terminal.display.string.contains("48 45 58 2D 42 59 54 45 53"))
        terminal.setDisplayMode(.ascii)
        precondition(terminal.display.string.contains("HEX-BYTES"))

        let found = terminal.findNext(query: "ERR")
        precondition(found)
        precondition(terminal.selectedRange.length == 3)

        terminal.clear()
        precondition(terminal.display.length == 0)
        precondition(terminal.findNext(query: "ERR") == false)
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

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 220))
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

    private static func XCTUnwrap<T>(_ value: T?) throws -> T {
        guard let value else { throw SmokeError.missing("测试值不存在") }
        return value
    }
}
