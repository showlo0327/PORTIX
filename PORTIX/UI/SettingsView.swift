import AppKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var themeStore: PortixThemeStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var vaultSession: VaultSession
    @Environment(\.dismiss) private var dismiss

    let openLogSettings: () -> Void
    let openLogHistory: () -> Void

    @State private var selection: Section = .appearance
    @State private var isChangingMasterPassword = false
    @State private var vaultNotice: String?

    var body: some View {
        HStack(spacing: 0) {
            navigation
            PortixDivider(axis: .vertical)
            detail
        }
        .frame(width: 700, height: 520)
        .background(PortixColors.canvas)
        .accessibilityElement(children: .contain)
    }

    private var navigation: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: PortixSpacing.x2) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text("PORTIX")
                        .font(PortixTypography.brandTitle)
                        .foregroundStyle(PortixColors.textPrimary)
                    Text("设置")
                        .font(PortixTypography.caption)
                        .foregroundStyle(PortixColors.textSecondary)
                }
            }
            .padding(.horizontal, PortixSpacing.x3)
            .frame(height: 64)

            PortixDivider()

            VStack(spacing: 3) {
                ForEach(Section.allCases) { section in
                    SettingsNavigationRow(
                        section: section,
                        isSelected: selection == section
                    ) {
                        selection = section
                        if section != .vault {
                            isChangingMasterPassword = false
                            vaultNotice = nil
                        }
                    }
                }
            }
            .padding(PortixSpacing.x2)

            Spacer(minLength: PortixSpacing.x4)

            Text(appVersion)
                .font(PortixTypography.monospacedMetadata)
                .foregroundStyle(PortixColors.textSecondary)
                .padding(.horizontal, PortixSpacing.x3)
                .padding(.bottom, PortixSpacing.x3)
        }
        .frame(width: 172)
        .background(PortixColors.chrome)
    }

    private var detail: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: PortixSpacing.x3) {
                Image(
                    systemName: isChangingMasterPassword
                        ? "key.horizontal.fill"
                        : selection.systemImage
                )
                    .font(.system(size: 17, weight: .semibold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(PortixColors.accentForeground)
                    .frame(width: 36, height: 36)
                    .background(
                        PortixColors.activeBackground,
                        in: RoundedRectangle(
                            cornerRadius: PortixRadius.control,
                            style: .continuous
                        )
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(detailTitle)
                        .font(PortixTypography.sheetTitle)
                        .foregroundStyle(PortixColors.textPrimary)
                    Text(detailSubtitle)
                        .font(PortixTypography.caption)
                        .foregroundStyle(PortixColors.textSecondary)
                }

                Spacer()

                PortixToolbarButton(
                    systemImage: isChangingMasterPassword ? "chevron.left" : "xmark",
                    title: nil,
                    help: isChangingMasterPassword ? "返回密码库设置" : "关闭设置"
                ) {
                    if isChangingMasterPassword {
                        isChangingMasterPassword = false
                    } else {
                        dismiss()
                    }
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, PortixSpacing.x6)
            .frame(height: 72)

            PortixDivider()

            ScrollView {
                Group {
                    if isChangingMasterPassword {
                        VaultChangeMasterPasswordView(
                            onCancel: {
                                isChangingMasterPassword = false
                            },
                            onSuccess: {
                                isChangingMasterPassword = false
                                vaultNotice = "主密码已修改。下次启动 PORTIX 时请使用新密码解锁。"
                            }
                        )
                    } else {
                        switch selection {
                        case .appearance:
                            appearanceSettings
                        case .terminal:
                            terminalSettings
                        case .vault:
                            vaultSettings
                        case .logs:
                            logSettings
                        case .about:
                            aboutSettings
                        }
                    }
                }
                .padding(PortixSpacing.x6)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }

            if !isChangingMasterPassword {
                PortixDivider()

                HStack {
                    Spacer()
                    PortixPrimaryButton(
                        title: "完成",
                        systemImage: "checkmark"
                    ) {
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, PortixSpacing.x6)
                .frame(height: 58)
            }
        }
        .background(PortixColors.canvas)
    }

    private var detailTitle: String {
        isChangingMasterPassword ? "修改主密码" : selection.title
    }

    private var detailSubtitle: String {
        isChangingMasterPassword
            ? "验证当前密码并更新密码库密钥"
            : selection.subtitle
    }

    private var appearanceSettings: some View {
        VStack(alignment: .leading, spacing: PortixSpacing.x4) {
            SettingsSectionHeading(
                title: "窗口与控件",
                description: "选择 PORTIX 的外观。切换后立即生效，并会保留到下次启动。"
            )

            VStack(spacing: 0) {
                ForEach(Array(PortixThemeMode.allCases.enumerated()), id: \.element.id) { index, mode in
                    ThemeOptionRow(
                        mode: mode,
                        isSelected: themeStore.mode == mode
                    ) {
                        themeStore.select(mode)
                    }

                    if index < PortixThemeMode.allCases.count - 1 {
                        PortixDivider()
                            .padding(.leading, 46)
                    }
                }
            }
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
                .strokeBorder(PortixColors.border, lineWidth: 1)
            }

            Label(
                "系统开启“增强对比度”时，PORTIX 会自动使用高对比度配色。",
                systemImage: "accessibility"
            )
            .font(PortixTypography.caption)
            .foregroundStyle(PortixColors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var terminalSettings: some View {
        VStack(alignment: .leading, spacing: PortixSpacing.x4) {
            SettingsSectionHeading(
                title: "终端显示",
                description: "当前版本没有可调整的终端参数，以下为实际生效的显示规则。"
            )

            SettingsInfoGroup {
                SettingsInfoRow(
                    title: "默认文字",
                    detail: "随当前应用主题切换深色与浅色前景色"
                )
                PortixDivider()
                SettingsInfoRow(
                    title: "ANSI 颜色",
                    detail: "保留显式 16 色、256 色与 RGB 真彩色"
                )
                PortixDivider()
                SettingsInfoRow(
                    title: "终端字体",
                    detail: "macOS 系统等宽字体，13 pt"
                )
            }

            Text("自动换行、编码检测与终端导出当前不受支持，因此这里不提供对应开关。")
                .font(PortixTypography.caption)
                .foregroundStyle(PortixColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var vaultSettings: some View {
        VStack(alignment: .leading, spacing: PortixSpacing.x3) {
            SettingsSectionHeading(
                title: "本地密码库",
                description: "PORTIX 使用主密码保护保存在本机的 SSH 主机凭据。"
            )

            if let vaultNotice {
                Label(vaultNotice, systemImage: "checkmark.circle.fill")
                    .font(PortixTypography.primaryMedium)
                    .foregroundStyle(PortixColors.accentForeground)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, PortixSpacing.x3)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        PortixColors.activeBackground,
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
                            PortixColors.accentForeground.opacity(0.34),
                            lineWidth: 1
                        )
                    }
                    .accessibilityLabel(vaultNotice)
            }

            HStack(spacing: PortixSpacing.x2) {
                Image(systemName: vaultSession.isUnlocked ? "lock.open.fill" : "lock.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(
                        vaultSession.isUnlocked
                            ? PortixColors.accentForeground
                            : PortixColors.textSecondary
                    )
                Text(vaultSession.isUnlocked ? "密码库当前已解锁" : "密码库当前已锁定")
                    .font(PortixTypography.primaryMedium)
                    .foregroundStyle(PortixColors.textPrimary)
                Spacer()
                PortixStatusText(
                    text: vaultSession.isUnlocked ? "已解锁" : "已锁定",
                    tone: vaultSession.isUnlocked ? .success : .secondary,
                    systemImage: vaultSession.isUnlocked
                        ? "checkmark.circle.fill"
                        : "lock.fill"
                )
            }
            .padding(.horizontal, PortixSpacing.x3)
            .frame(height: 44)
            .background(
                vaultSession.isUnlocked
                    ? PortixColors.activeBackground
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

            SettingsInfoGroup {
                SettingsInfoRow(
                    title: "启动解锁",
                    detail: "每次启动 PORTIX 都需要输入主密码"
                )
                PortixDivider()
                SettingsInfoRow(
                    title: "重新锁定",
                    detail: "退出 PORTIX 后密码库自动锁定"
                )
                PortixDivider()
                SettingsInfoRow(
                    title: "凭据存储",
                    detail: "SSH 密码加密后保存在 PORTIX 本地密码库"
                )
            }

            VaultChangePasswordActionRow {
                vaultNotice = nil
                isChangingMasterPassword = true
            }
        }
    }

    private var logSettings: some View {
        VStack(alignment: .leading, spacing: PortixSpacing.x4) {
            SettingsSectionHeading(
                title: "会话日志",
                description: "管理会话日志的保存位置，或查看已经产生的日志文件。"
            )

            VStack(alignment: .leading, spacing: PortixSpacing.x2) {
                Text("当前保存位置")
                    .font(PortixTypography.caption.weight(.medium))
                    .foregroundStyle(PortixColors.textSecondary)
                Text(model.logFolderURL.path)
                    .font(PortixTypography.monospacedMetadata)
                    .foregroundStyle(PortixColors.textPrimary)
                    .textSelection(.enabled)
                    .lineLimit(3)
                    .truncationMode(.middle)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
                        .strokeBorder(PortixColors.border, lineWidth: 1)
                    }
            }

            HStack(spacing: PortixSpacing.x2) {
                SettingsSecondaryButton(
                    title: "更改保存位置…",
                    systemImage: "folder"
                ) {
                    openLogSettings()
                }
                SettingsSecondaryButton(
                    title: "查看历史日志…",
                    systemImage: "clock.arrow.circlepath"
                ) {
                    openLogHistory()
                }
            }
        }
    }

    private var aboutSettings: some View {
        VStack(spacing: PortixSpacing.x4) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 76, height: 76)
                .accessibilityHidden(true)

            VStack(spacing: 4) {
                Text("PORTIX")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(PortixColors.textPrimary)
                Text("专业、克制的 macOS 原生设备连接与终端工具")
                    .font(PortixTypography.primary)
                    .foregroundStyle(PortixColors.textSecondary)
                    .multilineTextAlignment(.center)
            }

            PortixDivider()
                .frame(width: 280)

            VStack(spacing: 7) {
                Text(appVersion)
                    .font(PortixTypography.monospacedMetadata)
                    .foregroundStyle(PortixColors.textPrimary)
                    .textSelection(.enabled)
                Text(copyright)
                    .font(PortixTypography.caption)
                    .foregroundStyle(PortixColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, PortixSpacing.x4)
    }

    private var appVersion: String {
        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String
        let build = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleVersion"
        ) as? String

        switch (version, build) {
        case let (.some(version), .some(build)):
            return "版本 \(version)（\(build)）"
        case let (.some(version), .none):
            return "版本 \(version)"
        default:
            return "PORTIX"
        }
    }

    private var copyright: String {
        Bundle.main.object(
            forInfoDictionaryKey: "NSHumanReadableCopyright"
        ) as? String ?? "Super powered by 关耳同学"
    }
}

private extension SettingsView {
    enum Section: String, CaseIterable, Identifiable {
        case appearance
        case terminal
        case vault
        case logs
        case about

        var id: String { rawValue }

        var title: String {
            switch self {
            case .appearance: return "外观"
            case .terminal: return "终端"
            case .vault: return "密码库"
            case .logs: return "会话日志"
            case .about: return "关于"
            }
        }

        var subtitle: String {
            switch self {
            case .appearance: return "主题与系统外观"
            case .terminal: return "当前生效的终端显示行为"
            case .vault: return "解锁状态与本地安全规则"
            case .logs: return "日志保存位置与历史记录"
            case .about: return "版本与应用信息"
            }
        }

        var systemImage: String {
            switch self {
            case .appearance: return "circle.lefthalf.filled"
            case .terminal: return "terminal"
            case .vault: return "lock.shield"
            case .logs: return "record.circle"
            case .about: return "info.circle"
            }
        }
    }
}

private struct SettingsNavigationRow: View {
    let section: SettingsView.Section
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: PortixSpacing.x2) {
                Image(systemName: section.systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                    .frame(width: 18)
                Text(section.title)
                    .font(PortixTypography.primaryMedium)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(
                isSelected ? PortixColors.accentForeground : PortixColors.textPrimary
            )
            .padding(.horizontal, PortixSpacing.x2)
            .frame(height: 34)
            .background(
                isSelected
                    ? PortixColors.activeBackground
                    : (isHovered ? PortixColors.textPrimary.opacity(0.05) : Color.clear),
                in: RoundedRectangle(
                    cornerRadius: PortixRadius.toolbarButton,
                    style: .continuous
                )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(section.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct SettingsSectionHeading: View {
    let title: String
    let description: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(PortixTypography.primaryMedium)
                .foregroundStyle(PortixColors.textPrimary)
            Text(description)
                .font(PortixTypography.caption)
                .foregroundStyle(PortixColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ThemeOptionRow: View {
    let mode: PortixThemeMode
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: PortixSpacing.x3) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(
                        isSelected
                            ? PortixColors.accentForeground
                            : PortixColors.textSecondary
                    )
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(PortixTypography.primaryMedium)
                        .foregroundStyle(PortixColors.textPrimary)
                    Text(description)
                        .font(PortixTypography.caption)
                        .foregroundStyle(PortixColors.textSecondary)
                }

                Spacer()

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(
                        isSelected
                            ? PortixColors.accentForeground
                            : PortixColors.textSecondary
                    )
            }
            .padding(.horizontal, PortixSpacing.x3)
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(
                isHovered
                    ? PortixColors.textPrimary.opacity(0.04)
                    : Color.clear
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(title)
        .accessibilityValue(isSelected ? "已选择" : "未选择")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var title: String {
        switch mode {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    private var description: String {
        switch mode {
        case .system: return "自动匹配 macOS 当前外观"
        case .light: return "暖白背景与深色文字"
        case .dark: return "深石墨背景与浅色文字"
        }
    }

    private var systemImage: String {
        switch mode {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }
}

private struct SettingsInfoGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
        }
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
            .strokeBorder(PortixColors.border, lineWidth: 1)
        }
    }
}

private struct SettingsInfoRow: View {
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: PortixSpacing.x4) {
            Text(title)
                .font(PortixTypography.caption.weight(.medium))
                .foregroundStyle(PortixColors.textSecondary)
                .frame(width: 78, alignment: .leading)
            Text(detail)
                .font(PortixTypography.primary)
                .foregroundStyle(PortixColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PortixSpacing.x3)
        .padding(.vertical, 11)
    }
}

private struct SettingsSecondaryButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: PortixIconSize.regular, weight: .medium))
                Text(title)
                    .font(PortixTypography.toolbarButton)
            }
            .foregroundStyle(PortixColors.textPrimary)
            .padding(.horizontal, 12)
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
    }
}

