import AppKit
import SwiftUI

struct TerminalWorkspaceView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: TerminalSession
    @ObservedObject var terminal: TerminalEmulator
    @Binding private var viewportMetrics: TerminalViewportMetrics?

    @State private var showsFind = false
    @State private var findText = ""
    @State private var findStatus = ""

    init(
        session: TerminalSession,
        viewportMetrics: Binding<TerminalViewportMetrics?>
    ) {
        self.session = session
        self.terminal = session.terminal
        self._viewportMetrics = viewportMetrics
    }

    var body: some View {
        VStack(spacing: 0) {
            sessionTabBar
            terminalToolbar

            if showsFind {
                findBar
            }

            terminalCanvas
        }
        .background(PortixColors.canvas)
        .onChange(of: model.terminalFindRequestID) { _, _ in
            showsFind = true
        }
        .portixDialogOverlay(isPresented: model.sessionPendingClose != nil) {
            if let tab = model.sessionPendingClose {
                PortixAlertDialog(
                    title: "关闭已连接的会话？",
                    message: closeConfirmationMessage(for: tab),
                    tone: .warning,
                    primaryTitle: "断开并关闭",
                    primarySystemImage: "xmark.circle",
                    isPrimaryDestructive: true,
                    secondaryTitle: "取消",
                    onPrimary: {
                        model.confirmClosePendingTab()
                    },
                    onSecondary: {
                        model.cancelClosePendingTab()
                    }
                )
            }
        }
    }

    private var sessionTabBar: some View {
        ZStack(alignment: .bottom) {
            PortixColors.background

            PortixDivider()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: PortixSpacing.x1) {
                    ForEach(model.tabs) { tab in
                        TerminalTabChip(
                            session: tab,
                            isActive: tab.id == model.activeTabID,
                            select: { model.selectTab(tab) },
                            close: { model.requestCloseTab(tab) }
                        )
                    }
                }
                .padding(.horizontal, PortixSpacing.x3)
                .frame(height: PortixMetrics.tabBarHeight, alignment: .bottom)
            }
            .frame(height: PortixMetrics.tabBarHeight)
        }
        .frame(height: PortixMetrics.tabBarHeight)
        .background(PortixColors.background)
    }

    private var terminalToolbar: some View {
        HStack(spacing: 6) {
            PortixToolbarButton(
                systemImage: "magnifyingglass",
                title: "查找",
                isActive: showsFind,
                help: "查找（⌘F）"
            ) {
                toggleFind()
            }

            PortixToolbarButton(
                systemImage: "doc.on.doc",
                title: "复制全部",
                help: "复制全部终端内容（⇧⌘C）"
            ) {
                terminal.copyAllToPasteboard()
            }

            PortixToolbarButton(
                systemImage: "trash",
                title: "清屏",
                help: "清屏（⌘K）"
            ) {
                session.clearTerminal()
            }

            Spacer(minLength: PortixSpacing.x2)

            TerminalToolbarConnectionStatus(session: session)
        }
        .padding(.horizontal, PortixSpacing.x3)
        .frame(height: PortixMetrics.terminalToolbarHeight)
        .frame(maxWidth: .infinity)
        .background(PortixColors.canvas)
        .overlay(alignment: .bottom) {
            PortixDivider()
        }
    }

    private var terminalCanvas: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                Color(nsColor: TerminalTheme.background)

                TerminalTextView(
                    attributedText: terminal.display,
                    selectedRange: terminal.selectedRange,
                    cursor: terminal.cursorSnapshot,
                    applicationCursorKeys: terminal.applicationCursorKeys,
                    isCursorVisible: terminal.isCursorVisible,
                    inputEnabled: session.connectionState.isConnected
                        && model.errorMessage == nil,
                    inputConfiguration: session.inputConfiguration,
                    onInput: { data in
                        _ = session.sendTerminalInput(data)
                    },
                    scrollState: $session.scrollState,
                    scrollRevision: terminal.scrollRevision
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottomTrailing) {
                    scrollStatusOverlay
                        .padding(PortixSpacing.x4)
                }

                if terminal.display.length == 0
                    || session.localShellExitStatus != nil
                    || (session.capabilities.kind == .localShell
                        && session.transportState.isFailed) {
                    connectionHintOverlay
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .onAppear {
                updateViewportMetrics(for: proxy.size)
            }
            .onChange(of: proxy.size) { _, newSize in
                updateViewportMetrics(for: newSize)
            }
        }
        .clipped()
    }

    private func updateViewportMetrics(for size: CGSize) {
        let metrics = TerminalViewportMetrics(viewportSize: size)
        if viewportMetrics != metrics {
            viewportMetrics = metrics
        }
        session.resize(columns: metrics.columns, rows: metrics.rows)
    }

    @ViewBuilder
    private var connectionHintOverlay: some View {
        if session.capabilities.kind == .localShell {
            localShellHint
        } else {
            remoteConnectionHint
        }
    }

    @ViewBuilder
    private var remoteConnectionHint: some View {
        switch session.transportState {
        case .disconnected:
            disconnectedHint

        case .connecting(let progress):
            VStack(spacing: PortixSpacing.x2) {
                ProgressView()
                    .controlSize(.small)
                    .tint(PortixColors.warning)
                Text(progress.detail.title)
                    .font(PortixTypography.primaryMedium)
                    .foregroundStyle(PortixColors.textPrimary)
                    .multilineTextAlignment(.center)
                if let detail = progress.detail.detail, !detail.isEmpty {
                    Text(detail)
                        .font(PortixTypography.caption)
                        .foregroundStyle(PortixColors.textSecondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, PortixSpacing.x6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)

        case .disconnecting:
            VStack(spacing: PortixSpacing.x2) {
                ProgressView()
                    .controlSize(.small)
                    .tint(PortixColors.warning)
                Text("正在断开连接")
                    .font(PortixTypography.primaryMedium)
                    .foregroundStyle(PortixColors.textPrimary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)

        case .failed:
            EmptyView()

        case .connected:
            EmptyView()
        }
    }

    @ViewBuilder
    private var localShellHint: some View {
        if let exitStatus = session.localShellExitStatus {
            LocalShellStatusCard {
                VStack(spacing: PortixSpacing.x3) {
                    Image(systemName: "terminal")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(PortixColors.textSecondary)
                    Text("本地 Shell 已退出")
                        .font(PortixTypography.primaryMedium)
                        .foregroundStyle(PortixColors.textPrimary)
                    Text(exitStatus.summary)
                        .font(PortixTypography.caption)
                        .foregroundStyle(
                            exitStatus.isSuccessful
                                ? PortixColors.textSecondary
                                : PortixColors.errorForeground
                        )
                    PortixPrimaryButton(
                        title: "重新启动",
                        systemImage: "arrow.clockwise"
                    ) {
                        session.reconnect()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .contain)
        } else {
            switch session.transportState {
            case .connecting(let progress):
                VStack(spacing: PortixSpacing.x2) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(PortixColors.warning)
                    Text(progress.detail.title)
                        .font(PortixTypography.primaryMedium)
                        .foregroundStyle(PortixColors.textPrimary)
                    if let detail = progress.detail.detail, !detail.isEmpty {
                        Text(detail)
                            .font(PortixTypography.caption)
                            .foregroundStyle(PortixColors.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .disconnecting:
                VStack(spacing: PortixSpacing.x2) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(PortixColors.warning)
                    Text("正在关闭本地 Shell")
                        .font(PortixTypography.primaryMedium)
                        .foregroundStyle(PortixColors.textPrimary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .failed(let failure):
                LocalShellStatusCard {
                    VStack(spacing: PortixSpacing.x3) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 22, weight: .regular))
                            .foregroundStyle(PortixColors.errorForeground)
                        Text("无法启动本地 Shell")
                            .font(PortixTypography.primaryMedium)
                            .foregroundStyle(PortixColors.textPrimary)
                        Text(failure.portixDisplayMessage)
                            .font(PortixTypography.caption)
                            .foregroundStyle(PortixColors.textSecondary)
                            .multilineTextAlignment(.center)
                        PortixPrimaryButton(
                            title: "重试",
                            systemImage: "arrow.clockwise"
                        ) {
                            session.reconnect()
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .disconnected:
                LocalShellStatusCard {
                    VStack(spacing: PortixSpacing.x3) {
                        Image(systemName: "terminal")
                            .font(.system(size: 22, weight: .regular))
                            .foregroundStyle(PortixColors.textSecondary)
                        Text("本地 Shell 未运行")
                            .font(PortixTypography.primaryMedium)
                            .foregroundStyle(PortixColors.textPrimary)
                        PortixPrimaryButton(
                            title: "启动本地 Shell",
                            systemImage: "play.fill"
                        ) {
                            session.reconnect()
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .connected:
                EmptyView()
            }
        }
    }

    private var disconnectedHint: some View {
        let selectedName: String? = {
            guard session.capabilities.kind == .bluetooth else { return nil }
            return model.selectedPeer()?.name
        }()

        return VStack(spacing: 6) {
            Image(systemName: "cable.connector")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(PortixColors.textSecondary)
            Text(selectedName == nil ? "未连接设备" : "尚未连接")
                .font(PortixTypography.primaryMedium)
                .foregroundStyle(PortixColors.textPrimary)
            if let selectedName {
                Text("已选择“\(selectedName)”，连接后可直接在终端画布中输入命令")
                    .font(PortixTypography.caption)
                    .foregroundStyle(PortixColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            } else {
                Text("选择设备并连接后，可直接在终端画布中输入命令")
                    .font(PortixTypography.caption)
                    .foregroundStyle(PortixColors.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, PortixSpacing.x6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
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
                    .font(PortixTypography.caption)
                    .foregroundStyle(PortixColors.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(PortixColors.surface, in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(PortixColors.elevatedBorder, lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)
            .help("回到最新输出并恢复自动跟随")

        case .paused:
            HStack(spacing: PortixSpacing.x2) {
                Label("显示已暂停", systemImage: "pause.fill")
                    .font(PortixTypography.caption)
                    .foregroundStyle(PortixColors.warning)
                Button("恢复显示") {
                    session.resumeScrollDisplay()
                }
                .buttonStyle(.plain)
                .font(PortixTypography.caption.weight(.medium))
                .foregroundStyle(PortixColors.accentForeground)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(PortixColors.surface, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(PortixColors.elevatedBorder, lineWidth: 1)
            }
            .help("暂停只冻结显示位置；终端接收和日志仍继续。恢复后回到最新输出。")
        }
    }

    private var findBar: some View {
        HStack(spacing: PortixSpacing.x2) {
            PortixSearchField(
                text: $findText,
                prompt: "在当前终端内容中查找"
            ) {
                find(backwards: false)
            }
            .frame(minWidth: 180, idealWidth: 260, maxWidth: 320)

            PortixToolbarButton(
                systemImage: "chevron.up",
                title: nil,
                help: "上一个"
            ) {
                find(backwards: true)
            }

            PortixToolbarButton(
                systemImage: "chevron.down",
                title: nil,
                help: "下一个"
            ) {
                find(backwards: false)
            }

            if !findStatus.isEmpty {
                PortixStatusText(
                    text: findStatus,
                    tone: findStatus == "已找到" ? .success : .warning
                )
            }

            Spacer(minLength: 0)

            PortixToolbarButton(
                systemImage: "xmark",
                title: nil,
                help: "关闭查找"
            ) {
                showsFind = false
                findText = ""
                findStatus = ""
            }
        }
        .padding(.horizontal, PortixSpacing.x3)
        .frame(height: PortixMetrics.tabBarHeight)
        .background(PortixColors.canvas)
        .overlay(alignment: .bottom) {
            PortixDivider()
        }
    }

    private func toggleFind() {
        showsFind.toggle()
        if !showsFind {
            findText = ""
            findStatus = ""
        }
    }

    private func closeConfirmationMessage(
        for session: TerminalSession
    ) -> String {
        if session.capabilities.kind == .localShell {
            return "“\(session.title)”仍在运行。关闭后将终止本地 Shell 并停止该会话日志。"
        }
        return "“\(session.title)”仍处于连接状态。关闭后将断开设备连接并停止该会话日志。"
    }

    private func find(backwards: Bool) {
        guard !findText.isEmpty else {
            findStatus = ""
            return
        }
        findStatus = terminal.findNext(query: findText, backwards: backwards) ? "已找到" : "未找到"
    }
}

private struct TerminalToolbarConnectionStatus: View {
    @ObservedObject var session: TerminalSession

    var body: some View {
        let presentation = TerminalSessionVisualState(
            state: session.transportState,
            kind: session.capabilities.kind
        )
        HStack(spacing: 6) {
            PortixStatusDot(status: presentation.dotStatus, size: 6)
            PortixStatusText(text: presentation.title, tone: presentation.tone)
        }
        .help(presentation.title)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(presentation.title)
    }
}

private struct TerminalSessionVisualState {
    let title: String
    let systemImage: String
    let iconSize: CGFloat
    let color: Color
    let dotStatus: PortixConnectionStatus
    let tone: PortixStatusTone

    init(
        state: TerminalConnectionState,
        kind: TerminalTransportKind
    ) {
        if kind == .localShell {
            switch state {
            case .disconnected:
                title = "Shell 未运行"
                systemImage = "terminal"
                iconSize = 12
                color = PortixColors.textSecondary
                dotStatus = .disconnected
                tone = .secondary
            case .connecting:
                title = "正在启动 Shell"
                systemImage = "ellipsis.circle.fill"
                iconSize = 12
                color = PortixColors.warning
                dotStatus = .connecting
                tone = .warning
            case .connected:
                title = "Shell 已运行"
                systemImage = "terminal.fill"
                iconSize = 12
                color = PortixColors.success
                dotStatus = .connected
                tone = .success
            case .disconnecting:
                title = "正在关闭 Shell"
                systemImage = "arrow.triangle.2.circlepath"
                iconSize = 11
                color = PortixColors.warning
                dotStatus = .connecting
                tone = .warning
            case .failed:
                title = "Shell 启动失败"
                systemImage = "exclamationmark.triangle.fill"
                iconSize = 11
                color = PortixColors.errorForeground
                dotStatus = .failed
                tone = .error
            }
            return
        }

        switch state {
        case .disconnected:
            title = "未连接"
            systemImage = "circle.fill"
            iconSize = 7
            color = PortixColors.textSecondary
            dotStatus = .disconnected
            tone = .secondary
        case .connecting:
            title = "正在连接"
            systemImage = "ellipsis.circle.fill"
            iconSize = 12
            color = PortixColors.warning
            dotStatus = .connecting
            tone = .warning
        case .connected:
            title = "已连接"
            systemImage = "checkmark.circle.fill"
            iconSize = 12
            color = PortixColors.success
            dotStatus = .connected
            tone = .success
        case .disconnecting:
            title = "正在断开"
            systemImage = "arrow.triangle.2.circlepath"
            iconSize = 11
            color = PortixColors.warning
            dotStatus = .connecting
            tone = .warning
        case .failed:
            title = "连接失败"
            systemImage = "exclamationmark.triangle.fill"
            iconSize = 11
            color = PortixColors.errorForeground
            dotStatus = .failed
            tone = .error
        }
    }
}

private struct LocalShellStatusCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(24)
            .frame(width: 360)
            .background(
                PortixColors.canvas,
                in: RoundedRectangle(
                    cornerRadius: PortixRadius.popover,
                    style: .continuous
                )
            )
            .overlay {
                RoundedRectangle(
                    cornerRadius: PortixRadius.popover,
                    style: .continuous
                )
                .strokeBorder(PortixColors.elevatedBorder, lineWidth: 1)
            }
            .shadow(color: Color.black.opacity(0.18), radius: 18, x: 0, y: 8)
    }
}

struct TerminalViewportMetrics: Equatable {
    let columns: Int
    let rows: Int

    init(viewportSize: CGSize) {
        let cellWidth = max(
            1,
            ("M" as NSString).size(withAttributes: [
                .font: TerminalTheme.regularFont
            ]).width
        )
        let availableWidth = max(0, viewportSize.width - 36)
        let availableHeight = max(0, viewportSize.height - 32)
        columns = max(1, Int(floor(availableWidth / cellWidth)))
        rows = max(1, Int(floor(availableHeight / TerminalTheme.lineHeight)))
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
        let presentation = TerminalSessionVisualState(
            state: session.transportState,
            kind: session.capabilities.kind
        )

        HStack(spacing: 6) {
            Button(action: select) {
                HStack(spacing: 6) {
                    Image(systemName: presentation.systemImage)
                        .font(.system(size: presentation.iconSize, weight: .semibold))
                        .symbolRenderingMode(.monochrome)
                        .foregroundStyle(presentation.color)

                    Text(session.title)
                        .font(
                            .system(
                                size: 12,
                                weight: isActive ? .medium : .regular
                            )
                        )
                        .foregroundStyle(
                            isActive ? PortixColors.textPrimary : PortixColors.textSecondary
                        )
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 150, alignment: .leading)

                    if session.logger.isLogging {
                        Circle()
                            .fill(session.logger.isPaused ? PortixColors.warning : PortixColors.error)
                            .frame(width: 6, height: 6)
                            .accessibilityLabel(
                                session.logger.isPaused ? "日志已暂停" : "正在记录日志"
                            )
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(session.title) · \(presentation.title)")
            .accessibilityLabel("\(session.title)，\(presentation.title)")

            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(
                        isCloseHovered
                            ? PortixColors.textPrimary
                            : PortixColors.textSecondary
                    )
                    .frame(width: 16, height: 16)
                    .background(
                        isCloseHovered
                            ? PortixColors.textPrimary.opacity(0.08)
                            : Color.clear,
                        in: RoundedRectangle(
                            cornerRadius: PortixRadius.badge,
                            style: .continuous
                        )
                    )
            }
            .buttonStyle(.plain)
            .opacity(isActive || isHovered || isCloseHovered ? 1 : 0)
            .onHover { isCloseHovered = $0 }
            .help("关闭会话")
            .accessibilityLabel("关闭 \(session.title)")
        }
        .padding(.leading, PortixSpacing.x3)
        .padding(.trailing, PortixSpacing.x2)
        .frame(height: isActive ? 31 : 30)
        .background {
            tabShape
                .fill(tabBackground)
        }
        .contentShape(tabShape)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("关闭标签页") {
                close()
            }
        }
    }

    private var tabShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: PortixRadius.control,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: PortixRadius.control,
            style: .continuous
        )
    }

    private var tabBackground: Color {
        if isActive {
            return PortixColors.canvas
        }
        if isHovered {
            return PortixColors.textPrimary.opacity(0.045)
        }
        return .clear
    }
}
