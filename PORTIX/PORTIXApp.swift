import AppKit
import SwiftUI

@main
struct PORTIXApp: App {
    @StateObject private var coordinator = AppCoordinator()
    @StateObject private var themeStore = PortixThemeStore()

    var body: some Scene {
        WindowGroup {
            AppRootView()
                .environmentObject(coordinator)
                .environmentObject(coordinator.vaultSession)
                .environmentObject(themeStore)
                .preferredColorScheme(themeStore.mode.preferredColorScheme)
                .frame(minWidth: 980, minHeight: 620)
                .onReceive(NotificationCenter.default.publisher(
                    for: NSApplication.willTerminateNotification
                )) { _ in
                    coordinator.shutdown()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1_280, height: 800)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("关于 PORTIX") {
                    let credits = NSAttributedString(
                        string: "Super powered by 关耳同学 · Professional Network Terminal",
                        attributes: [
                            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                            .foregroundColor: NSColor.secondaryLabelColor
                        ]
                    )
                    NSApplication.shared.orderFrontStandardAboutPanel(options: [
                        .applicationName: "PORTIX",
                        .applicationVersion: Bundle.main.object(
                            forInfoDictionaryKey: "CFBundleShortVersionString"
                        ) as? String ?? "1.5.0",
                        .credits: credits
                    ])
                }
            }
            CommandGroup(replacing: .appSettings) {
                Button("设置…") {
                    NotificationCenter.default.post(
                        name: .portixShowSettings,
                        object: nil
                    )
                }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(coordinator.appModel == nil)
            }
            CommandMenu("连接") {
                Button("连接所选设备") {
                    coordinator.appModel?.connectSelected()
                }
                    .keyboardShortcut(.return, modifiers: [.command])
                    .disabled(
                        coordinator.appModel == nil
                            || coordinator.appModel?.sidebarMode != .bluetooth
                    )
                Button("断开") {
                    coordinator.appModel?.disconnectActive()
                }
                    .keyboardShortcut(".", modifiers: [.command, .shift])
                    .disabled(coordinator.appModel == nil)
                Button("重新连接") {
                    coordinator.appModel?.reconnectActive()
                }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(coordinator.appModel == nil)
            }
            CommandMenu("终端") {
                Button("查找…") {
                    coordinator.appModel?.terminalFindRequestID += 1
                }
                .keyboardShortcut("f", modifiers: [.command])
                .disabled(coordinator.appModel == nil)
                Button("清屏") {
                    coordinator.appModel?.activeSession?.clearTerminal()
                }
                    .keyboardShortcut("k", modifiers: .command)
                .disabled(coordinator.appModel == nil)
                Button("复制全部") {
                    coordinator.appModel?.activeSession?.terminal.copyAllToPasteboard()
                }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(coordinator.appModel == nil)
                Button("开始 / 停止日志") {
                    coordinator.appModel?.toggleLoggingForActiveSession()
                }
                    .keyboardShortcut("l", modifiers: [.command])
                .disabled(coordinator.appModel == nil)
                Button("会话日志设置…") {
                    coordinator.appModel?.isLogSettingsPresented = true
                }
                .keyboardShortcut("l", modifiers: [.command, .option])
                .disabled(coordinator.appModel == nil)
                Button("历史日志…") {
                    coordinator.appModel?.refreshLogHistory()
                    coordinator.appModel?.isLogHistoryPresented = true
                }
                .keyboardShortcut("h", modifiers: [.command, .shift])
                .disabled(coordinator.appModel == nil)
            }
        }
    }
}
