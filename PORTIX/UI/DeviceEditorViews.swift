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
        VStack(alignment: .leading, spacing: BCSpace.x4) {
            VStack(alignment: .leading, spacing: BCSpace.x1) {
                Text(isEditing ? "编辑设备" : "添加设备")
                    .font(BCFont.sheetTitle)
                Text("设备以蓝牙地址作为稳定唯一标识")
                    .font(BCFont.caption)
                    .foregroundStyle(BCColor.secondaryText)
            }

            Form {
                TextField("显示名称", text: $name, prompt: Text("例如：机房 WF610Pro"))
                TextField("蓝牙地址", text: $address, prompt: Text("AA:BB:CC:DD:EE:FF"))
                    .font(.body.monospaced())
                    .disabled(isEditing)
                Toggle("收藏到常用设备", isOn: $isFavorite)
                VStack(alignment: .leading, spacing: 6) {
                    Text("备注")
                        .font(BCFont.primaryMedium)
                    TextEditor(text: $notes)
                        .font(BCFont.primary)
                        .frame(minHeight: 72)
                        .overlay {
                            RoundedRectangle(cornerRadius: BCRadius.control)
                                .strokeBorder(BCColor.separator.opacity(0.65), lineWidth: 0.5)
                        }
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isEditing ? "保存" : "添加") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(BCSpace.x6)
        .frame(width: 440)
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
        VStack(alignment: .leading, spacing: BCSpace.x4) {
            VStack(alignment: .leading, spacing: BCSpace.x1) {
                Text(title)
                    .font(BCFont.sheetTitle)
                Text(request.deviceName)
                    .font(BCFont.primaryMedium)
                Text(request.address)
                    .font(BCFont.monospacedMetadata)
                    .foregroundStyle(BCColor.secondaryText)
            }

            switch request.kind {
            case .pin:
                Text("设备要求输入 PIN。常见蓝牙串口适配器使用 0000 或 1234，请以设备说明为准。")
                    .font(BCFont.status)
                    .foregroundStyle(BCColor.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("PIN", text: $pin)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                HStack {
                    Spacer()
                    Button("取消") {
                        browser.cancelPairing()
                        dismiss()
                    }
                    Button("发送 PIN") {
                        browser.replyPIN(pin)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(pin.isEmpty || pin.utf8.count > 16)
                }

            case .numericComparison(let value):
                Text("请确认另一台设备显示的配对码是否为：")
                    .font(BCFont.status)
                    .foregroundStyle(BCColor.secondaryText)
                Text(String(format: "%06u", value))
                    .font(BCFont.pairingCode)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, BCSpace.x2)
                HStack {
                    Spacer()
                    Button("拒绝") {
                        browser.replyUserConfirmation(false)
                        dismiss()
                    }
                    Button("一致，确认配对") {
                        browser.replyUserConfirmation(true)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                }

            case .passkey(let value):
                Text("请在另一台设备上输入以下配对码：")
                    .font(BCFont.status)
                    .foregroundStyle(BCColor.secondaryText)
                Text(String(format: "%06u", value))
                    .font(BCFont.pairingCode)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, BCSpace.x2)
                HStack {
                    Spacer()
                    Button("取消配对") {
                        browser.cancelPairing()
                        dismiss()
                    }
                }
            }
        }
        .padding(BCSpace.x6)
        .frame(width: 400)
    }

    private var title: String {
        switch request.kind {
        case .pin: return "蓝牙设备要求 PIN"
        case .numericComparison: return "核对蓝牙配对码"
        case .passkey: return "在远程设备输入配对码"
        }
    }
}