private struct VaultChangePasswordActionRow: View {
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: PortixSpacing.x3) {
                Image(systemName: "key.horizontal.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(PortixColors.accentForeground)
                    .frame(width: 32, height: 32)
                    .background(
                        PortixColors.activeBackground,
                        in: RoundedRectangle(
                            cornerRadius: PortixRadius.control,
                            style: .continuous
                        )
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text("修改主密码")
                        .font(PortixTypography.primaryMedium)
                        .foregroundStyle(PortixColors.textPrimary)
                    Text("修改 PORTIX 密码库的解锁密码。修改后，下次启动软件时需要使用新密码解锁。")
                        .font(PortixTypography.caption)
                        .foregroundStyle(PortixColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: PortixSpacing.x2)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(PortixColors.textSecondary)
            }
            .padding(.horizontal, PortixSpacing.x3)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isHovered
                    ? PortixColors.textPrimary.opacity(0.04)
                    : PortixColors.surface,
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
                .strokeBorder(PortixColors.border, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("修改密码库主密码")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("修改主密码")
        .accessibilityHint("打开修改主密码界面")
    }
}

private struct VaultChangeMasterPasswordView: View {
    @EnvironmentObject private var vaultSession: VaultSession

    let onCancel: () -> Void
    let onSuccess: () -> Void

    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var confirmation = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSectionHeading(
                title: "验证身份",
                description: "请输入当前主密码。修改成功后，本次运行仍保持解锁，下次启动 PORTIX 时使用新密码。"
            )

            VStack(alignment: .leading, spacing: 14) {
                VaultRevealablePasswordField(
                    label: "当前密码",
                    prompt: "输入当前主密码",
                    text: $currentPassword,
                    focusOnAppear: true
                )

                VaultRevealablePasswordField(
                    label: "新密码",
                    prompt: "至少 \(VaultSession.minimumMasterPasswordLength) 个字符",
                    text: $newPassword
                )

                VaultRevealablePasswordField(
                    label: "确认新密码",
                    prompt: "再次输入新主密码",
                    text: $confirmation
                )
            }

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                    .font(PortixTypography.caption)
                    .foregroundStyle(PortixColors.errorForeground)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }

            Text("PORTIX 只会用新主密码重新保护密码库密钥，已保存的 SSH 密码不会被删除或重建。")
                .font(PortixTypography.caption)
                .foregroundStyle(PortixColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: PortixSpacing.x2) {
                Spacer()

                SettingsSecondaryButton(
                    title: "取消",
                    systemImage: "xmark"
                ) {
                    onCancel()
                }

                PortixPrimaryButton(
                    title: "修改密码",
                    systemImage: "key.horizontal.fill",
                    isDisabled: !vaultSession.isUnlocked
                ) {
                    submit()
                }
            }
        }
        .onSubmit {
            submit()
        }
    }

    private func submit() {
        let currentCandidate = currentPassword
        let newCandidate = newPassword
        let confirmationCandidate = confirmation

        guard vaultSession.changeMasterPassword(
            currentPassword: currentCandidate,
            newPassword: newCandidate,
            confirmation: confirmationCandidate
        ) else {
            let failureMessage = vaultSession.errorMessage ?? "无法修改主密码，请稍后重试。"
            if failureMessage.contains("当前主密码不正确") {
                currentPassword = ""
            }
            errorMessage = failureMessage
            return
        }

        currentPassword = ""
        newPassword = ""
        confirmation = ""
        errorMessage = nil
        onSuccess()
    }
}

