import SwiftUI

struct AppRootView: View {
    @EnvironmentObject private var coordinator: AppCoordinator
    @EnvironmentObject private var vaultSession: VaultSession

    var body: some View {
        Group {
            switch vaultSession.state {
            case .loading:
                VaultLoadingView(message: "正在检查本地密码库…")
            case .setupRequired, .initializing:
                VaultSetupView()
            case .locked, .unlocking:
                VaultUnlockView()
            case .unlocked:
                if let appModel = coordinator.appModel {
                    ContentView()
                        .environmentObject(appModel)
                } else {
                    VaultLoadingView(message: "正在准备 PORTIX…")
                        .onAppear {
                            coordinator.initializeBusinessIfUnlocked()
                        }
                }
            case .error:
                VaultLoadErrorView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            coordinator.prepareVault()
        }
        .onChange(of: vaultSession.state) { _, newState in
            coordinator.handleVaultState(newState)
        }
    }
}

private struct VaultSetupView: View {
    private enum Field {
        case password
        case confirmation
    }

    @EnvironmentObject private var vaultSession: VaultSession
    @State private var password = ""
    @State private var confirmation = ""
    @FocusState private var focusedField: Field?

    var body: some View {
        VaultAccessLayout(
            systemImage: "key.horizontal.fill",
            title: "设置 PORTIX 主密码",
            subtitle: "主密码用于解锁保存在这台 Mac 上的 SSH 设备密码。"
        ) {
            VaultSecureField(
                label: "主密码",
                prompt: "至少 \(VaultSession.minimumMasterPasswordLength) 个字符",
                text: $password
            )
            .focused($focusedField, equals: .password)

            VaultSecureField(
                label: "确认主密码",
                prompt: "再次输入主密码",
                text: $confirmation
            )
            .focused($focusedField, equals: .confirmation)

            VaultInlineMessage(text: vaultSession.errorMessage)

            PortixPrimaryButton(
                title: vaultSession.isProcessing ? "正在创建密码库…" : "创建并解锁",
                systemImage: vaultSession.isProcessing ? "hourglass" : "lock.open.fill",
                isDisabled: vaultSession.isProcessing
                    || password.isEmpty
                    || confirmation.isEmpty,
                isFullWidth: true,
                action: submit
            )

            Text("主密码不会保存，也无法找回。每次启动 PORTIX 都需要重新输入。")
                .font(PortixTypography.caption)
                .foregroundStyle(PortixColors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
        .onAppear {
            focusedField = .password
        }
        .onSubmit {
            submit()
        }
    }

    private func submit() {
        guard !vaultSession.isProcessing else { return }
        let candidate = password
        let confirmationCandidate = confirmation
        guard vaultSession.createVault(
            masterPassword: candidate,
            confirmation: confirmationCandidate
        ) else {
            return
        }
        password = ""
        confirmation = ""
        focusedField = nil
    }
}

private struct VaultUnlockView: View {
    @EnvironmentObject private var vaultSession: VaultSession
    @State private var password = ""
    @FocusState private var isPasswordFocused: Bool

    var body: some View {
        VaultAccessLayout(
            systemImage: "lock.shield.fill",
            title: "PORTIX已锁定",
            subtitle: "输入主密码以访问本地设备和已保存的 SSH 设备密码。"
        ) {
            VaultSecureField(
                label: "PORTIX 主密码",
                prompt: "",
                text: $password
            )
            .focused($isPasswordFocused)

            VaultInlineMessage(text: vaultSession.errorMessage)

            PortixPrimaryButton(
                title: vaultSession.isProcessing ? "正在解锁…" : "解锁",
                systemImage: vaultSession.isProcessing ? "hourglass" : "lock.open.fill",
                isDisabled: vaultSession.isProcessing || password.isEmpty,
                isFullWidth: true,
                action: submit
            )

            Text("密码库会在退出 PORTIX 时重新锁定。")
                .font(PortixTypography.caption)
                .foregroundStyle(PortixColors.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .onAppear {
            isPasswordFocused = true
        }
        .onSubmit {
            submit()
        }
    }

    private func submit() {
        guard !vaultSession.isProcessing else { return }
        let candidate = password
        let unlocked = vaultSession.unlock(masterPassword: candidate)
        password = ""
        if !unlocked {
            isPasswordFocused = true
        } else {
            isPasswordFocused = false
        }
    }
}

private struct VaultAccessLayout<Content: View>: View {
    let systemImage: String
    let title: String
    let subtitle: String
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            PortixColors.background
                .ignoresSafeArea()

            VStack(spacing: 0) {
                VaultLockMark(systemImage: systemImage)

                Text(title)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(PortixColors.textPrimary)
                    .padding(.top, 18)

                Text(subtitle)
                    .font(PortixTypography.primary)
                    .foregroundStyle(PortixColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 360)
                    .padding(.top, 8)

                VStack(alignment: .leading, spacing: 14) {
                    content
                }
                .frame(width: 360)
                .padding(.top, 26)
            }
            .padding(32)
            .background(
                PortixColors.chrome,
                in: RoundedRectangle(
                    cornerRadius: 12,
                    style: .continuous
                )
            )
            .overlay {
                RoundedRectangle(
                    cornerRadius: 12,
                    style: .continuous
                )
                .strokeBorder(PortixColors.border, lineWidth: 1)
            }
            .padding(40)
        }
    }
}

private struct VaultLockMark: View {
    let systemImage: String

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .fill(PortixColors.surface)
                .frame(width: 68, height: 68)
                .overlay {
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .strokeBorder(
                            PortixColors.accentForeground.opacity(0.48),
                            lineWidth: 1
                        )
                }

            Image(systemName: systemImage)
                .font(.system(size: 28, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(PortixColors.accentForeground)
        }
        .accessibilityHidden(true)
    }
}

private struct VaultSecureField: View {
    let label: String
    let prompt: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label)
                .font(PortixTypography.caption.weight(.medium))
                .foregroundStyle(PortixColors.textSecondary)

            SecureField("", text: $text, prompt: Text(prompt))
                .textFieldStyle(.plain)
                .font(PortixTypography.primary)
                .foregroundStyle(PortixColors.textPrimary)
                .tint(PortixColors.accentForeground)
                .padding(.horizontal, 12)
                .frame(height: 40)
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
}

private struct VaultInlineMessage: View {
    let text: String?

    var body: some View {
        if let text, !text.isEmpty {
            Label(text, systemImage: "exclamationmark.circle.fill")
                .font(PortixTypography.caption)
                .foregroundStyle(PortixColors.errorForeground)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct VaultLoadingView: View {
    let message: String

    var body: some View {
        ZStack {
            PortixColors.background
                .ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.regular)
                    .tint(PortixColors.accentForeground)
                Text(message)
                    .font(PortixTypography.primary)
                    .foregroundStyle(PortixColors.textSecondary)
            }
        }
    }
}

private struct VaultLoadErrorView: View {
    @EnvironmentObject private var vaultSession: VaultSession

    var body: some View {
        ZStack {
            PortixColors.background
                .ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(PortixColors.error)
                Text("无法打开密码库")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(PortixColors.textPrimary)
                Text(vaultSession.errorMessage ?? "本地密码库数据暂时无法读取。")
                    .font(PortixTypography.primary)
                    .foregroundStyle(PortixColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 360)
                PortixPrimaryButton(
                    title: "重试",
                    systemImage: "arrow.clockwise"
                ) {
                    vaultSession.prepare()
                }
            }
            .padding(40)
        }
    }
}
