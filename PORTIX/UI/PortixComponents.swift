import SwiftUI

enum PortixProtocolKind: String {
    case bluetooth = "BT"
    case ssh = "SSH"

    var title: String { rawValue }

    var accessibilityTitle: String {
        switch self {
        case .bluetooth: return "蓝牙 SPP"
        case .ssh: return "SSH"
        }
    }
}

enum PortixConnectionStatus {
    case disconnected
    case connecting
    case connected
    case failed

    var color: Color {
        switch self {
        case .disconnected: return PortixColors.textSecondary
        case .connecting: return PortixColors.warning
        case .connected: return PortixColors.success
        case .failed: return PortixColors.error
        }
    }

    var accessibilityTitle: String {
        switch self {
        case .disconnected: return "未连接"
        case .connecting: return "正在连接"
        case .connected: return "已连接"
        case .failed: return "连接失败"
        }
    }
}

enum PortixStatusTone {
    case primary
    case secondary
    case success
    case warning
    case error

    var color: Color {
        switch self {
        case .primary: return PortixColors.textPrimary
        case .secondary: return PortixColors.textSecondary
        case .success: return PortixColors.accentForeground
        case .warning: return PortixColors.warning
        case .error: return PortixColors.errorForeground
        }
    }
}

struct PortixPrimaryButton: View {
    let title: String
    var systemImage: String = "plus"
    var isDisabled: Bool = false
    var isFullWidth: Bool = false
    var help: String?
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: PortixSpacing.x2) {
                Image(systemName: systemImage)
                    .font(.system(size: PortixIconSize.action, weight: .semibold))
                    .symbolRenderingMode(.monochrome)
                Text(title)
                    .font(PortixTypography.primaryButton)
                    .lineLimit(1)
            }
            .frame(maxWidth: isFullWidth ? .infinity : nil)
            .frame(height: PortixMetrics.primaryButtonHeight)
        }
        .buttonStyle(
            PortixPrimaryButtonStyle(
                isHovered: isHovered,
                isDisabled: isDisabled
            )
        )
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
        .help(help ?? title)
        .accessibilityLabel(title)
    }
}

private struct PortixPrimaryButtonStyle: ButtonStyle {
    let isHovered: Bool
    let isDisabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(PortixColors.onAccent)
            .padding(.horizontal, PortixMetrics.primaryButtonHorizontalPadding)
            .background {
                RoundedRectangle(
                    cornerRadius: PortixRadius.control,
                    style: .continuous
                )
                .fill(PortixColors.accent)
                .overlay {
                    RoundedRectangle(
                        cornerRadius: PortixRadius.control,
                        style: .continuous
                    )
                    .fill(
                        PortixColors.onAccent.opacity(
                            configuration.isPressed ? 0.14 : (isHovered ? 0.07 : 0)
                        )
                    )
                }
            }
            .contentShape(
                RoundedRectangle(
                    cornerRadius: PortixRadius.control,
                    style: .continuous
                )
            )
            .opacity(isDisabled ? 0.46 : 1)
    }
}

struct PortixToolbarButton: View {
    let systemImage: String
    var title: String?
    var isActive: Bool = false
    var isDisabled: Bool = false
    var help: String?
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: PortixIconSize.regular, weight: .medium))
                    .symbolRenderingMode(.monochrome)

                if let title {
                    Text(title)
                        .font(PortixTypography.toolbarButton)
                        .lineLimit(1)
                }
            }
            .frame(height: PortixMetrics.toolbarButtonHeight)
        }
        .buttonStyle(
            PortixToolbarButtonStyle(
                isActive: isActive,
                isHovered: isHovered,
                isDisabled: isDisabled,
                isIconOnly: title == nil
            )
        )
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
        .help(help ?? title ?? "")
        .accessibilityLabel(title ?? help ?? "")
    }
}

struct PortixMenuButton<Content: View>: View {
    let systemImage: String
    let title: String
    var isActive: Bool = false
    var isDisabled: Bool = false
    var help: String?
    let content: Content

    @State private var isHovered = false

