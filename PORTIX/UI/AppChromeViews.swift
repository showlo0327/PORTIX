import AppKit
import SwiftUI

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
    let toggleSidebar: () -> Void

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

            AddConnectionToolbarButton()
                .environmentObject(model)

            PortixToolbarButton(
                systemImage: "gearshape",
                title: "设置",
                isDisabled: true,
                help: "PORTIX 暂未提供通用设置"
            ) {}

            if let session = model.activeSession {
                SessionLogToolbarMenu(session: session)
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
            moreMenu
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
            Text(">_")
                .font(PortixTypography.brandMark)
                .foregroundStyle(PortixColors.onAccent)
                .frame(width: 27, height: 22)
                .background(
                    PortixColors.accent,
                    in: RoundedRectangle(
                        cornerRadius: PortixRadius.logo,
                        style: .continuous
                    )
                )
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
        PortixMenuButton(
            systemImage: themeSymbol,
            title: "主题",
            help: "切换 PORTIX 外观：\(themeTitle)"
        ) {
            themeOption(.system, title: "跟随系统", systemImage: "circle.lefthalf.filled")
            themeOption(.light, title: "浅色", systemImage: "sun.max")
            themeOption(.dark, title: "深色", systemImage: "moon")
        }
    }

    private var moreMenu: some View {
        PortixMenuButton(
            systemImage: "ellipsis",
            title: "更多",
            help: "更多会话日志操作"
        ) {
            Button {
                model.refreshLogHistory()
                model.isLogHistoryPresented = true
            } label: {
                Label("历史日志…", systemImage: "clock.arrow.circlepath")
            }

            Button {
                model.isLogSettingsPresented = true
            } label: {
                Label("会话日志设置…", systemImage: "record.circle")
            }
        }
    }

    private func themeOption(
        _ mode: PortixThemeMode,
        title: String,
        systemImage: String
    ) -> some View {
        Button {
            themeStore.select(mode)
        } label: {
            Label(
                title,
                systemImage: themeStore.mode == mode ? "checkmark" : systemImage
            )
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

struct AppStatusBar: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            if let session = model.activeSession {
                ActiveConnectionStatus(session: session)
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

    var body: some View {
        HStack(spacing: PortixSpacing.x2) {
            PortixStatusDot(status: presentation.status)

            PortixStatusText(
                text: presentation.title,
                tone: presentation.tone
            )

            if let protocolKind = presentation.protocolKind {
                PortixProtocolBadge(kind: protocolKind)
            }

            if let endpoint = presentation.endpoint {
                Text(endpoint)
                    .font(PortixTypography.monospacedMetadata)
                    .foregroundStyle(PortixColors.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 0)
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
                tone: .warning,
                protocolKind: protocolKind(for: session.capabilities.kind)
            )

        case .connected(let info):
            return ConnectionStatusPresentation(
                status: .connected,
                title: "已连接",
                tone: .success,
                protocolKind: protocolKind(for: info.kind),
                endpoint: displayEndpoint(info.endpoint, kind: info.kind)
            )

        case .disconnecting:
            return ConnectionStatusPresentation(
                status: .connecting,
                title: "正在断开",
                tone: .warning,
                protocolKind: protocolKind(for: session.capabilities.kind)
            )

        case .failed:
            return ConnectionStatusPresentation(
                status: .failed,
                title: "连接失败",
                tone: .error,
                protocolKind: protocolKind(for: session.capabilities.kind)
            )
        }
    }

    private func protocolKind(
        for kind: TerminalTransportKind
    ) -> PortixProtocolKind {
        switch kind {
        case .bluetooth: return .bluetooth
        case .ssh: return .ssh
        }
    }

    private func displayEndpoint(
        _ endpoint: String,
        kind: TerminalTransportKind
    ) -> String {
        guard kind == .ssh, endpoint.hasPrefix("ssh://") else {
            return endpoint
        }
        return String(endpoint.dropFirst("ssh://".count))
    }
}

private struct ConnectionStatusPresentation {
    let status: PortixConnectionStatus
    let title: String
    let tone: PortixStatusTone
    var protocolKind: PortixProtocolKind?
    var endpoint: String?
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
