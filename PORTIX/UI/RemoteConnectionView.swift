import SwiftUI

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
        VStack(alignment: .leading, spacing: BCSpace.x6) {
            VStack(alignment: .leading, spacing: BCSpace.x1) {
                Text("连接远端设备")
                    .font(BCFont.sheetTitle)
                Text("填写 SSH 或 Telnet 连接参数")
                    .font(BCFont.caption)
                    .foregroundStyle(BCColor.secondaryText)
            }

            Grid(alignment: .leading, horizontalSpacing: BCSpace.x3, verticalSpacing: BCSpace.x3) {
                GridRow {
                    fieldLabel("连接协议")
                    Picker("连接协议", selection: protocolBinding) {
                        ForEach(RemoteConnectionProtocol.allCases) { connectionProtocol in
                            Text(connectionProtocol.rawValue)
                                .tag(connectionProtocol)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 280, alignment: .leading)
                }

                GridRow {
                    fieldLabel("主机地址")
                    TextField("IP 地址或主机名", text: $draft.host)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .host)
                        .frame(width: 280)
                }

                GridRow {
                    fieldLabel("端口号")
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("1–65535", text: $draft.portText)
                            .textFieldStyle(.roundedBorder)
                            .focused($focusedField, equals: .port)
                            .frame(width: 280)
                            .onChange(of: draft.portText) { _, newValue in
                                let sanitized = String(
                                    newValue.filter { "0123456789".contains($0) }.prefix(5)
                                )
                                if sanitized != newValue {
                                    draft.portText = sanitized
                                }
                            }
                        if !draft.portText.isEmpty, !draft.isPortValid {
                            Text("端口必须是 1–65535 的整数")
                                .font(BCFont.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }

                GridRow {
                    fieldLabel("用户名")
                    TextField("用户名", text: $draft.username)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .username)
                        .frame(width: 280)
                }

                GridRow {
                    fieldLabel("密码")
                    SecureField("密码", text: $draft.password)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .password)
                        .frame(width: 280)
                }
            }

            HStack {
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("连接") {
                    showsUnavailableAlert = true
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(!draft.canConnect)
            }
        }
        .padding(BCSpace.x6)
        .frame(width: 460)
        .onAppear {
            focusedField = .host
        }
        .alert("功能暂未实现", isPresented: $showsUnavailableAlert) {
            Button("好", role: .cancel) {}
        } message: {
            Text("\(draft.selectedProtocol.rawValue) 远端连接通信尚未实现，当前仅完成连接表单与交互界面。")
        }
    }

    private var protocolBinding: Binding<RemoteConnectionProtocol> {
        Binding(
            get: { draft.selectedProtocol },
            set: { draft.selectProtocol($0) }
        )
    }

    private func fieldLabel(_ title: String) -> some View {
        Text(title)
            .font(BCFont.primary)
            .foregroundStyle(BCColor.secondaryText)
            .frame(width: 72, alignment: .trailing)
            .gridColumnAlignment(.trailing)
    }
}