    init(
        systemImage: String,
        title: String,
        isActive: Bool = false,
        isDisabled: Bool = false,
        help: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.systemImage = systemImage
        self.title = title
        self.isActive = isActive
        self.isDisabled = isDisabled
        self.help = help
        self.content = content()
    }

    var body: some View {
        Menu {
            content
        } label: {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: PortixIconSize.regular, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                Text(title)
                    .font(PortixTypography.toolbarButton)
                    .lineLimit(1)
            }
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, PortixMetrics.toolbarButtonHorizontalPadding)
            .frame(height: PortixMetrics.toolbarButtonHeight)
            .background {
                RoundedRectangle(
                    cornerRadius: PortixRadius.toolbarButton,
                    style: .continuous
                )
                .fill(isActive ? PortixColors.activeBackground : PortixColors.surface)
                .overlay {
                    RoundedRectangle(
                        cornerRadius: PortixRadius.toolbarButton,
                        style: .continuous
                    )
                    .fill(
                        foregroundColor.opacity(
                            isHovered && !isDisabled ? 0.06 : 0
                        )
                    )
                }
            }
            .overlay {
                RoundedRectangle(
                    cornerRadius: PortixRadius.toolbarButton,
                    style: .continuous
                )
                .strokeBorder(
                    isActive ? PortixColors.accentForeground : PortixColors.border,
                    lineWidth: 1
                )
            }
            .contentShape(
                RoundedRectangle(
                    cornerRadius: PortixRadius.toolbarButton,
                    style: .continuous
                )
            )
            .opacity(isDisabled ? 0.52 : 1)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
        .help(help ?? title)
        .accessibilityLabel(title)
    }

    private var foregroundColor: Color {
        if isDisabled {
            return PortixColors.textSecondary
        }
        return isActive ? PortixColors.accentForeground : PortixColors.textPrimary
    }
}

private struct PortixToolbarButtonStyle: ButtonStyle {
    let isActive: Bool
    let isHovered: Bool
    let isDisabled: Bool
    let isIconOnly: Bool

    private var foregroundColor: Color {
        if isDisabled {
            return PortixColors.textSecondary
        }
        return isActive ? PortixColors.accentForeground : PortixColors.textPrimary
    }

    private var borderColor: Color {
        isActive ? PortixColors.accentForeground : PortixColors.border
    }

    private var fillColor: Color {
        isActive ? PortixColors.activeBackground : PortixColors.surface
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, isIconOnly ? 0 : PortixMetrics.toolbarButtonHorizontalPadding)
            .frame(
                width: isIconOnly ? PortixMetrics.toolbarButtonHeight : nil,
                height: PortixMetrics.toolbarButtonHeight
            )
            .background {
                RoundedRectangle(
                    cornerRadius: PortixRadius.toolbarButton,
                    style: .continuous
                )
                .fill(fillColor)
                .overlay {
                    RoundedRectangle(
                        cornerRadius: PortixRadius.toolbarButton,
                        style: .continuous
                    )
                    .fill(
                        foregroundColor.opacity(
                            configuration.isPressed ? 0.13 : (isHovered ? 0.06 : 0)
                        )
                    )
                }
            }
            .overlay {
                RoundedRectangle(
                    cornerRadius: PortixRadius.toolbarButton,
                    style: .continuous
                )
                .strokeBorder(borderColor, lineWidth: 1)
            }
            .contentShape(
                RoundedRectangle(
                    cornerRadius: PortixRadius.toolbarButton,
                    style: .continuous
                )
            )
            .opacity(isDisabled ? 0.52 : 1)
    }
}

struct PortixProtocolBadge: View {
    let kind: PortixProtocolKind

    var body: some View {
        Text(kind.title)
            .font(PortixTypography.protocolBadge)
            .foregroundStyle(textColor)
            .padding(.horizontal, 5)
            .frame(
                minWidth: kind == .bluetooth ? 24 : 30,
                minHeight: PortixMetrics.protocolBadgeHeight
            )
            .overlay {
                RoundedRectangle(
                    cornerRadius: PortixRadius.badge,
                    style: .continuous
                )
                .strokeBorder(PortixColors.border, lineWidth: 1)
            }
            .accessibilityLabel(kind.accessibilityTitle)
    }

