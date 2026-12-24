import SwiftUI

struct SSHOneTimePasswordPromptView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let prompt: SSHOneTimePasswordPrompt

    @State private var password = ""
    @State private var validationError: String?
    @FocusState private var isPasswordFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: PortixSpacing.x3) {
                Image(systemName: "key.horizontal.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(PortixColors.accentForeground)
                    .frame(width: 38, height: 38)
                    .background(
                        PortixColors.activeBackground,
                        in: RoundedRectangle(
                            cornerRadius: PortixRadius.control,
                            style: .continuous
                        )
                    )
                VStack(alignment: .leading, spacing: 3) {
                    Text("输入 SSH 密码")
                        .font(PortixTypography.sheetTitle)
                        .foregroundStyle(PortixColors.textPrimary)
                    Text("\(prompt.hostName) · \(prompt.destination)")
                        .font(PortixTypography.monospacedMetadata)
                        .foregroundStyle(PortixColors.textSecondary)
                        .lineLimit(1)
                }
            }

            SecureField("", text: $password, prompt: Text("SSH 密码"))
                .portixPromptInput()
                .focused($isPasswordFocused)
                .onSubmit {
                    connect()
                }

            if let validationError {
                Label(validationError, systemImage: "exclamationmark.circle.fill")
                    .font(PortixTypography.caption)
                    .foregroundStyle(PortixColors.errorForeground)
            }

            Text("该主机尚未保存密码。本次输入只用于当前连接，不会写入数据库或保留到下次启动。")
                .font(PortixTypography.caption)
                .foregroundStyle(PortixColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: PortixSpacing.x2) {
                Spacer()
                PromptSecondaryButton(title: "取消") {
                    model.cancelSSHOneTimePasswordPrompt()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                PortixPrimaryButton(
                    title: "连接",
                    systemImage: "network",
                    isDisabled: password.isEmpty
                ) {
                    connect()
                }
            }
        }
        .padding(24)
        .frame(width: 460)
        .background(PortixColors.canvas)
        .onAppear {
            isPasswordFocused = true
        }
    }

    private func connect() {
        guard !password.isEmpty else {
            validationError = "请输入 SSH 密码"
            return
        }
        let temporaryPassword = password
        password = ""
        model.connectSSHHostWithTemporaryPassword(
            hostID: prompt.hostID,
            password: temporaryPassword
        )
        dismiss()
    }
}

struct SSHHostKeyPromptView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let prompt: SSHHostKeyPrompt

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: PortixSpacing.x3) {
                Image(
                    systemName: isChanged
                        ? "exclamationmark.shield.fill"
                        : "checkmark.shield.fill"
                )
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(isChanged ? PortixColors.warning : PortixColors.accentForeground)
                .frame(width: 40, height: 40)
                .background(
                    isChanged
                        ? PortixColors.warning.opacity(0.13)
                        : PortixColors.activeBackground,
                    in: RoundedRectangle(
                        cornerRadius: PortixRadius.control,
                        style: .continuous
                    )
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(isChanged ? "SSH 主机密钥已变化" : "确认 SSH 主机身份")
                        .font(PortixTypography.sheetTitle)
                        .foregroundStyle(PortixColors.textPrimary)
                    Text("\(prompt.hostName) · \(prompt.host):\(prompt.port)")
                        .font(PortixTypography.monospacedMetadata)
                        .foregroundStyle(PortixColors.textSecondary)
                        .lineLimit(1)
                }
            }

            if isChanged {
                HStack(alignment: .top, spacing: PortixSpacing.x2) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(PortixColors.warning)
                    Text("该服务器返回的指纹与之前信任的记录不同。请仅在确认设备确实更换了密钥或系统已重装后继续。")
                        .font(PortixTypography.caption)
                        .foregroundStyle(PortixColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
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
                    .strokeBorder(PortixColors.warning.opacity(0.42), lineWidth: 1)
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                keyRow("算法", prompt.algorithm)
                keyRow("SHA-256 指纹", prompt.fingerprint)
                if case .changed(let previousFingerprint) = prompt.kind {
                    keyRow("之前信任的指纹", previousFingerprint)
                }
            }
            .padding(14)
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

            Text(
                isChanged
                    ? "继续后将使用新指纹替换已保存的信任记录。"
                    : "确认后将在本机保存此指纹，后续连接且指纹未变化时不再重复询问。"
            )
            .font(PortixTypography.caption)
            .foregroundStyle(PortixColors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: PortixSpacing.x2) {
                Spacer()
                PromptSecondaryButton(title: "取消连接") {
                    model.respondSSHHostKeyPrompt(trusted: false)
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                PortixPrimaryButton(
                    title: isChanged ? "替换指纹并继续" : "信任并继续",
                    systemImage: isChanged ? "arrow.triangle.2.circlepath" : "checkmark.shield",
                    isDisabled: false
                ) {
                    model.respondSSHHostKeyPrompt(trusted: true)
                    dismiss()
                }
            }
        }
        .padding(24)
        .frame(width: 520)
        .background(PortixColors.canvas)
    }

    private var isChanged: Bool {
        if case .changed = prompt.kind {
            return true
        }
        return false
    }

    private func keyRow(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(PortixTypography.caption)
                .foregroundStyle(PortixColors.textSecondary)
            Text(value)
                .font(PortixTypography.monospacedMetadata)
                .foregroundStyle(PortixColors.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct PromptSecondaryButton: View {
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
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private extension View {
    func portixPromptInput() -> some View {
        textFieldStyle(.plain)
            .font(PortixTypography.primary)
            .foregroundStyle(PortixColors.textPrimary)
            .tint(PortixColors.accentForeground)
            .padding(.horizontal, 10)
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
                .strokeBorder(PortixColors.border, lineWidth: 1)
            }
    }
}
