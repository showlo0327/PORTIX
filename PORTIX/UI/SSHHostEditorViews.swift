import SwiftUI

struct SSHHostEditorContext: Identifiable {
    enum Mode {
        case add
        case edit(SSHHostRecord)
    }

    let id = UUID()
    let mode: Mode

    init(mode: Mode) {
        self.mode = mode
    }
}

struct SSHHostEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var manager: SSHHostManagementModel
    let context: SSHHostEditorContext

    @State private var draft: SSHHostFormDraft
    @State private var saveError: String?
    @State private var newPassword = ""
    @State private var hasSavedPassword: Bool?
    @State private var deletePasswordOnSave = false
    @State private var showsDeletePasswordConfirmation = false
    @State private var showsPostCreatePasswordFailure = false
    @State private var selectedProtocol: RemoteConnectionProtocol = .ssh
    @State private var telnetHost = ""
    @State private var telnetPort = "23"
    @State private var telnetUsername = ""
    @State private var telnetPassword = ""
    @State private var showsTelnetUnavailable = false
    @FocusState private var focusedField: Field?

    private enum Field {
        case name
        case host
        case port
        case username
    }

    init(manager: SSHHostManagementModel, context: SSHHostEditorContext) {
        self.manager = manager
        self.context = context
        switch context.mode {
        case .add:
            _draft = State(initialValue: SSHHostFormDraft())
        case .edit(let record):
            _draft = State(initialValue: SSHHostFormDraft(record: record))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: BCSpace.x4) {
            VStack(alignment: .leading, spacing: BCSpace.x1) {
                Text(isEditing ? "编辑 SSH 主机" : "添加网络设备")
                    .font(BCFont.sheetTitle)
                Text(isEditing ? "更新 SSH 主机配置" : "选择协议并填写连接参数")
                    .font(BCFont.caption)
                    .foregroundStyle(BCColor.secondaryText)
            }

            Form {
                if !isEditing {
                    Picker("连接协议", selection: $selectedProtocol) {
                        ForEach(RemoteConnectionProtocol.allCases) { connectionProtocol in
                            Text(connectionProtocol.rawValue).tag(connectionProtocol)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: selectedProtocol) { _, newValue in
                        if newValue == .ssh, draft.portText == "23" {
                            draft.portText = "22"
                        } else if newValue == .telnet, telnetPort == "22" {
                            telnetPort = "23"
                        }
                    }
                }

                if selectedProtocol == .ssh || isEditing {
                    TextField("主机名称", text: $draft.name, prompt: Text("例如：核心交换机管理"))
                        .focused($focusedField, equals: .name)

                    TextField("IP 地址或域名", text: $draft.host, prompt: Text("例如：192.168.1.1 或 switch.example.com"))
                        .font(.body.monospaced())
                        .focused($focusedField, equals: .host)

                    TextField("SSH 端口", text: $draft.portText, prompt: Text("22"))
                        .font(.body.monospaced())
                        .focused($focusedField, equals: .port)
                        .onChange(of: draft.portText) { _, newValue in
                            let sanitized = String(
                                newValue.filter { "0123456789".contains($0) }.prefix(5)
                            )
                            if sanitized != newValue {
                                draft.portText = sanitized
                            }
                        }

                    TextField("用户名", text: $draft.username, prompt: Text("例如：admin"))
                        .focused($focusedField, equals: .username)

                    passwordSection

                    Picker("所属分组", selection: $draft.groupID) {
                        Text("未分组").tag(nil as UUID?)
                        ForEach(manager.groups) { group in
                            Text(group.name).tag(Optional(group.id))
                        }
                    }

                    Toggle("收藏 SSH 主机", isOn: $draft.isFavorite)
                    Toggle("启用此主机", isOn: $draft.isEnabled)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("备注")
                            .font(BCFont.primaryMedium)
                        TextEditor(text: $draft.notes)
                            .font(BCFont.primary)
                            .frame(minHeight: 76)
                            .overlay {
                                RoundedRectangle(cornerRadius: BCRadius.control)
                                    .strokeBorder(BCColor.separator.opacity(0.65), lineWidth: 0.5)
                            }
                    }
                } else {
                    TextField("IP 地址或域名", text: $telnetHost, prompt: Text("例如：192.168.1.1"))
                        .font(.body.monospaced())
                        .focused($focusedField, equals: .host)
                    TextField("Telnet 端口", text: $telnetPort, prompt: Text("23"))
                        .font(.body.monospaced())
                        .onChange(of: telnetPort) { _, newValue in
                            let sanitized = String(
                                newValue.filter { "0123456789".contains($0) }.prefix(5)
                            )
                            if sanitized != newValue {
                                telnetPort = sanitized
                            }
                        }
                    TextField("用户名（可选）", text: $telnetUsername, prompt: Text("登录后由设备提示时输入"))
                    SecureField("密码（可选）", text: $telnetPassword)
                    Label("当前版本尚未实现 Telnet 传输，保留原有占位入口。", systemImage: "info.circle")
                        .font(BCFont.caption)
                        .foregroundStyle(BCColor.secondaryText)
                }
            }
            .formStyle(.grouped)

            if let message = saveError
                ?? ((isEditing || selectedProtocol == .ssh) ? draft.validationError : nil) {
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(BCFont.status)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(buttonTitle) {
                    save()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(saveDisabled)
            }
        }
        .padding(BCSpace.x6)
        .frame(width: 480)
        .onAppear {
            focusedField = isEditing ? .host : .name
            if case .edit(let record) = context.mode {
                hasSavedPassword = manager.credentialStatus(for: record.id)
                if hasSavedPassword == nil {
                    saveError = "无法读取已保存密码状态，请稍后重试。"
                }
            } else {
                hasSavedPassword = false
            }
        }
        .confirmationDialog(
            "删除已保存的 SSH 密码？",
            isPresented: $showsDeletePasswordConfirmation,
            titleVisibility: .visible
        ) {
            Button("删除已保存密码", role: .destructive) {
                deletePasswordOnSave = true
                newPassword = ""
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("点击“保存”后将永久删除该主机的已保存密码，SSH 主机本身不会被删除。")
        }
        .alert("密码保存失败", isPresented: $showsPostCreatePasswordFailure) {
            Button("好") {
                dismiss()
            }
        } message: {
            Text("SSH 主机已创建并保留，但密码未能保存。请稍后编辑该主机重新设置密码。\n\(manager.errorMessage ?? "")")
        }
        .alert("Telnet 暂不可用", isPresented: $showsTelnetUnavailable) {
            Button("好", role: .cancel) {}
        } message: {
            Text("当前版本只保留了 Telnet 参数入口，尚未实现 Telnet 传输；该配置不会保存成 SSH 主机。")
        }
    }

    private var isEditing: Bool {
        if case .edit = context.mode {
            return true
        }
        return false
    }

    private func save() {
        saveError = nil
        if !isEditing, selectedProtocol == .telnet {
            guard !telnetHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  (1...65_535).contains(Int(telnetPort) ?? 0) else {
                saveError = "请填写有效的 Telnet 地址和端口"
                return
            }
            showsTelnetUnavailable = true
            return
        }
        switch context.mode {
        case .add:
            guard let record = manager.addHost(from: draft) else {
                saveError = manager.errorMessage ?? "无法保存 SSH 主机"
                return
            }
            if !newPassword.isEmpty,
               !manager.saveCredential(password: newPassword, for: record.id) {
                newPassword = ""
                showsPostCreatePasswordFailure = true
                return
            }
        case .edit(let record):
            guard manager.updateHost(record, with: draft) else {
                saveError = manager.errorMessage ?? "无法保存 SSH 主机"
                return
            }
            if deletePasswordOnSave {
                guard manager.deleteCredential(for: record.id) else {
                    saveError = "主机配置已更新，但密码删除失败：\(manager.errorMessage ?? "未知错误")"
                    return
                }
            } else if !newPassword.isEmpty,
                      !manager.saveCredential(password: newPassword, for: record.id) {
                saveError = "主机配置已更新，但密码更新失败：\(manager.errorMessage ?? "未知错误")"
                return
            }
        }
        newPassword = ""
        dismiss()
    }

    private var buttonTitle: String {
        if isEditing {
            return "保存"
        }
        return selectedProtocol == .ssh ? "添加" : "连接"
    }

    private var saveDisabled: Bool {
        if isEditing || selectedProtocol == .ssh {
            return draft.validationError != nil
        }
        return telnetHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !(1...65_535).contains(Int(telnetPort) ?? 0)
    }

    @ViewBuilder
    private var passwordSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("SSH 密码")
                .font(BCFont.primaryMedium)

            SecureField(
                passwordPrompt,
                text: $newPassword
            )
            .textFieldStyle(.roundedBorder)
            .onChange(of: newPassword) { _, _ in
                if !newPassword.isEmpty {
                    deletePasswordOnSave = false
                }
            }

            if isEditing {
                if hasSavedPassword == true {
                    HStack(spacing: BCSpace.x2) {
                        Label(
                            deletePasswordOnSave ? "保存时将删除已保存密码" : "已保存加密凭据",
                            systemImage: deletePasswordOnSave ? "key.slash" : "key.fill"
                        )
                        .font(BCFont.caption)
                        .foregroundStyle(deletePasswordOnSave ? .red : BCColor.secondaryText)
                        Spacer()
                        if deletePasswordOnSave {
                            Button("撤销删除") {
                                deletePasswordOnSave = false
                            }
                            .controlSize(.small)
                        } else if newPassword.isEmpty {
                            Button("删除已保存密码", role: .destructive) {
                                showsDeletePasswordConfirmation = true
                            }
                            .controlSize(.small)
                        }
                    }
                } else if hasSavedPassword == false {
                    Label("尚未保存密码", systemImage: "key")
                        .font(BCFont.caption)
                        .foregroundStyle(BCColor.secondaryText)
                } else {
                    Label("无法确定密码状态", systemImage: "exclamationmark.triangle")
                        .font(BCFont.caption)
                        .foregroundStyle(.orange)
                }
            }

            Text(passwordHelpText)
                .font(BCFont.caption)
                .foregroundStyle(BCColor.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }

    private var passwordPrompt: String {
        if !isEditing {
            return "可选，留空则不保存密码"
        }
        if hasSavedPassword == true {
            return deletePasswordOnSave ? "密码将在保存后删除" : "留空则保留当前密码"
        }
        return "可选，输入后保存到 PORTIX 密码库"
    }

    private var passwordHelpText: String {
        if deletePasswordOnSave {
            return "主机保存后，其已保存的加密密码将被删除。"
        }
        if !newPassword.isEmpty {
            return isEditing ? "保存时将更新该主机的加密密码。" : "主机会先创建，再将密码加密保存。"
        }
        if isEditing, hasSavedPassword == true {
            return "密码框不会回填已保存的密码；留空表示保持原密码不变。"
        }
        return "密码只会加密保存到 PORTIX 密码库，不会以明文写入数据库。"
    }
}

struct SSHHostGroupEditorContext: Identifiable {
    enum Mode {
        case add
        case rename(SSHHostGroupRecord)
    }

    let id = UUID()
    let mode: Mode

    init(mode: Mode) {
        self.mode = mode
    }
}

struct SSHHostGroupEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var manager: SSHHostManagementModel
    let context: SSHHostGroupEditorContext

    @State private var name: String
    @State private var saveError: String?
    @FocusState private var isNameFocused: Bool

    init(manager: SSHHostManagementModel, context: SSHHostGroupEditorContext) {
        self.manager = manager
        self.context = context
        switch context.mode {
        case .add:
            _name = State(initialValue: "")
        case .rename(let group):
            _name = State(initialValue: group.name)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: BCSpace.x4) {
            VStack(alignment: .leading, spacing: BCSpace.x1) {
                Text(isRenaming ? "重命名分组" : "新建 SSH 分组")
                    .font(BCFont.sheetTitle)
                Text("分组只用于整理 SSH 主机")
                    .font(BCFont.caption)
                    .foregroundStyle(BCColor.secondaryText)
            }

            TextField("分组名称", text: $name, prompt: Text("例如：核心机房"))
                .textFieldStyle(.roundedBorder)
                .focused($isNameFocused)
                .onSubmit {
                    save()
                }

            if let message = saveError {
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(BCFont.status)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(isRenaming ? "保存" : "新建") {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(BCSpace.x6)
        .frame(width: 380)
        .onAppear {
            isNameFocused = true
        }
    }

    private var isRenaming: Bool {
        if case .rename = context.mode {
            return true
        }
        return false
    }

    private func save() {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            saveError = "分组名称不能为空"
            return
        }
        saveError = nil
        switch context.mode {
        case .add:
            guard manager.addGroup(name: normalized) != nil else {
                saveError = manager.errorMessage ?? "无法创建分组"
                return
            }
        case .rename(let group):
            guard manager.renameGroup(id: group.id, name: normalized) else {
                saveError = manager.errorMessage ?? "无法重命名分组"
                return
            }
        }
        dismiss()
    }
}
