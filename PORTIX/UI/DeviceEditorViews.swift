import SwiftUI

struct DeviceEditorContext: Identifiable {
    enum Mode {
        case add
        case edit(DeviceRecord)
    }

    let id = UUID()
    let mode: Mode
    var name = ""
    var address = ""

    init(mode: Mode, name: String, address: String) {
        self.mode = mode
        self.name = name
        self.address = address
    }

    init(mode: Mode) {
        self.mode = mode
    }
}

struct DeviceEditorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let context: DeviceEditorContext

    @State private var name: String
    @State private var address: String
    @State private var isFavorite: Bool
    @State private var notes: String

    init(context: DeviceEditorContext) {
        self.context = context
        switch context.mode {
        case .add:
            _name = State(initialValue: context.name)
            _address = State(initialValue: context.address)
            _isFavorite = State(initialValue: false)
            _notes = State(initialValue: "")
        case .edit(let device):
            _name = State(initialValue: device.name)
            _address = State(initialValue: device.address)
            _isFavorite = State(initialValue: device.isFavorite)
            _notes = State(initialValue: device.notes)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            editorHeader

            VStack(alignment: .leading, spacing: 12) {
                formRow("显示名称") {
                    TextField("", text: $name, prompt: Text("例如：机房 WF610Pro"))
                        .portixLocalInput()
                }
                formRow("蓝牙地址") {
                    TextField(
                        "",
                        text: $address,
                        prompt: Text("AA:BB:CC:DD:EE:FF")
                    )
                    .portixLocalInput(monospaced: true)
                    .disabled(isEditing)
                    .opacity(isEditing ? 0.62 : 1)
                }

                HStack {
                    Spacer().frame(width: 86)
                    DeviceEditorToggle(title: "收藏到常用设备", isOn: $isFavorite)
                }

                formRow("备注") {
                    TextEditor(text: $notes)
                        .font(PortixTypography.primary)
                        .foregroundStyle(PortixColors.textPrimary)
                        .tint(PortixColors.accentForeground)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(minHeight: 72)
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

            HStack(spacing: PortixSpacing.x2) {
                Spacer()
                DeviceEditorSecondaryButton(title: "取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                PortixPrimaryButton(
                    title: isEditing ? "保存" : "添加",
                    systemImage: isEditing ? "checkmark" : "plus",
                    isDisabled: address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    save()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
        .background(PortixColors.canvas)
    }

    private var editorHeader: some View {
        HStack(spacing: PortixSpacing.x3) {
            Image(systemName: "wave.3.right")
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
                Text(isEditing ? "编辑设备" : "添加设备")
                    .font(PortixTypography.sheetTitle)
                    .foregroundStyle(PortixColors.textPrimary)
                Text("设备以蓝牙地址作为稳定唯一标识")
                    .font(PortixTypography.caption)
                    .foregroundStyle(PortixColors.textSecondary)
            }
        }
    }

    private func formRow<Content: View>(
        _ label: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(PortixTypography.caption)
                .foregroundStyle(PortixColors.textSecondary)
                .frame(width: 86, alignment: .leading)
                .padding(.top, 9)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var isEditing: Bool {
        if case .edit = context.mode { return true }
        return false
    }

    private func save() {
        switch context.mode {
        case .add:
            model.addManualDevice(
                name: name,
                address: address,
                favorite: isFavorite,
                notes: notes
            )
        case .edit(var device):
            device.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? device.address
                : name.trimmingCharacters(in: .whitespacesAndNewlines)
            device.isFavorite = isFavorite
            device.notes = notes
            model.updateDevice(device)
        }
        dismiss()
    }
}

struct PairingPromptView: View {
    @Environment(\.dismiss) private var dismiss
    let request: PairingRequest
    @ObservedObject var browser: BluetoothBrowser
    @State private var pin = "0000"

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: PortixSpacing.x3) {
                Image(systemName: "link.badge.plus")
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
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(PortixTypography.sheetTitle)
                        .foregroundStyle(PortixColors.textPrimary)
                    Text(request.deviceName)
                        .font(PortixTypography.primaryMedium)
                        .foregroundStyle(PortixColors.textPrimary)
                    Text(request.address)
                        .font(PortixTypography.monospacedMetadata)
                        .foregroundStyle(PortixColors.textSecondary)
                }
            }

            switch request.kind {
            case .pin:
                Text("设备要求输入 PIN。常见蓝牙串口适配器使用 0000 或 1234，请以设备说明为准。")
                    .font(PortixTypography.caption)
                    .foregroundStyle(PortixColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("", text: $pin, prompt: Text("PIN"))
                    .portixLocalInput(monospaced: true)
                    .frame(width: 180)
                HStack(spacing: PortixSpacing.x2) {
                    Spacer()
                    DeviceEditorSecondaryButton(title: "取消") {
                        browser.cancelPairing()
                        dismiss()
                    }
                    PortixPrimaryButton(
                        title: "发送 PIN",
                        systemImage: "checkmark",
                        isDisabled: pin.isEmpty || pin.utf8.count > 16
                    ) {
                        browser.replyPIN(pin)
                        dismiss()
                    }
                }

            case .numericComparison(let value):
                Text("请确认另一台设备显示的配对码是否为：")
                    .font(PortixTypography.caption)
                    .foregroundStyle(PortixColors.textSecondary)
                pairingCode(String(format: "%06u", value))
                HStack(spacing: PortixSpacing.x2) {
                    Spacer()
                    DeviceEditorSecondaryButton(title: "拒绝") {
                        browser.replyUserConfirmation(false)
                        dismiss()
                    }
                    PortixPrimaryButton(
                        title: "一致，确认配对",
                        systemImage: "checkmark"
                    ) {
                        browser.replyUserConfirmation(true)
                        dismiss()
                    }
                }

            case .passkey(let value):
                Text("请在另一台设备上输入以下配对码：")
                    .font(PortixTypography.caption)
                    .foregroundStyle(PortixColors.textSecondary)
                pairingCode(String(format: "%06u", value))
                HStack {
                    Spacer()
                    DeviceEditorSecondaryButton(title: "取消配对") {
                        browser.cancelPairing()
                        dismiss()
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 420)
        .background(PortixColors.canvas)
    }

    private func pairingCode(_ code: String) -> some View {
        Text(code)
            .font(PortixTypography.pairingCode)
            .foregroundStyle(PortixColors.accentForeground)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity)
            .padding(.vertical, PortixSpacing.x3)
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

    private var title: String {
        switch request.kind {
        case .pin: return "蓝牙设备要求 PIN"
        case .numericComparison: return "核对蓝牙配对码"
        case .passkey: return "在远程设备输入配对码"
        }
    }
}

private struct DeviceEditorToggle: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(
                        isOn ? PortixColors.accentForeground : PortixColors.textSecondary
                    )
                Text(title)
                    .font(PortixTypography.caption)
                    .foregroundStyle(PortixColors.textPrimary)
            }
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct DeviceEditorSecondaryButton: View {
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
    func portixLocalInput(monospaced: Bool = false) -> some View {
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
