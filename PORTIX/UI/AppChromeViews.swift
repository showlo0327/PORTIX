import AppKit
import SwiftUI

extension Notification.Name {
    static let portixShowSettings = Notification.Name("portix.showSettings")
}

@MainActor
final class PortixThemeStore: ObservableObject {
    static let defaultsKey = "ui.themeMode"

    @Published private(set) var mode: PortixThemeMode

    private let defaults: UserDefaults

    init(
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.defaults = defaults

        if let override = environment["PORTIX_APPEARANCE"],
           let mode = PortixThemeMode(rawValue: override.lowercased()) {
            self.mode = mode
        } else if let stored = defaults.string(forKey: Self.defaultsKey),
                  let mode = PortixThemeMode(rawValue: stored) {
            self.mode = mode
        } else {
            self.mode = .system
        }

        applyAppearance()
    }

    func select(_ mode: PortixThemeMode) {
        self.mode = mode
        defaults.set(mode.rawValue, forKey: Self.defaultsKey)
        applyAppearance()
    }

    private func applyAppearance() {
        NSApplication.shared.appearance = mode.appearance
    }
}

struct AppTopBar: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var themeStore: PortixThemeStore

    let isSidebarVisible: Bool
    @Binding var moreMenuPresented: Bool
    @Binding var themeMenuPresented: Bool
    @Binding var sessionLogMenuPresented: Bool
    let toggleSidebar: () -> Void
    let showSettings: () -> Void

    var body: some View {
        HStack(spacing: PortixSpacing.x2) {
            Color.clear
                .frame(width: PortixMetrics.windowControlsClearance)
                .accessibilityHidden(true)

            brand

            PortixToolbarButton(
                systemImage: "sidebar.left",
                title: nil,
                help: isSidebarVisible ? "隐藏设备侧边栏" : "显示设备侧边栏",
                action: toggleSidebar
            )

            Spacer(minLength: PortixSpacing.x2)

            PortixToolbarButton(
                systemImage: "gearshape",
                title: "设置",
                help: "打开 PORTIX 设置"
            ) {
                showSettings()
            }

            if let session = model.activeSession {
                SessionLogToolbarMenu(
                    session: session,
                    isPresented: $sessionLogMenuPresented
                )
                    .environmentObject(model)
            } else {
                PortixToolbarButton(
                    systemImage: "record.circle",
                    title: "会话日志",
                    isDisabled: true,
                    help: "当前没有活动会话"
                ) {}
            }

            themeMenu
            PortixToolbarButton(
                systemImage: "ellipsis",
                title: "更多",
                isActive: moreMenuPresented,
                help: "更多终端与日志操作"
            ) {
                moreMenuPresented.toggle()
            }
        }
        .padding(.trailing, PortixMetrics.topBarHorizontalPadding)
        .frame(height: PortixMetrics.topBarHeight)
        .frame(maxWidth: .infinity)
        .background(PortixColors.chrome)
        .overlay(alignment: .bottom) {
            PortixDivider()
        }
        .accessibilityElement(children: .contain)
    }

    private var brand: some View {
        HStack(spacing: PortixSpacing.x2) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 27, height: 27)
                .accessibilityHidden(true)

            Text("PORTIX")
                .font(PortixTypography.brandTitle)
                .foregroundStyle(PortixColors.textPrimary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("PORTIX")
        .accessibilityAddTraits(.isHeader)
    }

    private var themeMenu: some View {
        PortixToolbarButton(
            systemImage: themeSymbol,
            title: "主题",
            isActive: themeMenuPresented,
            help: "切换 PORTIX 外观：\(themeTitle)"
        ) {
            themeMenuPresented.toggle()
        }
    }

    private var themeSymbol: String {
        switch themeStore.mode {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    private var themeTitle: String {
        switch themeStore.mode {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

struct AppMoreMenuContent: View {
    @EnvironmentObject private var model: AppModel
    let session: TerminalSession?
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            AppMoreMenuRow(
                title: "新建本地终端",
                systemImage: "terminal.badge.plus"
            ) {
                dismiss()
                _ = model.newLocalShellSession()
            }

            PortixDivider()
                .padding(.vertical, 4)

            if let session {
                AppMoreMenuSessionActions(
                    session: session,
                    dismiss: dismiss
                )
                PortixDivider()
                    .padding(.vertical, 4)
            }

            AppMoreMenuRow(
                title: "历史日志…",
                systemImage: "clock.arrow.circlepath"
            ) {
                dismiss()
                model.refreshLogHistory()
                model.isLogHistoryPresented = true
            }

            AppMoreMenuRow(
                title: "会话日志设置…",
                systemImage: "record.circle"
            ) {
                dismiss()
                model.isLogSettingsPresented = true
            }
        }
        .padding(6)
        .background(
            PortixColors.surface,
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
        .shadow(color: Color.black.opacity(0.24), radius: 18, x: 0, y: 8)
    }
}

struct AppThemeMenuContent: View {
    @EnvironmentObject private var themeStore: PortixThemeStore
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            themeRow(.system, title: "跟随系统", systemImage: "circle.lefthalf.filled")
            themeRow(.light, title: "浅色", systemImage: "sun.max")
            themeRow(.dark, title: "深色", systemImage: "moon")
        }
        .padding(6)
        .background(
            PortixColors.surface,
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
        .shadow(color: Color.black.opacity(0.24), radius: 18, x: 0, y: 8)
    }

    private func themeRow(
        _ mode: PortixThemeMode,
        title: String,
        systemImage: String
    ) -> some View {
        let isSelected = themeStore.mode == mode
        return AppMoreMenuRow(
            title: title,
            systemImage: isSelected ? "checkmark" : systemImage,
            isSelected: isSelected
        ) {
            dismiss()
            themeStore.select(mode)
        }
    }
}

private struct AppMoreMenuSessionActions: View {
    @ObservedObject var session: TerminalSession
    let dismiss: () -> Void

    var body: some View {
        AppMoreMenuSectionTitle(title: "终端快捷键")

        shortcutRow("Ctrl+C（0x03）", data: Data([0x03]))
        shortcutRow("Ctrl+D（0x04）", data: Data([0x04]))
        shortcutRow("Ctrl+Z（0x1A）", data: Data([0x1A]))
        shortcutRow("ESC（0x1B）", data: Data([0x1B]))
        shortcutRow("TAB（0x09）", data: Data([0x09]))

        PortixDivider()
            .padding(.vertical, 4)

        AppMoreMenuSectionTitle(title: "滚动显示")

        AppMoreMenuRow(
            title: session.scrollState == .following
                ? "自动跟随已开启"
                : "回到底部并自动跟随",
            systemImage: session.scrollState == .following
                ? "checkmark"
                : "arrow.down.to.line",
            isSelected: session.scrollState == .following,
            isDisabled: session.scrollState == .following
        ) {
            dismiss()
            session.followLatest()
        }

        AppMoreMenuRow(
            title: session.scrollState == .paused ? "恢复显示" : "暂停显示",
            systemImage: session.scrollState == .paused ? "play.fill" : "pause.fill"
        ) {
            dismiss()
            session.toggleScrollPause()
        }
    }

    private func shortcutRow(_ title: String, data: Data) -> some View {
        AppMoreMenuRow(
            title: title,
            systemImage: "keyboard",
            isDisabled: !session.canSend
        ) {
            dismiss()
            _ = session.sendTerminalInput(data)
        }
    }
}

struct AppMoreMenuSectionTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(PortixTypography.sectionHeader)
            .foregroundStyle(PortixColors.textSecondary)
            .padding(.horizontal, 8)
            .frame(height: 24, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

struct AppMoreMenuRow: View {
    let title: String
    let systemImage: String
    var isSelected = false
    var isDisabled = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: PortixSpacing.x2) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 16)
                Text(title)
                    .font(PortixTypography.toolbarButton)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(
                isSelected
                    ? PortixColors.accentForeground
                    : PortixColors.textPrimary
            )
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(
                isHovered && !isDisabled
                    ? PortixColors.textPrimary.opacity(0.06)
                    : Color.clear,
                in: RoundedRectangle(
                    cornerRadius: PortixRadius.toolbarButton,
                    style: .continuous
                )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled && !isSelected ? 0.52 : 1)
        .onHover { isHovered = $0 }
        .accessibilityLabel(title)
    }
}