private struct VaultRevealablePasswordField: View {
    let label: String
    let prompt: String
    @Binding var text: String
    var focusOnAppear = false

    @State private var isRevealed = false
    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label)
                .font(PortixTypography.caption.weight(.medium))
                .foregroundStyle(PortixColors.textSecondary)

            HStack(spacing: PortixSpacing.x2) {
                textControl
                    .font(PortixTypography.primary)
                    .foregroundStyle(PortixColors.textPrimary)
                    .tint(PortixColors.accentForeground)
                    .focused($isFocused)
                    .accessibilityLabel(label)

                Button {
                    isRevealed.toggle()
                } label: {
                    Image(systemName: isRevealed ? "eye.slash" : "eye")
                        .font(.system(size: 13, weight: .medium))
                        .symbolRenderingMode(.monochrome)
                        .foregroundStyle(
                            isHovered
                                ? PortixColors.textPrimary
                                : PortixColors.textSecondary
                        )
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isHovered = $0 }
                .help(isRevealed ? "隐藏\(label)" : "显示\(label)")
                .accessibilityLabel(isRevealed ? "隐藏\(label)" : "显示\(label)")
            }
            .padding(.horizontal, 11)
            .frame(height: 38)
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
        }
        .onAppear {
            if focusOnAppear {
                isFocused = true
            }
        }
    }

    @ViewBuilder
    private var textControl: some View {
        if isRevealed {
            TextField(
                "",
                text: $text,
                prompt: Text(prompt).foregroundStyle(PortixColors.textSecondary)
            )
            .textFieldStyle(.plain)
        } else {
            SecureField(
                "",
                text: $text,
                prompt: Text(prompt).foregroundStyle(PortixColors.textSecondary)
            )
            .textFieldStyle(.plain)
        }
    }
}
