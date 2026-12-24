import SwiftUI

/// Compatibility form retained for older call sites. Current connection
/// creation uses `SSHHostEditorView`.
struct RemoteConnectionView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft = RemoteConnectionDraft()
    @State private var showsUnavailableAlert = false
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case host
        case port
        case username
        case password
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: PortixSpacing.x3) {
                Image(systemName: draft.selectedProtocol == .ssh ? "network" : "terminal")
                    .font(.system(size: 18, weight: .semibold))
                    .symbolRenderingMode(.monochrome)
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
                    Text("连接远端设备")
                        .font(PortixTypography.sheetTitle)
                        .foregroundStyle(PortixColors.textPrimary)
                    Text("填写 SSH 或 Telnet 连接参数")
                        .font(PortixTypography.caption)
                        .foregroundStyle(PortixColors.textSecondary)
                }
            }

            protocolSelector

            VStack(alignment: .leading, spacing: 12) {
                formRow("主机地址") {
                    TextField(
                        "",
                        text: $draft.host,
                        prompt: Text("IP 地址或主机名")
                    )
                    .portixRemoteInput(monospaced: true)
                    .focused($focusedField, equals: .host)
                }

                formRow("端口号") {
                    TextField("", text: $draft.portText, prompt: Text("1–65535"))
                        .portixRemoteInput(monospaced: true)
                        .focused($focusedField, equals: .port)
                        .onChange(of: draft.portText) { _, newValue in
                            let sanitized = String(
                                newValue.filter { "0123456789".contains($0) }.prefix(5)
                            )
                            if sanitized != newValue {
                                draft.portText = sanitized
                            }
                        }
                }

                formRow("用户名") {
                    TextField("", text: $draft.username, prompt: Text("用户名"))
                        .portixRemoteInput()
                        .focused($focusedField, equals: .username)
                }

                formRow("密码") {
                    SecureField("", text: $draft.password, prompt: Text("密码"))
                        .portixRemoteInput()
                        .focused($focusedField, equals: .password)
                }
            }

            if !draft.portText.isEmpty, !draft.isPortValid {
                Label(
                    "端口必须是 1–65535 的整数",
                    systemImage: "exclamationmark.circle.fill"
                )
                .font(PortixTypography.caption)
                .foregroundStyle(PortixColors.errorForeground)
            }

            HStack(spacing: PortixSpacing.x2) {
                Spacer()

                RemoteConnectionSecondaryButton(title: "取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                PortixPrimaryButton(
                    title: "连接",
                    systemImage: "arrow.right",
                    isDisabled: !draft.canConnect
                ) {
                    showsUnavailableAlert = true
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 500)
        .background(PortixColors.canvas)
        .onAppear {
            focusedField = .host
        }
        .portixDialogOverlay(isPresented: showsUnavailableAlert) {
            PortixAlertDialog(
                title: "功能暂未实现",
                message: "\(draft.selectedProtocol.rawValue) 远端连接通信尚未实现，"
                    + "当前仅完成连接表单与交互界面。",
                tone: .info,
                primaryTitle: "知道了",
                onPrimary: {
                    showsUnavailableAlert = false
                }
            )
        }
    }

    private var protocolSelector: some View {
        HStack(spacing: 4) {
            ForEach(RemoteConnectionProtocol.allCases) { connectionProtocol in
                let isSelected = draft.selectedProtocol == connectionProtocol
                Button {
                    draft.selectProtocol(connectionProtocol)
                } label: {
                    HStack(spacing: 6) {
                        Image(
                            systemName: connectionProtocol == .ssh
                                ? "network"
                                : "terminal"
                        )
                        .font(.system(size: 12, weight: .medium))
                        Text(connectionProtocol.rawValue)
                            .font(PortixTypography.primaryMedium)
                    }
                    .foregroundStyle(
                        isSelected
                            ? PortixColors.accentForeground
                            : PortixColors.textSecondary
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: 32)
                    .background(
                        isSelected ? PortixColors.activeBackground : Color.clear,
                        in: RoundedRectangle(
                            cornerRadius: PortixRadius.toolbarButton,
                            style: .continuous
                        )
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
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

    private func formRow<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .top, spacing: PortixSpacing.x3) {
            Text(title)
                .font(PortixTypography.caption)
                .foregroundStyle(PortixColors.textSecondary)
                .frame(width: 76, alignment: .leading)
                .padding(.top, 9)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct RemoteConnectionSecondaryButton: View {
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
    }
}

private extension View {
    func portixRemoteInput(monospaced: Bool = false) -> some View {
        textFieldStyle(.plain)
            .font(
                monospaced
                    ? PortixTypography.monospacedUI
                    : PortixTypography.primary
            )
            .foregroundStyle(PortixColors.textPrimary)
            .tint(PortixColors.accentForeground)
            .padding(.horizontal, 10)
            .frame(height: 36)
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
