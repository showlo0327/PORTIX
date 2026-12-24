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
    @State private var telnetName = ""
    @State private var telnetHost = ""
    @State private var telnetPort = "23"
    @State private var telnetUsername = ""
    @State private var telnetPassword = ""
    @State private var telnetGroupID: UUID?
    @State private var telnetIsFavorite = false
    @State private var telnetIsEnabled = true
    @State private var telnetNotes = ""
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
        VStack(alignment: .leading, spacing: 18) {
            editorHeader

            if !isEditing {
                protocolSelector
            }

            VStack(alignment: .leading, spacing: 12) {
                connectionFields
            }

            if let message = validationMessage {
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(PortixTypography.caption)
                    .foregroundStyle(PortixColors.errorForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: PortixSpacing.x2) {
                Spacer()
                RemoteSecondaryButton(title: "取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                PortixPrimaryButton(
                    title: buttonTitle,
                    systemImage: isEditing ? "checkmark" : (selectedProtocol == .ssh ? "plus" : "network"),
                    isDisabled: saveDisabled
                ) {
                    save()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 540)
        .background(PortixColors.canvas)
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
        .portixDialogOverlay(isPresented: showsDeletePasswordConfirmation) {
            PortixAlertDialog(
                title: "删除已保存的 SSH 密码？",
                message: "点击“保存”后将永久删除该主机的已保存密码，SSH 主机本身不会被删除。",
                tone: .warning,
                primaryTitle: "删除已保存密码",
                primarySystemImage: "key.slash",
                isPrimaryDestructive: true,
                secondaryTitle: "取消",
                onPrimary: {
                    showsDeletePasswordConfirmation = false
                    deletePasswordOnSave = true
                    newPassword = ""
                },
                onSecondary: {
                    showsDeletePasswordConfirmation = false
                }
            )
        }
        .portixDialogOverlay(isPresented: showsPostCreatePasswordFailure) {
            PortixAlertDialog(
                title: "密码保存失败",
                message: "SSH 主机已创建并保留，但密码未能保存。请稍后编辑该主机重新设置密码。\n\(manager.errorMessage ?? "")",
                tone: .error,
                primaryTitle: "好",
                onPrimary: {
                    showsPostCreatePasswordFailure = false
                    dismiss()
                }
            )
        }
        .portixDialogOverlay(isPresented: showsTelnetUnavailable) {
            PortixAlertDialog(
                title: "Telnet 暂不可用",
                message: "当前版本只保留了 Telnet 参数入口，尚未实现 Telnet 传输；该配置不会保存成 SSH 主机。",
                tone: .info,
                primaryTitle: "知道了",
                onPrimary: {
                    showsTelnetUnavailable = false
                }
            )
        }
    }

    private var editorHeader: some View {
        HStack(spacing: PortixSpacing.x3) {
            Image(systemName: isEditing || selectedProtocol == .ssh ? "server.rack" : "terminal")
                .font(.system(size: 18, weight: .medium))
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
                Text(isEditing ? "编辑 SSH 主机" : "添加网络设备")
                    .font(PortixTypography.sheetTitle)
                    .foregroundStyle(PortixColors.textPrimary)
                Text(editorSubtitle)
                    .font(PortixTypography.caption)
                    .foregroundStyle(PortixColors.textSecondary)
            }
        }
    }

    private var editorSubtitle: String {
        if isEditing {
            return "更新 SSH 主机配置"
        }
        return selectedProtocol == .ssh
            ? "填写 SSH 主机连接参数"
            : "Telnet 参数占位，当前版本暂不可连接"
    }

    private var protocolSelector: some View {
        HStack(spacing: 4) {
            ForEach(RemoteConnectionProtocol.allCases) { connectionProtocol in
                let isSelected = selectedProtocol == connectionProtocol
                Button {
                    selectedProtocol = connectionProtocol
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
        .onChange(of: selectedProtocol) { _, newValue in
            if newValue == .ssh, draft.portText == "23" {
                draft.portText = "22"
            } else if newValue == .telnet, telnetPort == "22" {
                telnetPort = "23"
            }
        }
    }

    @ViewBuilder
    private var connectionFields: some View {
        if selectedProtocol == .ssh || isEditing {
            formRow("主机名称") {
                TextField("", text: $draft.name, prompt: Text("例如：核心交换机管理"))
                    .portixFormInput()
                    .focused($focusedField, equals: .name)
            }

            formRow("IP 地址或域名") {
                TextField(
                    "",
                    text: $draft.host,
                    prompt: Text("例如：192.168.1.1 或 switch.example.com")
                )
                .portixFormInput(monospaced: true)
                .focused($focusedField, equals: .host)
            }

            formRow("SSH 端口") {
                TextField("", text: $draft.portText, prompt: Text("22"))
                    .portixFormInput(monospaced: true)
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
                TextField("", text: $draft.username, prompt: Text("例如：admin"))
                    .portixFormInput()
                    .focused($focusedField, equals: .username)
            }

            formRow("SSH 密码") {
                passwordSection
            }

            formRow("所属分组") {
                groupPicker(selection: $draft.groupID)
            }
            .zIndex(10)

            HStack(spacing: PortixSpacing.x2) {
                Spacer().frame(width: 92)
                RemoteOptionToggle(title: "收藏 SSH 主机", isOn: $draft.isFavorite)
                RemoteOptionToggle(title: "启用此主机", isOn: $draft.isEnabled)
            }

            formRow("备注") {
                notesEditor(text: $draft.notes)
            }
        } else {
            formRow("主机名称") {
                TextField("", text: $telnetName, prompt: Text("例如：核心交换机管理"))
                    .portixFormInput()
                    .focused($focusedField, equals: .name)
            }

            formRow("IP 地址或域名") {
                TextField(
                    "",
                    text: $telnetHost,
                    prompt: Text("例如：192.168.1.1 或 switch.example.com")
                )
                .portixFormInput(monospaced: true)
                .focused($focusedField, equals: .host)
            }

            formRow("Telnet 端口") {
                TextField("", text: $telnetPort, prompt: Text("23"))
                    .portixFormInput(monospaced: true)
                    .focused($focusedField, equals: .port)
                    .onChange(of: telnetPort) { _, newValue in
                        let sanitized = String(
                            newValue.filter { "0123456789".contains($0) }.prefix(5)
                        )
                        if sanitized != newValue {
                            telnetPort = sanitized
                        }
                    }
            }

            formRow("用户名") {
                TextField(
                    "",
                    text: $telnetUsername,
                    prompt: Text("例如：admin，可留空")
                )
                .portixFormInput()
                .focused($focusedField, equals: .username)
            }

            formRow("Telnet 密码") {
                SecureField("", text: $telnetPassword, prompt: Text("可选，占位配置不会保存"))
                    .portixFormInput()
            }

            formRow("所属分组") {
                groupPicker(selection: $telnetGroupID)
            }
            .zIndex(10)

            HStack(spacing: PortixSpacing.x2) {
                Spacer().frame(width: 92)
                RemoteOptionToggle(title: "收藏 Telnet 设备", isOn: $telnetIsFavorite)
                RemoteOptionToggle(title: "启用此连接", isOn: $telnetIsEnabled)
            }

            formRow("备注") {
                notesEditor(text: $telnetNotes)
            }

            HStack(alignment: .top, spacing: PortixSpacing.x2) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(PortixColors.warning)
                Text("当前版本尚未实现 Telnet 传输，本页仅保留与 SSH 一致的连接选项，不会保存该配置。")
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
                .strokeBorder(PortixColors.border, lineWidth: 1)
            }
        }
    }

    private var validationMessage: String? {
        saveError ?? ((isEditing || selectedProtocol == .ssh) ? draft.validationError : nil)
    }

    private func formRow<Content: View>(
        _ label: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .top, spacing: PortixSpacing.x3) {
            Text(label)
                .font(PortixTypography.caption)
                .foregroundStyle(PortixColors.textSecondary)
                .frame(width: 92, alignment: .leading)
                .padding(.top, 9)

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func groupPicker(selection: Binding<UUID?>) -> some View {
        PortixGroupDropdown(
            selection: selection,
            groups: manager.groups
        )
    }

    private func notesEditor(text: Binding<String>) -> some View {
        TextEditor(text: text)
            .font(PortixTypography.primary)
            .foregroundStyle(PortixColors.textPrimary)
            .tint(PortixColors.accentForeground)
            .scrollContentBackground(.hidden)
            .padding(6)
            .frame(minHeight: 68)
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
        VStack(alignment: .leading, spacing: 8) {
            SecureField(
                "",
                text: $newPassword,
                prompt: Text(passwordPrompt)
            )
            .portixFormInput()
            .onChange(of: newPassword) { _, _ in
                if !newPassword.isEmpty {
                    deletePasswordOnSave = false
                }
            }

            if isEditing {
                if hasSavedPassword == true {
                    HStack(spacing: PortixSpacing.x2) {
                        Label(
                            deletePasswordOnSave ? "保存时将删除已保存密码" : "已保存加密凭据",
                            systemImage: deletePasswordOnSave ? "key.slash" : "key.fill"
                        )
                        .font(PortixTypography.caption)
                        .foregroundStyle(
                            deletePasswordOnSave
                                ? PortixColors.errorForeground
                                : PortixColors.textSecondary
                        )
                        Spacer()
                        if deletePasswordOnSave {
                            Button("撤销删除") {
                                deletePasswordOnSave = false
                            }
                            .buttonStyle(.plain)
                            .font(PortixTypography.caption.weight(.medium))
                            .foregroundStyle(PortixColors.accentForeground)
                        } else if newPassword.isEmpty {
                            Button("删除已保存密码") {
                                showsDeletePasswordConfirmation = true
                            }
                            .buttonStyle(.plain)
                            .font(PortixTypography.caption.weight(.medium))
                            .foregroundStyle(PortixColors.errorForeground)
                        }
                    }
                } else if hasSavedPassword == false {
                    Label("尚未保存密码", systemImage: "key")
                        .font(PortixTypography.caption)
                        .foregroundStyle(PortixColors.textSecondary)
                } else {
                    Label("无法确定密码状态", systemImage: "exclamationmark.triangle")
                        .font(PortixTypography.caption)
                        .foregroundStyle(PortixColors.warning)
                }
            }

            Text(passwordHelpText)
                .font(PortixTypography.caption)
                .foregroundStyle(PortixColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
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

private struct RemoteSecondaryButton: View {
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

private struct RemoteOptionToggle: View {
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
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "已开启" : "已关闭")
    }
}

private struct PortixGroupDropdown: View {
    @Binding var selection: UUID?
    let groups: [SSHHostGroupRecord]

    @State private var isExpanded = false

    var body: some View {
        let selectedName = selection.flatMap { selectedID in
            groups.first(where: { $0.id == selectedID })?.name
        } ?? "未分组"

        Button {
            isExpanded.toggle()
        } label: {
            HStack(spacing: PortixSpacing.x2) {
                Image(systemName: "folder")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(PortixColors.textSecondary)
                Text(selectedName)
                    .font(PortixTypography.primary)
                    .foregroundStyle(PortixColors.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(
                        isExpanded
                            ? PortixColors.accentForeground
                            : PortixColors.textSecondary
                    )
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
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
                .strokeBorder(
                    isExpanded ? PortixColors.accentForeground : PortixColors.border,
                    lineWidth: 1
                )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topLeading) {
            if isExpanded {
                groupOptions
                    .offset(y: 40)
            }
        }
        .zIndex(isExpanded ? 100 : 0)
        .onExitCommand {
            isExpanded = false
        }
        .help("所属分组")
        .accessibilityLabel("所属分组，当前为\(selectedName)")
    }

    private var groupOptions: some View {
        let rowCount = groups.count + 1
        let contentHeight = min(CGFloat(rowCount) * 32 + 8, 200)

        return ScrollView(.vertical, showsIndicators: rowCount > 6) {
            VStack(spacing: 2) {
                groupOption(title: "未分组", systemImage: "tray", id: nil)
                ForEach(groups) { group in
                    groupOption(
                        title: group.name,
                        systemImage: "folder",
                        id: group.id
                    )
                }
            }
            .padding(4)
        }
        .frame(height: contentHeight)
        .frame(maxWidth: .infinity)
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
            .strokeBorder(PortixColors.elevatedBorder, lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.24), radius: 16, x: 0, y: 7)
    }

    private func groupOption(
        title: String,
        systemImage: String,
        id: UUID?
    ) -> some View {
        let isSelected = selection == id
        return Button {
            selection = id
            isExpanded = false
        } label: {
            HStack(spacing: PortixSpacing.x2) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 16)
                Text(title)
                    .font(PortixTypography.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                }
            }
            .foregroundStyle(
                isSelected ? PortixColors.accentForeground : PortixColors.textPrimary
            )
            .padding(.horizontal, 8)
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
    }
}

private extension View {
    func portixFormInput(monospaced: Bool = false) -> some View {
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
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: PortixSpacing.x3) {
                Image(systemName: isRenaming ? "folder.badge.gearshape" : "folder.badge.plus")
                    .font(.system(size: 17, weight: .semibold))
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

                Text(isRenaming ? "重命名分组" : "新建 SSH 分组")
                    .font(PortixTypography.sheetTitle)
                    .foregroundStyle(PortixColors.textPrimary)
            }

            TextField("", text: $name)
                .portixFormInput()
                .focused($isNameFocused)
                .onSubmit {
                    save()
                }

            if let message = saveError {
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(PortixTypography.caption)
                    .foregroundStyle(PortixColors.errorForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: PortixSpacing.x2) {
                Spacer()
                RemoteSecondaryButton(title: "取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                PortixPrimaryButton(
                    title: isRenaming ? "保存" : "新建",
                    systemImage: isRenaming ? "checkmark" : "plus",
                    isDisabled: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    save()
                }
            }
        }
        .padding(24)
        .frame(width: 400, alignment: .leading)
        .background(PortixColors.canvas)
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
