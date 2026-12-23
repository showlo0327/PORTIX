import AppKit
import SwiftUI

@main
struct PORTIXApp: App {
    @StateObject private var model = AppModel()

    init() {
        switch ProcessInfo.processInfo.environment["PORTIX_APPEARANCE"] {
        case "dark":
            NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        case "light":
            NSApplication.shared.appearance = NSAppearance(named: .aqua)
        default:
            break
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 980, minHeight: 620)
                .onReceive(NotificationCenter.default.publisher(
                    for: NSApplication.willTerminateNotification
                )) { _ in
                    model.shutdown()
                }
        }
        .defaultSize(width: 1_280, height: 800)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("关于 PORTIX") {
                    let credits = NSAttributedString(
                        string: "Professional Network Terminal",
                        attributes: [
                            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                            .foregroundColor: NSColor.secondaryLabelColor
                        ]
                    )
                    NSApplication.shared.orderFrontStandardAboutPanel(options: [
                        .applicationName: "PORTIX",
                        .applicationVersion: Bundle.main.object(
                            forInfoDictionaryKey: "CFBundleShortVersionString"
                        ) as? String ?? "1.3.0",
                        .credits: credits
                    ])
                }
            }
            CommandMenu("连接") {
                Button("连接所选设备") { model.connectSelected() }
                    .keyboardShortcut(.return, modifiers: [.command])
                Button("断开") { model.disconnectActive() }
                    .keyboardShortcut(".", modifiers: [.command, .shift])
                Button("重新连接") { model.reconnectActive() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
            }
            CommandMenu("终端") {
                Button("查找…") {
                    model.terminalFindRequestID += 1
                }
                .keyboardShortcut("f", modifiers: [.command])
                Button("清屏") { model.activeSession?.clearTerminal() }
                    .keyboardShortcut("k", modifiers: .command)
                Button("复制全部") { model.activeSession?.terminal.copyAllToPasteboard() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                Button("开始 / 停止日志") { model.toggleLoggingForActiveSession() }
                    .keyboardShortcut("l", modifiers: [.command])
                Button("会话日志设置…") {
                    model.isLogSettingsPresented = true
                }
                .keyboardShortcut("l", modifiers: [.command, .option])
                Button("历史日志…") {
                    model.refreshLogHistory()
                    model.isLogHistoryPresented = true
                }
                .keyboardShortcut("h", modifiers: [.command, .shift])
            }
        }
    }
}
