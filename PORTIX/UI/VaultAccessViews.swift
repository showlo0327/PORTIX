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

            Button(action: submit) {
                HStack(spacing: 8) {
                    if vaultSession.isProcessing {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(vaultSession.isProcessing ? "正在创建密码库…" : "创建并解锁")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(
                vaultSession.isProcessing
                    || password.isEmpty
                    || confirmation.isEmpty
            )

            Text("主密码不会保存，也无法找回。每次启动 PORTIX 都需要重新输入。")
                .font(BCFont.caption)
                .foregroundStyle(BCColor.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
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
            systemImage: "lock.fill",
            title: "解锁 PORTIX",
            subtitle: "输入主密码以访问本地设备和已保存的 SSH 设备密码。"
        ) {
            VaultSecureField(
                label: "PORTIX 主密码",
                prompt: "输入主密码",
                text: $password
            )
            .focused($isPasswordFocused)

            VaultInlineMessage(text: vaultSession.errorMessage)

            Button(action: submit) {
                HStack(spacing: 8) {
                    if vaultSession.isProcessing {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(vaultSession.isProcessing ? "正在解锁…" : "解锁")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(vaultSession.isProcessing || password.isEmpty)

            Text("密码库会在退出 PORTIX 时重新锁定。")
                .font(BCFont.caption)
                .foregroundStyle(BCColor.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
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
            BCColor.window
                .ignoresSafeArea()

            RadialGradient(
                colors: [
                    Color.accentColor.opacity(0.11),
                    Color.accentColor.opacity(0.025),
                    Color.clear
                ],
                center: .top,
                startRadius: 10,
                endRadius: 430
            )
            .ignoresSafeArea()

            VStack(spacing: 22) {
                VStack(spacing: 12) {
                    Image(systemName: systemImage)
                        .font(.system(size: 25, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 54, height: 54)
                        .background(
                            Color.accentColor.opacity(0.11),
                            in: RoundedRectangle(cornerRadius: 14)
                        )

                    VStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 23, weight: .semibold))
                            .foregroundStyle(BCColor.primaryText)
                        Text(subtitle)
                            .font(BCFont.primary)
                            .foregroundStyle(BCColor.secondaryText)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                VStack(alignment: .leading, spacing: 14) {
                    content
                }
                .frame(width: 342)
            }
            .padding(40)
        }
    }
}

private struct VaultSecureField: View {
    let label: String
    let prompt: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(BCFont.status)
                .foregroundStyle(BCColor.primaryText)
            SecureField(prompt, text: $text)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
        }
    }
}

private struct VaultInlineMessage: View {
    let text: String?

    var body: some View {
        if let text, !text.isEmpty {
            Label(text, systemImage: "exclamationmark.circle.fill")
                .font(BCFont.status)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct VaultLoadingView: View {
    let message: String

    var body: some View {
        ZStack {
            BCColor.window
                .ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.regular)
                Text(message)
                    .font(BCFont.primary)
                    .foregroundStyle(BCColor.secondaryText)
            }
        }
    }
}

private struct VaultLoadErrorView: View {
    @EnvironmentObject private var vaultSession: VaultSession

    var body: some View {
        ZStack {
            BCColor.window
                .ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.orange)
                Text("无法打开密码库")
                    .font(.system(size: 21, weight: .semibold))
                Text(vaultSession.errorMessage ?? "本地密码库数据暂时无法读取。")
                    .font(BCFont.primary)
                    .foregroundStyle(BCColor.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 360)
                Button("重试") {
                    vaultSession.prepare()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(40)
        }
    }
}
