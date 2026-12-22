import SwiftUI

struct TerminalWorkspaceView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: TerminalSession
    @ObservedObject var terminal: TerminalEmulator
    @ObservedObject var logger: SessionLogger

    @State private var showsFind = false
    @State private var findText = ""
    @State private var findStatus = ""

    init(session: TerminalSession) {
        self.session = session
        self.terminal = session.terminal
        self.logger = session.logger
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

                VStack(spacing: 0) {
                    TerminalTextView(
                        attributedText: terminal.display,
                        selectedRange: terminal.selectedRange,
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
                    .padding(.horizontal, BCSpace.x3)
                    .padding(.top, BCSpace.x3)

                    Color.clear
                        .frame(height: BCMetrics.terminalBottomReserve)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                FloatingCommandBar(session: session)
                    .frame(maxWidth: BCMetrics.floatingCommandMaxWidth)
                    .padding(.horizontal, BCMetrics.floatingCommandInset)
                    .padding(.bottom, BCMetrics.floatingCommandInset)
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(BCColor.window)
        .onChange(of: model.terminalFindRequestID) { _, _ in
            showsFind = true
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
                            canClose: model.tabs.count > 1,
                            select: { model.selectTab(tab) },
                            close: { model.closeTab(tab) }
                        )
                    }
                }
            }
            BCIconButton(
                systemImage: "plus",
                help: "新建终端标签页（⌘T）"
            ) {
                model.newTab()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, BCSpace.x2)
        .frame(height: BCMetrics.tabBar)
        .background(BCColor.window)
    }

    private var contextBar: some View {
        ViewThatFits(in: .horizontal) {
            fullContextBar
                .fixedSize(horizontal: true, vertical: false)
            compactContextBar
        }
        .padding(.horizontal, BCSpace.x3)
        .frame(height: BCMetrics.contextBar)
        .frame(maxWidth: .infinity)
        .background(BCColor.control)
    }

    private var fullContextBar: some View {
        HStack(spacing: BCSpace.x2) {
            ConnectionStatusView(state: session.connectionState)
                .fixedSize(horizontal: true, vertical: false)
            if logger.isLogging {
                loggingIndicator(showText: true)
            }
            Spacer(minLength: BCSpace.x3)
            fullMetrics
            Divider()
                .frame(height: 16)
            displayPicker
            terminalActionButtons(includeCopyAndClear: true, includeInMoreMenu: false)
        }
    }

    private var compactContextBar: some View {
        HStack(spacing: BCSpace.x2) {
            ConnectionStatusView(state: session.connectionState, compact: true)
            if logger.isLogging {
                loggingIndicator(showText: false)
            }
            Spacer(minLength: BCSpace.x1)
            HStack(spacing: 8) {
                Text("RX \(session.rxBytes) B")
                Text("TX \(session.txBytes) B")
            }
            .font(BCFont.monospacedCounter)
            .foregroundStyle(BCColor.secondaryText)
            .fixedSize(horizontal: true, vertical: false)
            Divider()
                .frame(height: 16)
            displayPicker
            terminalActionButtons(includeCopyAndClear: false, includeInMoreMenu: true)
        }
    }

    private var fullMetrics: some View {
        HStack(spacing: BCSpace.x2) {
            HStack(spacing: 4) {
                Text("RX")
                    .foregroundStyle(BCColor.secondaryText)
                Text("\(session.rxBytes) B")
                    .foregroundStyle(BCColor.primaryText)
            }
            .font(BCFont.monospacedCounter)
            .frame(minWidth: 72, alignment: .leading)

            HStack(spacing: 4) {
                Text("TX")
                    .foregroundStyle(BCColor.secondaryText)
                Text("\(session.txBytes) B")
                    .foregroundStyle(BCColor.primaryText)
            }
            .font(BCFont.monospacedCounter)
            .frame(minWidth: 66, alignment: .leading)
        }
    }

    private var displayPicker: some View {
        Picker("显示格式", selection: Binding(
            get: { terminal.displayMode },
            set: { terminal.setDisplayMode($0) }
        )) {
            ForEach(TerminalDisplayMode.allCases) { mode in
                Text(mode.rawValue).tag(mode)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .controlSize(.small)
        .frame(width: 104)
        .help("切换终端文本与原始接收字节的 HEX Dump")
    }

    private func terminalActionButtons(
        includeCopyAndClear: Bool,
        includeInMoreMenu: Bool
    ) -> some View {
        HStack(spacing: 2) {
            BCIconButton(
                systemImage: "magnifyingglass",
                help: "查找（⌘F）",
                isActive: showsFind
            ) {
                toggleFind()
            }

            if includeCopyAndClear {
                BCIconButton(
                    systemImage: "doc.on.doc",
                    help: "复制全部终端内容（⇧⌘C）"
                ) {
                    terminal.copyAllToPasteboard()
                }

                BCIconButton(
                    systemImage: "eraser",
                    help: "清屏（⌘K）"
                ) {
                    session.clearTerminal()
                }
            }

            scrollControlMenu

            if includeInMoreMenu {
                compactOverflowMenu
            }
        }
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
            Image(systemName: scrollSymbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(scrollColor)
                .frame(width: BCMetrics.toolbarButton, height: BCMetrics.toolbarButton)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(scrollHelp)
        .accessibilityLabel(scrollHelp)
    }

    private var compactOverflowMenu: some View {
        Menu {
            Button("复制全部") {
                terminal.copyAllToPasteboard()
            }
            Button("清屏") {
                session.clearTerminal()
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .medium))
                .frame(width: BCMetrics.toolbarButton, height: BCMetrics.toolbarButton)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("复制与清屏")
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
            .help("暂停只冻结显示位置；RX、字节统计和日志仍继续。恢复后回到最新输出。")
        }
    }

    private var scrollSymbol: String {
        switch session.scrollState {
        case .following: return "arrow.down.to.line"
        case .detached: return "arrow.down.to.line.circle"
        case .paused: return "pause.circle.fill"
        }
    }

    private var scrollColor: Color {
        switch session.scrollState {
        case .following: return Color.accentColor
        case .detached: return BCColor.secondaryText
        case .paused: return .orange
        }
    }

    private var scrollHelp: String {
        switch session.scrollState {
        case .following: return "自动跟随已开启"
        case .detached: return "已离开底部，自动跟随暂停"
        case .paused: return "显示已暂停，RX 与日志继续"
        }
    }

    private func loggingIndicator(showText: Bool) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(logger.isPaused ? Color.orange : Color.red)
                .frame(width: 6, height: 6)
            if showText {
                Text(logger.isPaused ? "日志暂停" : "正在记录")
                    .font(BCFont.caption)
                    .foregroundStyle(BCColor.secondaryText)
            }
        }
        .help(logger.isPaused ? "日志已暂停" : "正在记录原始 RFCOMM 数据")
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

private struct FloatingCommandBar: View {
    @ObservedObject var session: TerminalSession
    @State private var showsError = false

    var body: some View {
        HStack(spacing: 6) {
            if session.lastError != nil {
                Button {
                    showsError.toggle()
                } label: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.red)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("查看发送错误")
                .accessibilityLabel("查看发送错误")
            }

            TerminalKeycapButton(title: "⌃C", help: "发送 Ctrl+C（0x03）") {
                session.sendControl(0x03)
            }
            TerminalKeycapButton(title: "⌃Z", help: "发送 Ctrl+Z（0x1A）") {
                session.sendControl(0x1A)
            }
            TerminalKeycapButton(title: "TAB", help: "发送 TAB（0x09）") {
                session.sendControl(0x09)
            }

            Menu {
                Button("发送 Ctrl+D（0x04）") {
                    session.sendControl(0x04)
                }
                Button("发送 ESC（0x1B）") {
                    session.sendControl(0x1B)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(BCColor.secondaryText)
                    .frame(width: 24, height: 24)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("更多控制字符")
            .accessibilityLabel("更多控制字符")

            Divider()
                .frame(height: 20)
                .padding(.horizontal, 1)

            TextField("输入命令，Return 发送", text: $session.inputText)
                .textFieldStyle(.roundedBorder)
                .font(BCFont.monospacedUI)
                .onSubmit { session.sendInput() }
                .disabled(!session.canSend)
                .help("发送时自动附加 CRLF")
                .layoutPriority(1)

            Button {
                session.sendInput()
            } label: {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!session.canSend)
            .keyboardShortcut(.return, modifiers: [.command])
            .help("发送命令")
            .accessibilityLabel("发送命令")
        }
        .padding(.horizontal, BCSpace.x2)
        .padding(.vertical, 7)
        .frame(minHeight: BCMetrics.floatingCommandHeight)
        .background(
            .regularMaterial,
            in: RoundedRectangle(cornerRadius: BCRadius.panel, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: BCRadius.panel, style: .continuous)
                .strokeBorder(BCColor.separator.opacity(0.60), lineWidth: 0.5)
        }
        .onChange(of: session.lastError) { _, newValue in
            if newValue == nil {
                showsError = false
            }
        }
        .popover(isPresented: $showsError, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: BCSpace.x3) {
                Label("命令未发送", systemImage: "exclamationmark.triangle.fill")
                    .font(BCFont.primaryMedium)
                    .foregroundStyle(.red)
                Text(session.lastError ?? "")
                    .font(BCFont.status)
                    .foregroundStyle(BCColor.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 300, alignment: .leading)
                HStack {
                    Spacer()
                    Button("关闭") {
                        session.lastError = nil
                        showsError = false
                    }
                }
            }
            .padding(BCSpace.x4)
            .frame(width: 332)
        }
    }
}

private struct TerminalTabChip: View {
    @ObservedObject var session: TerminalSession
    let isActive: Bool
    let canClose: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var isHovered = false

    var body: some View {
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
            if canClose {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(BCColor.secondaryText)
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .opacity(isActive || isHovered ? 1 : 0.4)
                .help("关闭标签页")
            }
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
        .onTapGesture(perform: select)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("关闭标签页") { close() }
                .disabled(!canClose)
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

private struct ConnectionStatusView: View {
    let state: SPPConnectionState
    var compact: Bool = false

    var body: some View {
        let presentation = ConnectionPresentation(state: state)
        HStack(spacing: 7) {
            if presentation.isProgress {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 14, height: 14)
            } else {
                Image(systemName: presentation.systemImage)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(presentation.color)
                    .frame(width: 14)
            }
            Text(presentation.title)
                .font(BCFont.status)
                .foregroundStyle(BCColor.primaryText)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            if !compact, let detail = presentation.detail {
                Text(detail)
                    .font(BCFont.monospacedMetadata)
                    .foregroundStyle(BCColor.secondaryText)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            if compact, presentation.fallbackBadge != nil {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 5, height: 5)
                    .help("SDP 兼容回退")
            } else if let fallbackBadge = presentation.fallbackBadge {
                Text(fallbackBadge)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.10), in: Capsule())
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .help(state.failureMessage ?? state.displayText)
    }
}

private struct TerminalKeycapButton: View {
    let title: String
    let help: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(BCColor.primaryText)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 6)
                .frame(height: 24)
                .background(
                    isHovered ? BCColor.primaryText.opacity(0.08) : BCColor.window,
                    in: RoundedRectangle(cornerRadius: BCRadius.tag)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: BCRadius.tag)
                        .strokeBorder(BCColor.separator.opacity(0.65), lineWidth: 0.5)
                }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
    }
}
