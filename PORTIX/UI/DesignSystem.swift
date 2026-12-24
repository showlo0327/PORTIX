import AppKit
import SwiftUI

// Stage 1 introduces the shared visual language in `PortixTheme` and
// `PortixComponents`. These `BC*` declarations remain the compatibility layer
// for existing screens and are migrated screen by screen in later stages.
enum BCSpace {
    static let x1: CGFloat = 4
    static let x2: CGFloat = 8
    static let x3: CGFloat = 12
    static let x4: CGFloat = 16
    static let x6: CGFloat = 24
}

enum BCRadius {
    static let tag: CGFloat = 4
    static let control: CGFloat = 6
    static let panel: CGFloat = 8
    static let canvas: CGFloat = 10
}

enum BCMetrics {
    static let toolbarButton: CGFloat = 28
    static let controlHeight: CGFloat = 28
    static let tabBar: CGFloat = 32
    static let contextBar: CGFloat = 34
    static let deviceRow: CGFloat = 44
    static let peerRow: CGFloat = 40
    static let sectionHeader: CGFloat = 24
    static let sidebarMin: CGFloat = 240
    static let sidebarIdeal: CGFloat = 276
    static let sidebarMax: CGFloat = 320
    static let inspectorMin: CGFloat = 300
    static let inspectorIdeal: CGFloat = 320
    static let inspectorMax: CGFloat = 360
}

enum BCFont {
    static let brandTitle = Font.system(size: 13, weight: .semibold)
    static let brandSubtitle = Font.system(size: 10, weight: .regular)
    static let sheetTitle = Font.system(size: 17, weight: .semibold)
    static let primary = Font.system(size: 13, weight: .regular)
    static let primaryMedium = Font.system(size: 13, weight: .medium)
    static let status = Font.system(size: 12, weight: .medium)
    static let caption = Font.system(size: 11, weight: .regular)
    static let sectionHeader = Font.system(size: 11, weight: .semibold)
    static let pairingCode = Font.system(size: 28, weight: .semibold, design: .monospaced)
    static let monospacedUI = Font.system(size: 13, weight: .regular, design: .monospaced)
    static let monospacedMetadata = Font.system(size: 11, weight: .regular, design: .monospaced)
    static let monospacedCounter = Font.system(size: 11, weight: .medium, design: .monospaced)
}

enum BCColor {
    static let window = Color(nsColor: .windowBackgroundColor)
    static let control = Color(nsColor: .controlBackgroundColor)
    static let textBackground = Color(nsColor: .textBackgroundColor)
    static let primaryText = Color(nsColor: .labelColor)
    static let secondaryText = Color(nsColor: .secondaryLabelColor)
    static let tertiaryText = Color(nsColor: .tertiaryLabelColor)
    static let separator = Color(nsColor: .separatorColor)
    static let selection = Color(nsColor: .selectedContentBackgroundColor)
    static let subtleHover = Color.primary.opacity(0.065)
}

struct BCSectionHeader: View {
    let title: String
    let systemImage: String
    var count: Int?
    var action: (() -> Void)?
    var actionSystemImage: String = "plus"
    var actionHelp: String?

    var body: some View {
        HStack(spacing: 6) {
            Label(title, systemImage: systemImage)
                .font(BCFont.sectionHeader)
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(BCColor.secondaryText)
            Spacer()
            if let count {
                Text("\(count)")
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .foregroundStyle(BCColor.secondaryText)
            }
            if let action {
                Button(action: action) {
                    Image(systemName: actionSystemImage)
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .foregroundStyle(BCColor.secondaryText)
                .help(actionHelp ?? title)
            }
        }
        .frame(minHeight: BCMetrics.sectionHeader)
    }
}

struct BCIconButton: View {
    let systemImage: String
    let help: String
    var isActive: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(isActive ? Color.accentColor : BCColor.secondaryText)
                .frame(width: BCMetrics.toolbarButton, height: BCMetrics.toolbarButton)
                .background(
                    isHovered && !isDisabled ? BCColor.subtleHover : Color.clear,
                    in: RoundedRectangle(cornerRadius: BCRadius.control)
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

struct BCToolbarTextLabel: View {
    let systemImage: String
    let title: String
    var isActive: Bool = false
    var isEnabled: Bool = true
    var statusColor: Color?

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .symbolRenderingMode(.monochrome)
            Text(title)
                .font(BCFont.status)
                .lineLimit(1)
            if let statusColor {
                Circle()
                    .fill(statusColor)
                    .frame(width: 6, height: 6)
            }
        }
        .foregroundStyle(
            isActive
                ? Color.accentColor
                : (isEnabled ? BCColor.primaryText : BCColor.tertiaryText)
        )
        .padding(.horizontal, 8)
        .frame(height: 26)
        .contentShape(Rectangle())
    }
}

struct BCTextButton: View {
    let systemImage: String
    let title: String
    let help: String
    var isActive: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            BCToolbarTextLabel(
                systemImage: systemImage,
                title: title,
                isActive: isActive,
                isEnabled: !isDisabled
            )
            .background(
                isHovered && !isDisabled ? BCColor.subtleHover : Color.clear,
                in: RoundedRectangle(cornerRadius: BCRadius.control)
            )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(title)
    }
}

struct ConnectionPresentation {
    let title: String
    let detail: String?
    let fallbackBadge: String?
    let systemImage: String
    let color: Color
    let isProgress: Bool

    init(state: SPPConnectionState) {
        switch state {
        case .disconnected:
            title = "未连接"
            detail = nil
            fallbackBadge = nil
            systemImage = "circle"
            color = BCColor.secondaryText
            isProgress = false
        case .resolvingSDP:
            title = "正在查询 SPP 服务"
            detail = nil
            fallbackBadge = nil
            systemImage = "hourglass"
            color = .orange
            isProgress = true
        case .openingRFCOMM(let channelID, let compatibilityFallback):
            title = compatibilityFallback ? "正在打开兼容通道" : "正在打开 RFCOMM"
            detail = "CH \(channelID)"
            fallbackBadge = compatibilityFallback ? "SDP 回退" : nil
            systemImage = "hourglass"
            color = .orange
            isProgress = true
        case .connected(let channelID, let mtu, let compatibilityFallback):
            title = "已连接"
            detail = "CH \(channelID) · MTU \(mtu)"
            fallbackBadge = compatibilityFallback ? "SDP 回退" : nil
            systemImage = "checkmark.circle.fill"
            color = .green
            isProgress = false
        case .disconnecting:
            title = "正在断开"
            detail = nil
            fallbackBadge = nil
            systemImage = "arrow.triangle.2.circlepath"
            color = BCColor.secondaryText
            isProgress = true
        case .failed:
            title = "连接失败"
            detail = nil
            fallbackBadge = nil
            systemImage = "exclamationmark.triangle.fill"
            color = .red
            isProgress = false
        }
    }
}