    private var textColor: Color {
        switch kind {
        case .bluetooth: return PortixColors.textPrimary
        case .ssh: return PortixColors.accentForeground
        }
    }
}

struct PortixStatusDot: View {
    let status: PortixConnectionStatus
    var size: CGFloat = PortixMetrics.statusDotSize

    var body: some View {
        Circle()
            .fill(status.color)
            .frame(width: size, height: size)
            .accessibilityLabel(status.accessibilityTitle)
    }
}

struct PortixDivider: View {
    var axis: Axis = .horizontal

    var body: some View {
        Rectangle()
            .fill(PortixColors.border)
            .frame(
                width: axis == .vertical ? 1 : nil,
                height: axis == .horizontal ? 1 : nil
            )
            .accessibilityHidden(true)
    }
}

struct PortixSearchField: View {
    @Binding var text: String
    let prompt: String
    var onSubmit: () -> Void = {}

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: PortixSpacing.x2) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .regular))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(PortixColors.textSecondary)
                .accessibilityHidden(true)

            TextField(
                "",
                text: $text,
                prompt: Text(prompt).foregroundStyle(PortixColors.textSecondary)
            )
            .textFieldStyle(.plain)
            .font(PortixTypography.search)
            .foregroundStyle(PortixColors.textPrimary)
            .focused($isFocused)
            .onSubmit(onSubmit)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13, weight: .regular))
                        .symbolRenderingMode(.monochrome)
                        .foregroundStyle(PortixColors.textSecondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("清除搜索")
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: PortixMetrics.searchFieldHeight)
        .background(
            PortixColors.surface,
            in: RoundedRectangle(
                cornerRadius: PortixRadius.control,
                style: .continuous
            )
        )
        .overlay {
            RoundedRectangle(
                cornerRadius: PortixRadius.control,
                style: .continuous
            )
            .strokeBorder(
                isFocused ? PortixColors.accentForeground : PortixColors.border,
                lineWidth: 1
            )
        }
        .accessibilityLabel(prompt)
    }
}

struct PortixStatusText: View {
    let text: String
    var tone: PortixStatusTone = .secondary
    var systemImage: String?

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: PortixIconSize.compact, weight: .medium))
                    .symbolRenderingMode(.monochrome)
            }
            Text(text)
                .lineLimit(1)
        }
        .font(PortixTypography.status)
        .foregroundStyle(tone.color)
        .accessibilityElement(children: .combine)
    }
}

extension TerminalTransportFailure {
    /// Keeps transport diagnostics out of user-facing UI without changing the
    /// category or message stored by the transport layer.
    var portixDisplayMessage: String {
        switch category {
        case .invalidConfiguration:
            let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty ? "连接配置无效。" : detail
        case .connection:
            return "无法建立连接。请检查设备是否在线、地址和端口是否正确，以及网络或蓝牙连接状态。"
        case .timeout:
            return "连接超时。请检查网络或设备状态后重试。"
        case .authentication:
            return "SSH 握手或身份验证失败。请检查主机配置、用户名和密码。"
        case .hostKey:
            return "SSH 主机密钥验证未通过，连接已中止。"
        case .shell:
            return "SSH 已连接，但无法打开交互式终端。"
        case .write:
            return "无法向当前连接发送数据，请检查连接状态。"
        case .disconnected:
            return "连接已断开。"
        case .unknown:
            let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty ? "连接失败，请稍后重试。" : detail
        }
    }
}

enum PortixDialogTone {
    case error
    case warning
    case info

    var systemImage: String {
        switch self {
        case .error, .warning: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        }
    }

    var foregroundColor: Color {
        switch self {
        case .error: return PortixColors.errorForeground
        case .warning: return PortixColors.warning
        case .info: return PortixColors.accentForeground
        }
    }

    var backgroundColor: Color {
        switch self {
        case .error: return PortixColors.error.opacity(0.13)
        case .warning: return PortixColors.warning.opacity(0.13)
        case .info: return PortixColors.activeBackground
        }
    }
}

