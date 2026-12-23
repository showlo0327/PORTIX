import SwiftUI

struct TerminalWorkspaceView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: TerminalSession
    @ObservedObject var terminal: TerminalEmulator

    @State private var showsFind = false
    @State private var findText = ""
    @State private var findStatus = ""
    @State private var isControlMenuHovered = false
    @State private var isScrollMenuHovered = false

    init(session: TerminalSession) {
        self.session = session
        self.terminal = session.terminal
    }

    var body: some View {
        VStack(spacing: 0) {
            tabStrip
            Divider()
            contextBar
            if showsFind {
                Divider()
                findBar
            }
            Divider()
            ZStack(alignment: .bottomTrailing) {
                Color(nsColor: TerminalTheme.workspaceBackground)

                TerminalTextView(
                    attributedText: terminal.display,
                    selectedRange: terminal.selectedRange,
                    cursor: terminal.cursorSnapshot,
                    applicationCursorKeys: terminal.applicationCursorKeys,
                    isCursorVisible: terminal.isCursorVisible,
                    inputEnabled: session.connectionState.isConnected,
                    inputConfiguration: .console,
                    onInput: { data in
                        _ = session.sendTerminalInput(data)
                    },
                    scrollState: $session.scrollState,
                    scrollRevision: terminal.scrollRevision
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottomTrailing) {
                    scrollStatusOverlay
                        .padding(BCSpace.x4)
                }
                .clipShape(
                    RoundedRectangle(
                        cornerRadius: BCRadius.canvas,
                        style: .continuous
                    )
                )
                .overlay {
                    RoundedRectangle(
                        cornerRadius: BCRadius.canvas,
                        style: .continuous
                    )
                    .strokeBorder(
                        Color(nsColor: TerminalTheme.canvasBorder),
                        lineWidth: 1
                    )
                }
                .padding(BCSpace.x3)

                if terminal.display.length == 0 {
                    connectionHintOverlay
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(BCColor.window)
        .toolbar {
            if #available(macOS 26.0, *) {
                ToolbarSpacer(.flexible)
            }
            ToolbarItem(placement: .primaryAction) {
                SessionLogToolbarMenu(session: session)
                    .environmentObject(model)
            }
        }
        .onChange(of: model.terminalFindRequestID) { _, _ in
            showsFind = true
        }
        .alert(
            "关闭已连接的会话？",
            isPresented: closeConfirmationBinding,
            presenting: model.sessionPendingClose
        ) { _ in
            Button("取消", role: .cancel) {
                model.cancelClosePendingTab()
            }
            Button("断开并关闭", role: .destructive) {
                model.confirmClosePendingTab()
            }
        } message: { tab in
            Text("“\(tab.title)”仍处于连接状态。关闭后将断开设备连接并停止该会话日志。")
        }
    }

    @ViewBuilder
    private var connectionHintOverlay: some View {
        switch session.connectionState {
        case .disconnected:
            VStack(spacing: 6) {
                Image(systemName: "cable.connector")
                    .font(.system(size: 22, weight: .regular))
                Text("未连接设备")
                    .font(BCFont.primaryMedium)
                Text("选择设备并连接后，可直接在终端画布中输入命令")
                    .font(BCFont.caption)
            }
            .foregroundStyle(BCColor.secondaryText)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .resolvingSDP, .openingRFCOMM:
            VStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(ConnectionPresentation(state: session.connectionState).title)
                    .font(BCFont.status)
                    .foregroundStyle(BCColor.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .failed:
            VStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 20, weight: .regular))
                Text("连接失败")
                    .font(BCFont.primaryMedium)
                Text("可通过“连接”菜单重新连接，或关闭此标签页后重试")
                    .font(BCFont.caption)
            }
            .foregroundStyle(BCColor.secondaryText)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .connected, .disconnecting:
            EmptyView()
        }
    }

    private var tabStrip: some View {
        HStack(spacing: BCSpace.x1) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(model.tabs) { tab in
                        TerminalTabChip(
                            session: tab,
                            isActive: tab.id == model.activeTabID,
                            select: { model.selectTab(tab) },
                            close: { model.requestCloseTab(tab) }
                        )
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, BCSpace.x2)
        .frame(height: BCMetrics.tabBar)
        .background(BCColor.window)
    }

    private var contextBar: some View {
        HStack(spacing: BCSpace.x2) {
            BCTextButton(
                systemImage: "magnifyingglass",
                title: "查找",
                help: "查找（⌘F）",
                isActive: showsFind
            ) {
                toggleFind()
            }

            BCTextButton(
                systemImage: "doc.on.doc",
                title: "复制全部",
                help: "复制全部终端内容（⇧⌘C）"
            ) {
                terminal.copyAllToPasteboard()
            }

            BCTextButton(
                systemImage: "eraser",
                title: "清屏",
                help: "清屏（⌘K）"
            ) {
                session.clearTerminal()
            }

            Divider()
                .frame(height: 16)

            controlCharactersMenu
            scrollControlMenu

            Spacer(minLength: 0)
        }
        .padding(.horizontal, BCSpace.x2)
        .frame(height: BCMetrics.contextBar)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BCColor.control)
    }

    private var closeConfirmationBinding: Binding<Bool> {
        Binding(
            get: { model.sessionPendingClose != nil },
            set: { isPresented in
                if !isPresented {
                    model.cancelClosePendingTab()
                }
            }
        )
    }

    private var controlCharactersMenu: some View {
        Menu {
            Button("Ctrl+C（0x03）") {
                _ = session.sendTerminalInput(Data([0x03]))
            }
            Button("Ctrl+D（0x04）") {
                _ = session.sendTerminalInput(Data([0x04]))
            }
            Button("Ctrl+Z（0x1A）") {
                _ = session.sendTerminalInput(Data([0x1A]))
            }
            Divider()
            Button("ESC（0x1B）") {
                _ = session.sendTerminalInput(Data([0x1B]))
            }
            Button("TAB（0x09）") {
                _ = session.sendTerminalInput(Data([0x09]))
            }
        } label: {
            BCToolbarTextLabel(
                systemImage: "keyboard",
                title: "快捷键",
                isEnabled: session.canSend
            )
            .background(
                isControlMenuHovered && session.canSend ? BCColor.subtleHover : Color.clear,
                in: RoundedRectangle(cornerRadius: BCRadius.control)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(!session.canSend)
        .onHover { isControlMenuHovered = $0 }
        .help("发送控制字符快捷键")
        .accessibilityLabel("快捷键")
    }

    private var scrollControlMenu: some View {
        Menu {
            Button {
                session.followLatest()
            } label: {
                Label(
                    session.scrollState == .following
                        ? "自动跟随已开启"
                        : "回到底部并自动跟随",
                    systemImage: session.scrollState == .following
                        ? "checkmark"
                        : "arrow.down.to.line"
                )
            }
            .disabled(session.scrollState == .following)

            Divider()

            Button {
                session.toggleScrollPause()
            } label: {
                Label(
                    session.scrollState == .paused ? "恢复显示" : "暂停显示",
                    systemImage: session.scrollState == .paused ? "play.fill" : "pause.fill"
                )
            }
        } label: {
            BCToolbarTextLabel(
                systemImage: scrollSymbol,
                title: "自动跟随",
                isActive: session.scrollState == .following
            )
            .background(
                isScrollMenuHovered ? BCColor.subtleHover : Color.clear,
                in: RoundedRectangle(cornerRadius: BCRadius.control)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { isScrollMenuHovered = $0 }
        .help(scrollHelp)
        .accessibilityLabel("自动跟随")
    }

    @ViewBuilder
    private var scrollStatusOverlay: some View {
        switch session.scrollState {
        case .following:
            EmptyView()
        case .detached:
            Button {
                session.followLatest()
            } label: {
                Label("回到底部", systemImage: "arrow.down")
                    .font(BCFont.caption)
                    .foregroundStyle(BCColor.primaryText)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(BCColor.control, in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(BCColor.separator.opacity(0.65), lineWidth: 0.5)
                    }
            }
            .buttonStyle(.plain)
            .help("回到最新输出并恢复自动跟随")

        case .paused:
            HStack(spacing: BCSpace.x2) {
                Label("显示已暂停", systemImage: "pause.fill")
                    .font(BCFont.caption)
                    .foregroundStyle(.orange)
                Button("恢复显示") {
                    session.resumeScrollDisplay()
                }
                .buttonStyle(.plain)
                .font(BCFont.caption.weight(.medium))
                .foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(BCColor.control, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(BCColor.separator.opacity(0.65), lineWidth: 0.5)
            }
            .help("暂停只冻结显示位置；终端接收和日志仍继续。恢复后回到最新输出。")
        }
    }

    private var scrollSymbol: String {
        switch session.scrollState {
        case .following: return "arrow.down.to.line"
        case .detached: return "arrow.down.to.line.circle"
        case .paused: return "pause.circle.fill"
        }
    }

    private var scrollHelp: String {
        switch session.scrollState {
        case .following: return "自动跟随已开启"
        case .detached: return "已离开底部，自动跟随暂停"
        case .paused: return "显示已暂停，终端接收与日志继续"
        }
    }

    private var findBar: some View {
        HStack(spacing: BCSpace.x2) {
            TextField("在当前终端内容中查找", text: $findText)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .onSubmit { find(backwards: false) }

            BCIconButton(
                systemImage: "chevron.up",
                help: "上一个"
            ) {
                find(backwards: true)
            }

            BCIconButton(
                systemImage: "chevron.down",
                help: "下一个"
            ) {
                find(backwards: false)
            }

            if !findStatus.isEmpty {
                Text(findStatus)
                    .font(BCFont.caption)
                    .foregroundStyle(BCColor.secondaryText)
            }

            BCIconButton(
                systemImage: "xmark",
                help: "关闭查找"
            ) {
                showsFind = false
                findText = ""
                findStatus = ""
            }
        }
        .padding(.horizontal, BCSpace.x3)
        .frame(height: BCMetrics.tabBar)
        .background(BCColor.control)
    }

    private func toggleFind() {
        showsFind.toggle()
        if !showsFind {
            findText = ""
            findStatus = ""
        }
    }

    private func find(backwards: Bool) {
        guard !findText.isEmpty else {
            findStatus = ""
            return
        }
        findStatus = terminal.findNext(query: findText, backwards: backwards) ? "已找到" : "未找到"
    }
}

private struct TerminalTabChip: View {
    @ObservedObject var session: TerminalSession
    let isActive: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var isHovered = false
    @State private var isCloseHovered = false

    var body: some View {
        HStack(spacing: 6) {
            Button(action: select) {
                HStack(spacing: 6) {
                    Image(systemName: session.connectionState.symbolName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(stateColor)
                    Text(session.title)
                        .font(.system(size: 12, weight: isActive ? .semibold : .regular))
                        .foregroundStyle(BCColor.primaryText)
                        .lineLimit(1)
                        .frame(maxWidth: 124, alignment: .leading)
                    if session.logger.isLogging {
                        Circle()
                            .fill(session.logger.isPaused ? Color.orange : Color.red)
                            .frame(width: 6, height: 6)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(
                        isCloseHovered ? BCColor.primaryText : BCColor.secondaryText
                    )
                    .frame(width: 16, height: 16)
                    .background(
                        isCloseHovered ? BCColor.subtleHover : Color.clear,
                        in: RoundedRectangle(cornerRadius: BCRadius.tag)
                    )
            }
            .buttonStyle(.plain)
            .opacity(isActive || isHovered || isCloseHovered ? 1 : 0.4)
            .onHover { isCloseHovered = $0 }
            .help("关闭会话")
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(
            (isActive || isHovered) ? BCColor.primaryText.opacity(isActive ? 0.08 : 0.045) : Color.clear,
            in: RoundedRectangle(cornerRadius: BCRadius.control)
        )
        .overlay(alignment: .bottom) {
            if isActive {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(height: 2)
                    .padding(.horizontal, 8)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("关闭标签页") { close() }
        }
    }

    private var stateColor: Color {
        switch session.connectionState {
        case .connected: return .green
        case .failed: return .red
        case .resolvingSDP, .openingRFCOMM: return .orange
        default: return BCColor.secondaryText
        }
    }
}