struct AppStatusBar: View {
    @EnvironmentObject private var model: AppModel
    let viewportMetrics: TerminalViewportMetrics?

    var body: some View {
        Group {
            if let session = model.activeSession {
                ActiveConnectionStatus(
                    session: session,
                    viewportMetrics: viewportMetrics
                )
            } else {
                HStack(spacing: PortixSpacing.x2) {
                    PortixStatusDot(status: .disconnected)
                    PortixStatusText(text: "未连接")
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: PortixMetrics.statusBarHeight)
        .background(PortixColors.chrome)
        .overlay(alignment: .top) {
            PortixDivider()
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ActiveConnectionStatus: View {
    @ObservedObject var session: TerminalSession
    let viewportMetrics: TerminalViewportMetrics?

    var body: some View {
        HStack(spacing: PortixSpacing.x2) {
            PortixStatusDot(status: presentation.status)

            PortixStatusText(
                text: presentation.title,
                tone: presentation.tone
            )

            Spacer(minLength: 0)

            if case .connected = session.transportState {
                TerminalRuntimeStatus(
                    terminal: session.terminal,
                    viewportMetrics: viewportMetrics
                )
            }
        }
        .padding(.horizontal, 14)
        .accessibilityElement(children: .combine)
    }

    private var presentation: ConnectionStatusPresentation {
        switch session.transportState {
        case .disconnected:
            return ConnectionStatusPresentation(
                status: .disconnected,
                title: "未连接",
                tone: .secondary
            )

        case .connecting:
            return ConnectionStatusPresentation(
                status: .connecting,
                title: "正在连接",
                tone: .warning
            )

        case .connected:
            return ConnectionStatusPresentation(
                status: .connected,
                title: "已连接",
                tone: .success
            )

        case .disconnecting:
            return ConnectionStatusPresentation(
                status: .connecting,
                title: "正在断开",
                tone: .warning
            )

        case .failed:
            return ConnectionStatusPresentation(
                status: .failed,
                title: "连接失败",
                tone: .error
            )
        }
    }
}

private struct TerminalRuntimeStatus: View {
    @ObservedObject var terminal: TerminalEmulator
    let viewportMetrics: TerminalViewportMetrics?

    var body: some View {
        HStack(spacing: PortixSpacing.x2) {
            Text("UTF-8")
            PortixDivider(axis: .vertical)
                .frame(height: 12)
            Text(
                "行 \(terminal.cursorSnapshot.lineIndex + 1)，" +
                "列 \(terminal.cursorSnapshot.column + 1)"
            )
            if let viewportMetrics {
                PortixDivider(axis: .vertical)
                    .frame(height: 12)
                Text("\(viewportMetrics.columns)×\(viewportMetrics.rows)")
                    .accessibilityLabel(
                        "终端画布 \(viewportMetrics.columns) 列 \(viewportMetrics.rows) 行"
                    )
            }
        }
        .font(PortixTypography.monospacedMetadata)
        .foregroundStyle(PortixColors.textSecondary)
        .lineLimit(1)
    }
}

private struct ConnectionStatusPresentation {
    let status: PortixConnectionStatus
    let title: String
    let tone: PortixStatusTone
}

struct SidebarResizeHandle: View {
    @Binding var width: CGFloat
    let range: ClosedRange<CGFloat>

    @State private var dragOrigin: CGFloat?
    @State private var isHovered = false

    var body: some View {
        ZStack {
            Color.clear

            Rectangle()
                .fill(isActive ? PortixColors.accent : PortixColors.border)
                .frame(width: isActive ? 2 : 1)
        }
        .frame(width: PortixMetrics.sidebarResizeHitWidth)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let origin = dragOrigin ?? width
                    if dragOrigin == nil {
                        dragOrigin = origin
                    }
                    width = min(max(origin + value.translation.width, range.lowerBound), range.upperBound)
                    NSCursor.resizeLeftRight.set()
                }
                .onEnded { _ in
                    dragOrigin = nil
                    setCursor(isHovered ? .resizeLeftRight : .arrow)
                }
        )
        .onHover { hovering in
            isHovered = hovering
            setCursor(hovering ? .resizeLeftRight : .arrow)
        }
        .onDisappear {
            setCursor(.arrow)
        }
        .accessibilityElement()
        .accessibilityLabel("调整设备侧边栏宽度")
        .accessibilityValue("\(Int(width.rounded())) 点")
        .accessibilityAdjustableAction { direction in
            let step: CGFloat = 8
            switch direction {
            case .increment:
                width = min(width + step, range.upperBound)
            case .decrement:
                width = max(width - step, range.lowerBound)
            @unknown default:
                break
            }
        }
    }

    private var isActive: Bool {
        isHovered || dragOrigin != nil
    }

    private func setCursor(_ cursor: NSCursor) {
        cursor.set()
    }
}

struct WindowChromeConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        WindowChromeProbeView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? WindowChromeProbeView)?.configureWindowIfNeeded()
    }
}

private final class WindowChromeProbeView: NSView {
    private weak var configuredWindow: NSWindow?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        configureWindowIfNeeded()
    }

    func configureWindowIfNeeded() {
        guard let window, configuredWindow !== window else { return }
        configuredWindow = window

        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.styleMask.insert(.fullSizeContentView)
        window.toolbar = nil
        window.isMovableByWindowBackground = true
    }
}
