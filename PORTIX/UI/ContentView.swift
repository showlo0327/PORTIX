import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    @State private var isSidebarVisible = true
    @State private var sidebarWidth = PortixMetrics.sidebarDefaultWidth
    @State private var terminalViewportMetrics: TerminalViewportMetrics?
    @State private var isAddConnectionMenuPresented = false
    @State private var isMoreMenuPresented = false
    @State private var isThemeMenuPresented = false
    @State private var isSessionLogMenuPresented = false
    @State private var isSettingsPresented = false
    @State private var settingsFollowUp: SettingsFollowUp?

    private let sidebarWidthRange = PortixMetrics.sidebarMinWidth...PortixMetrics.sidebarMaxWidth

    var body: some View {
        ZStack(alignment: .topLeading) {
            shellContent

            if (isAddConnectionMenuPresented && isSidebarVisible)
                || isMoreMenuPresented
                || isThemeMenuPresented
                || isSessionLogMenuPresented {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        dismissTopBarMenus()
                    }
                    .zIndex(50)
                    .accessibilityHidden(true)
            }

            if isAddConnectionMenuPresented && isSidebarVisible {
                AddConnectionMenu(
                    connectBluetooth: connectBluetoothFromMenu,
                    connectRemote: connectRemoteFromMenu
                )
                .frame(width: max(120, sidebarWidth - 24))
                .padding(.leading, PortixSpacing.x3)
                .padding(.top, PortixMetrics.topBarHeight + 60)
                .zIndex(51)
            }

            if isMoreMenuPresented {
                AppMoreMenuContent(
                    session: model.activeSession,
                    dismiss: { isMoreMenuPresented = false }
                )
                .frame(width: 236)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, PortixMetrics.topBarHorizontalPadding)
                .padding(.top, PortixMetrics.topBarHeight + 6)
                .zIndex(52)
            }

            if isThemeMenuPresented {
                AppThemeMenuContent {
                    isThemeMenuPresented = false
                }
                .frame(width: 188)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 84)
                .padding(.top, PortixMetrics.topBarHeight + 6)
                .zIndex(52)
            }

            if isSessionLogMenuPresented, let session = model.activeSession {
                SessionLogMenuContent(session: session) {
                    isSessionLogMenuPresented = false
                }
                .frame(width: 220)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 156)
                .padding(.top, PortixMetrics.topBarHeight + 6)
                .zIndex(52)
            }
        }
        .background(PortixColors.background)
        .background(WindowChromeConfigurator())
        .ignoresSafeArea(.container, edges: .top)
        .onReceive(NotificationCenter.default.publisher(
            for: .portixShowSettings
        )) { _ in
            showSettings()
        }
        .sheet(isPresented: $model.isLogSettingsPresented) {
            LogSettingsView()
                .environmentObject(model)
        }
        .sheet(isPresented: $model.isLogHistoryPresented) {
            LogHistoryView()
                .environmentObject(model)
        }
        .sheet(
            isPresented: $isSettingsPresented,
            onDismiss: openSettingsFollowUp
        ) {
            SettingsView(
                openLogSettings: {
                    settingsFollowUp = .logSettings
                    isSettingsPresented = false
                },
                openLogHistory: {
                    settingsFollowUp = .logHistory
                    isSettingsPresented = false
                }
            )
        }
        .sheet(isPresented: $model.isRemoteConnectionPresented) {
            SSHHostEditorView(
                manager: model.sshHostManager,
                context: SSHHostEditorContext(mode: .add)
            )
        }
        .sheet(item: $model.sshOneTimePasswordPrompt) { prompt in
            SSHOneTimePasswordPromptView(prompt: prompt)
                .environmentObject(model)
        }
        .sheet(item: $model.sshHostKeyPrompt) { prompt in
            SSHHostKeyPromptView(prompt: prompt)
                .environmentObject(model)
        }
        .sheet(item: pairingBinding) { request in
            PairingPromptView(request: request, browser: model.browser)
        }
        .portixDialogOverlay(isPresented: model.errorMessage != nil) {
            PortixAlertDialog(
                title: "操作未完成",
                message: model.errorMessage ?? ""
            ) {
                model.errorMessage = nil
            }
        }
    }

    private var shellContent: some View {
        VStack(spacing: 0) {
            AppTopBar(
                isSidebarVisible: isSidebarVisible,
                moreMenuPresented: $isMoreMenuPresented,
                themeMenuPresented: $isThemeMenuPresented,
                sessionLogMenuPresented: $isSessionLogMenuPresented,
                toggleSidebar: toggleSidebar,
                showSettings: showSettings
            )

            HStack(spacing: 0) {
                if isSidebarVisible {
                    DeviceSidebar(
                        addConnectionMenuPresented: $isAddConnectionMenuPresented
                    )
                        .frame(width: sidebarWidth)
                        .overlay(alignment: .trailing) {
                            SidebarResizeHandle(
                                width: $sidebarWidth,
                                range: sidebarWidthRange
                            )
                            .offset(x: PortixMetrics.sidebarResizeHitWidth / 2)
                        }
                        .zIndex(1)
                }

                detailView
                    .frame(minWidth: 600, maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            AppStatusBar(viewportMetrics: terminalViewportMetrics)
        }
    }

    private func toggleSidebar() {
        dismissTopBarMenus()
        isSidebarVisible.toggle()
    }

    private func showSettings() {
        dismissTopBarMenus()
        isSettingsPresented = true
    }

    private func openSettingsFollowUp() {
        guard let settingsFollowUp else { return }
        self.settingsFollowUp = nil
        switch settingsFollowUp {
        case .logSettings:
            model.isLogSettingsPresented = true
        case .logHistory:
            model.refreshLogHistory()
            model.isLogHistoryPresented = true
        }
    }

    private func dismissTopBarMenus() {
        isAddConnectionMenuPresented = false
        isMoreMenuPresented = false
        isThemeMenuPresented = false
        isSessionLogMenuPresented = false
    }

    private func connectBluetoothFromMenu() {
        isAddConnectionMenuPresented = false
        DispatchQueue.main.async {
            model.connectBluetoothAdapter()
        }
    }

    private func connectRemoteFromMenu() {
        isAddConnectionMenuPresented = false
        DispatchQueue.main.async {
            model.ensureUnifiedGroupsForSSH()
            model.isRemoteConnectionPresented = true
        }
    }

    @ViewBuilder
    private var detailView: some View {
        if model.sidebarMode == .ssh {
            SSHHostDetailView(
                manager: model.sshHostManager,
                connect: { host in
                    model.requestSSHConnection(to: host)
                }
            )
        } else if let session = model.activeSession {
            TerminalWorkspaceView(
                session: session,
                viewportMetrics: $terminalViewportMetrics
            )
                .id(session.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label("没有终端", systemImage: "terminal")
            } description: {
                Text("新建本地终端，或通过“添加连接”选择远程设备。")
            } actions: {
                PortixPrimaryButton(
                    title: "新建本地终端",
                    systemImage: "terminal.badge.plus"
                ) {
                    _ = model.newLocalShellSession()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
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

private enum SettingsFollowUp {
    case logSettings
    case logHistory
}