struct PortixAlertDialog: View {
    let title: String
    let message: String
    let tone: PortixDialogTone
    let primaryTitle: String
    let primarySystemImage: String
    let isPrimaryDestructive: Bool
    let secondaryTitle: String?
    let onPrimary: () -> Void
    let onSecondary: (() -> Void)?

    init(
        title: String,
        message: String,
        tone: PortixDialogTone = .error,
        primaryTitle: String = "知道了",
        primarySystemImage: String = "checkmark",
        isPrimaryDestructive: Bool = false,
        secondaryTitle: String? = nil,
        onPrimary: @escaping () -> Void,
        onSecondary: (() -> Void)? = nil
    ) {
        self.title = title
        self.message = message
        self.tone = tone
        self.primaryTitle = primaryTitle
        self.primarySystemImage = primarySystemImage
        self.isPrimaryDestructive = isPrimaryDestructive
        self.secondaryTitle = secondaryTitle
        self.onPrimary = onPrimary
        self.onSecondary = onSecondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: PortixSpacing.x3) {
                Image(systemName: tone.systemImage)
                    .font(.system(size: 18, weight: .semibold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(tone.foregroundColor)
                    .frame(width: 40, height: 40)
                    .background(
                        tone.backgroundColor,
                        in: RoundedRectangle(
                            cornerRadius: PortixRadius.control,
                            style: .continuous
                        )
                    )

                Text(title)
                    .font(PortixTypography.sheetTitle)
                    .foregroundStyle(PortixColors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(message)
                .font(PortixTypography.primary)
                .foregroundStyle(PortixColors.textSecondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: PortixSpacing.x2) {
                Spacer(minLength: 0)

                if let secondaryTitle, let onSecondary {
                    secondaryButton(
                        title: secondaryTitle,
                        action: onSecondary
                    )
                }

                primaryButton
            }
        }
        .padding(24)
        .frame(width: 460, alignment: .leading)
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
        .shadow(color: Color.black.opacity(0.3), radius: 24, x: 0, y: 12)
        .onExitCommand {
            if let onSecondary {
                onSecondary()
            } else {
                onPrimary()
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func secondaryButton(
        title: String,
        action: @escaping () -> Void
    ) -> some View {
        let button = PortixDialogSecondaryButton(
            title: title,
            action: action
        )
        if isPrimaryDestructive {
            button.keyboardShortcut(.defaultAction)
        } else {
            button.keyboardShortcut(.cancelAction)
        }
    }

    @ViewBuilder
    private var primaryButton: some View {
        let button = PortixDialogPrimaryButton(
            title: primaryTitle,
            systemImage: primarySystemImage,
            isDestructive: isPrimaryDestructive,
            action: onPrimary
        )
        if isPrimaryDestructive {
            button
        } else {
            button.keyboardShortcut(.defaultAction)
        }
    }
}

private struct PortixDialogPrimaryButton: View {
    let title: String
    let systemImage: String
    let isDestructive: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: PortixSpacing.x2) {
                Image(systemName: systemImage)
                    .font(.system(size: PortixIconSize.action, weight: .semibold))
                Text(title)
                    .font(PortixTypography.primaryButton)
                    .lineLimit(1)
            }
            .foregroundStyle(
                isDestructive ? PortixColors.onAccentForeground : PortixColors.onAccent
            )
            .padding(.horizontal, PortixMetrics.primaryButtonHorizontalPadding)
            .frame(height: PortixMetrics.primaryButtonHeight)
            .background(
                isDestructive ? PortixColors.error : PortixColors.accent,
                in: RoundedRectangle(
                    cornerRadius: PortixRadius.control,
                    style: .continuous
                )
            )
            .overlay {
                RoundedRectangle(
                    cornerRadius: PortixRadius.control,
                    style: .continuous
                )
                .fill(
                    PortixColors.background.opacity(isHovered ? 0.09 : 0)
                )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(title)
    }
}

private struct PortixDialogSecondaryButton: View {
    let title: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(PortixTypography.primaryButton)
                .foregroundStyle(PortixColors.textPrimary)
                .padding(.horizontal, 14)
                .frame(height: PortixMetrics.primaryButtonHeight)
                .background(
                    isHovered
                        ? PortixColors.textPrimary.opacity(0.07)
                        : PortixColors.surface,
                    in: RoundedRectangle(
                        cornerRadius: PortixRadius.control,
                        style: .continuous
                    )
                )
                .overlay {
                    RoundedRectangle(
                        cornerRadius: PortixRadius.control,
                        style: .continuous
                    )
                    .strokeBorder(PortixColors.border, lineWidth: 1)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(title)
    }
}

private struct PortixDialogOverlayModifier<Dialog: View>: ViewModifier {
    let isPresented: Bool
    let dialog: Dialog

    func body(content: Content) -> some View {
        ZStack {
            content
                .disabled(isPresented)

            if isPresented {
                Color.black
                    .opacity(0.38)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {}
                    .accessibilityHidden(true)

                dialog
                    .padding(16)
            }
        }
        .animation(.easeOut(duration: 0.12), value: isPresented)
    }
}

extension View {
    func portixDialogOverlay<Dialog: View>(
        isPresented: Bool,
        @ViewBuilder dialog: () -> Dialog
    ) -> some View {
        modifier(
            PortixDialogOverlayModifier(
                isPresented: isPresented,
                dialog: dialog()
            )
        )
    }
}

#if DEBUG
private struct PortixComponentGallery: View {
    @State private var searchText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            gallerySection("主按钮") {
                HStack(spacing: 12) {
                    PortixPrimaryButton(title: "添加连接") {}
                    PortixPrimaryButton(title: "添加连接", isDisabled: true) {}
                }
            }

            gallerySection("工具栏按钮") {
                HStack(spacing: 8) {
                    PortixToolbarButton(systemImage: "magnifyingglass", title: "查找") {}
                    PortixToolbarButton(
                        systemImage: "arrow.down.to.line",
                        title: "自动滚动",
                        isActive: true
                    ) {}
                    PortixToolbarButton(
                        systemImage: "doc.on.doc",
                        title: "复制全部",
                        isDisabled: true
                    ) {}
                    PortixToolbarButton(systemImage: "ellipsis", help: "更多") {}
                }
            }

            gallerySection("协议与连接状态") {
                HStack(spacing: 12) {
                    PortixProtocolBadge(kind: .bluetooth)
                    PortixProtocolBadge(kind: .ssh)
                    Divider()
                        .frame(height: 18)
                    statusItem(.disconnected, title: "未连接")
                    statusItem(.connecting, title: "连接中")
                    statusItem(.connected, title: "已连接")
                    statusItem(.failed, title: "失败")
                }
            }

            gallerySection("搜索框") {
                PortixSearchField(
                    text: $searchText,
                    prompt: "搜索已保存连接"
                )
                .frame(width: 247)
            }

            gallerySection("状态文字") {
                VStack(alignment: .leading, spacing: 7) {
                    PortixStatusText(text: "PORTIX", tone: .primary)
                    PortixStatusText(
                        text: "已连接 · 正在记录",
                        tone: .success,
                        systemImage: "record.circle.fill"
                    )
                    PortixStatusText(text: "等待设备响应", tone: .warning)
                    PortixStatusText(text: "连接失败", tone: .error)
                    PortixStatusText(text: "会话日志尚未开启", tone: .secondary)
                }
            }

            gallerySection("分割线") {
                PortixDivider()
                    .frame(width: 247)
            }
        }
        .padding(24)
        .frame(width: 430, alignment: .leading)
        .background(PortixColors.chrome)
    }

    private func gallerySection<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(PortixTypography.sectionHeader)
                .foregroundStyle(PortixColors.textSecondary)
            content()
        }
    }

    private func statusItem(
        _ status: PortixConnectionStatus,
        title: String
    ) -> some View {
        HStack(spacing: 5) {
            PortixStatusDot(status: status)
            Text(title)
                .font(PortixTypography.caption)
                .foregroundStyle(PortixColors.textPrimary)
        }
    }
}

#Preview("基础组件 · 深色") {
    PortixComponentGallery()
        .preferredColorScheme(.dark)
}

#Preview("基础组件 · 浅色") {
    PortixComponentGallery()
        .preferredColorScheme(.light)
}

#Preview("基础组件 · 跟随系统") {
    PortixComponentGallery()
}
#endif
