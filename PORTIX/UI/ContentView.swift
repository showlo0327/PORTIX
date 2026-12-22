import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            if #available(macOS 15.0, *) {
                appShell
                    .toolbar(removing: .title)
            } else {
                appShell
            }
        }
    }

    private var appShell: some View {
        NavigationSplitView {
            DeviceSidebar(browser: model.browser)
                .navigationSplitViewColumnWidth(
                    min: BCMetrics.sidebarMin,
                    ideal: BCMetrics.sidebarIdeal,
                    max: BCMetrics.sidebarMax
                )
        } detail: {
            detailView
                .frame(minWidth: 600, maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar {
            if let session = model.activeSession {
                ToolbarItemGroup(placement: .primaryAction) {
                    ScanToolbarButton(browser: model.browser)
                        .environmentObject(model)
                    ConnectionToolbarButton(session: session)
                        .environmentObject(model)
                    ReconnectToolbarButton(session: session)
                        .environmentObject(model)
                    LoggingToolbarButton(session: session)
                        .environmentObject(model)
                    LoggingMoreToolbarMenu(session: session)
                        .environmentObject(model)
                }
            }
        }
        .inspector(isPresented: $model.isLogInspectorPresented) {
            if let session = model.activeSession {
                LogCenterView(session: session)
                    .environmentObject(model)
                    .inspectorColumnWidth(
                        min: BCMetrics.inspectorMin,
                        ideal: BCMetrics.inspectorIdeal,
                        max: BCMetrics.inspectorMax
                    )
            }
        }
        .sheet(isPresented: $model.isLogHistoryPresented) {
            LogHistoryView()
                .environmentObject(model)
        }
        .sheet(item: pairingBinding) { request in
            PairingPromptView(request: request, browser: model.browser)
        }
        .alert("PORTIX", isPresented: errorBinding) {
            Button("好", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    @ViewBuilder
    private var detailView: some View {
        if let session = model.activeSession {
            TerminalWorkspaceView(session: session)
                .id(session.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle("PORTIX")
        } else {
            ContentUnavailableView(
                "没有终端",
                systemImage: "terminal",
                description: Text("按 ⌘T 新建一个终端标签页。")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("PORTIX")
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )
    }

    private var pairingBinding: Binding<PairingRequest?> {
        Binding(
            get: { model.browser.pairingRequest },
            set: { newValue in
                if newValue == nil, model.browser.pairingRequest != nil {
                    model.browser.cancelPairing()
                }
            }
        )
    }
}

private struct ScanToolbarButton: View {
    @ObservedObject var browser: BluetoothBrowser

    var body: some View {
        Menu {
            Button(browser.isScanning ? "停止扫描" : "搜索蓝牙设备") {
                browser.toggleScan()
            }
            Button("系统蓝牙选择器…") {
                browser.presentSystemDeviceSelector()
            }
        } label: {
            Label(
                browser.isScanning ? "正在扫描" : "扫描",
                systemImage: browser.isScanning ? "stop.circle" : "antenna.radiowaves.left.and.right"
            )
        } primaryAction: {
            browser.toggleScan()
        }
        .help("搜索附近的经典蓝牙设备")
    }
}

private struct ConnectionToolbarButton: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: TerminalSession

    var body: some View {
        connectionAction
    }

    @ViewBuilder
    private var connectionAction: some View {
        switch session.connectionState {
        case .disconnected:
            Button {
                model.connectSelected()
            } label: {
                Label("连接", systemImage: "link")
            }
            .disabled(model.selectedPeer() == nil)
            .help("通过 SDP 和 RFCOMM 连接所选设备")

        case .resolvingSDP, .openingRFCOMM:
            Button {
                session.disconnect()
            } label: {
                Label("取消", systemImage: "xmark.circle")
            }
            .help("取消当前连接")

        case .connected, .disconnecting:
            Button {
                session.disconnect()
            } label: {
                Label("断开", systemImage: "link.badge.minus")
            }
            .disabled(session.connectionState == .disconnecting)
            .help("断开当前 RFCOMM 通道")

        case .failed:
            Button {
                if model.selectedPeer() != nil {
                    model.connectSelected()
                } else {
                    model.reconnectActive()
                }
            } label: {
                Label("重新连接", systemImage: "arrow.clockwise")
            }
            .disabled(model.selectedPeer() == nil && !session.canReconnect)
            .help("重新建立 RFCOMM 连接")
        }
    }
}

private struct ReconnectToolbarButton: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: TerminalSession

    var body: some View {
        Button {
            model.reconnectActive()
        } label: {
            Label("重新连接", systemImage: "arrow.clockwise")
        }
        .disabled(
            !session.canReconnect
                || session.connectionState.isConnected
                || session.connectionState.isBusy
        )
        .help("重新连接当前标签页上一次使用的设备")
    }
}

private struct LoggingToolbarButton: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: TerminalSession
    @ObservedObject var logger: SessionLogger

    init(session: TerminalSession) {
        self.session = session
        self.logger = session.logger
    }

    var body: some View {
        Button {
            model.toggleLoggingForActiveSession()
        } label: {
            Label(
                logger.isLogging ? "停止日志" : "开始日志",
                systemImage: logger.isLogging ? "stop.record" : "record.circle"
            )
        }
        .help(logger.isLogging ? "停止当前会话日志" : "开始记录原始 RFCOMM 数据")
    }
}

private struct LoggingMoreToolbarMenu: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: TerminalSession
    @ObservedObject var logger: SessionLogger

    init(session: TerminalSession) {
        self.session = session
        self.logger = session.logger
    }

    var body: some View {
        Menu {
            if logger.isLogging {
                Button(logger.isPaused ? "继续记录" : "暂停记录") {
                    logger.togglePause()
                }
                Divider()
            }
            Button("日志设置…") {
                model.isLogInspectorPresented = true
            }
            Button("历史日志…") {
                model.refreshLogHistory()
                model.isLogHistoryPresented = true
            }
        } label: {
            Label("更多", systemImage: "ellipsis")
        }
        .help("日志设置与历史")
    }
}
