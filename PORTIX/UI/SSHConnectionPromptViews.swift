import SwiftUI

struct SSHOneTimePasswordPromptView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let prompt: SSHOneTimePasswordPrompt

    @State private var password = ""
    @State private var validationError: String?
    @FocusState private var isPasswordFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: BCSpace.x4) {
            HStack(spacing: BCSpace.x3) {
                Image(systemName: "key.horizontal.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 42, height: 42)
                    .background(
                        Color.accentColor.opacity(0.11),
                        in: RoundedRectangle(cornerRadius: 10)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text("输入 SSH 密码")
                        .font(BCFont.sheetTitle)
                    Text("\(prompt.hostName) · \(prompt.destination)")
                        .font(BCFont.monospacedMetadata)
                        .foregroundStyle(BCColor.secondaryText)
                        .lineLimit(1)
                }
            }

            SecureField("SSH 密码", text: $password)
                .textFieldStyle(.roundedBorder)
                .focused($isPasswordFocused)
                .onSubmit {
                    connect()
                }

            if let validationError {
                Label(validationError, systemImage: "exclamationmark.circle.fill")
                    .font(BCFont.status)
                    .foregroundStyle(.red)
            }

            Text("该主机尚未保存密码。本次输入只用于当前连接，不会写入数据库或保留到下次启动。")
                .font(BCFont.caption)
                .foregroundStyle(BCColor.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("取消") {
                    model.cancelSSHOneTimePasswordPrompt()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("连接") {
                    connect()
                }
                .buttonStyle(.borderedProminent)
                .disabled(password.isEmpty)
            }
        }
        .padding(BCSpace.x6)
        .frame(width: 440)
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
        VStack(alignment: .leading, spacing: BCSpace.x4) {
            HStack(spacing: BCSpace.x3) {
                Image(systemName: isChanged ? "exclamationmark.shield.fill" : "checkmark.shield.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(isChanged ? Color.orange : Color.accentColor)
                    .frame(width: 46, height: 46)
                    .background(
                        (isChanged ? Color.orange : Color.accentColor).opacity(0.11),
                        in: RoundedRectangle(cornerRadius: 11)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(isChanged ? "SSH 主机密钥已变化" : "确认 SSH 主机身份")
                        .font(BCFont.sheetTitle)
                    Text("\(prompt.hostName) · \(prompt.host):\(prompt.port)")
                        .font(BCFont.monospacedMetadata)
                        .foregroundStyle(BCColor.secondaryText)
                        .lineLimit(1)
                }
            }

            if isChanged {
                Label(
                    "该服务器返回的指纹与之前信任的记录不同。请仅在确认设备确实更换了密钥或系统已重装后继续。",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(BCFont.status)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: BCSpace.x2) {
                keyRow("算法", prompt.algorithm)
                keyRow("SHA-256 指纹", prompt.fingerprint)
                if case .changed(let previousFingerprint) = prompt.kind {
                    keyRow("之前信任的指纹", previousFingerprint)
                }
            }
            .padding(BCSpace.x3)
            .background(
                BCColor.control.opacity(0.75),
                in: RoundedRectangle(cornerRadius: BCRadius.panel)
            )

            Text(
                isChanged
                    ? "继续后将使用新指纹替换已保存的信任记录。"
                    : "确认后将在本机保存此指纹，后续连接且指纹未变化时不再重复询问。"
            )
            .font(BCFont.caption)
            .foregroundStyle(BCColor.secondaryText)
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("取消连接") {
                    model.respondSSHHostKeyPrompt(trusted: false)
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(isChanged ? "替换指纹并继续" : "信任并继续") {
                    model.respondSSHHostKeyPrompt(trusted: true)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(BCSpace.x6)
        .frame(width: 500)
    }

    private var isChanged: Bool {
        if case .changed = prompt.kind {
            return true
        }
        return false
    }

    private func keyRow(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(BCFont.caption)
                .foregroundStyle(BCColor.secondaryText)
            Text(value)
                .font(BCFont.monospacedMetadata)
                .foregroundStyle(BCColor.primaryText)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
