import AppKit
import SwiftUI
import UniformTypeIdentifiers

private enum UnifiedSidebarItem: Identifiable {
    case bluetooth(DeviceRecord)
    case ssh(SSHHostRecord)

    var id: UnifiedDeviceSelection {
        switch self {
        case .bluetooth(let device):
            return .bluetooth(device.address)
        case .ssh(let host):
            return .ssh(host.id)
        }
    }

    var name: String {
        switch self {
        case .bluetooth(let device):
            return device.name
        case .ssh(let host):
            return host.name
        }
    }

    var lastConnectedAt: Date? {
        switch self {
        case .bluetooth(let device):
            return device.lastConnectedAt
        case .ssh(let host):
            return host.lastConnectedAt
        }
    }
}

struct UnifiedDeviceSidebarContent: View {
    @ObservedObject var model: AppModel
    @ObservedObject var sshManager: SSHHostManagementModel
    var showsBrandHeader = true

    @State private var selection: UnifiedDeviceSelection?
    @State private var deviceEditor: DeviceEditorContext?
    @State private var sshEditor: SSHHostEditorContext?
    @State private var groupEditor: UnifiedGroupEditorContext?
    @State private var deleteConfirmation: UnifiedDeleteConfirmation?
    @State private var draggedGroupID: String?
    @State private var dropTargetGroupID: String?

    var body: some View {
        VStack(spacing: 0) {
            if showsBrandHeader {
                brandHeader
                Divider()
            }
            sidebarControls
            Divider()
            deviceList
        }
        .sheet(item: $deviceEditor) { context in
            DeviceEditorView(context: context)
                .environmentObject(model)
        }
        .sheet(item: $sshEditor) { context in
            SSHHostEditorView(manager: sshManager, context: context)
        }
        .sheet(item: $groupEditor) { context in
            UnifiedGroupEditorView(model: model, context: context)
        }
        .alert(item: $deleteConfirmation) { confirmation in
            deleteAlert(confirmation)
        }
        .onAppear {
            synchronizeSelection()
        }
        .onChange(of: selection) { _, newSelection in
            applySelection(newSelection)
        }
        .onChange(of: model.selectedDeviceAddress) { _, _ in
            if model.sidebarMode == .bluetooth {
                selection = model.selectedDeviceAddress.map(UnifiedDeviceSelection.bluetooth)
            }
        }
        .onChange(of: sshManager.selectedHostID) { _, hostID in
            if model.sidebarMode == .ssh {
                selection = hostID.map(UnifiedDeviceSelection.ssh)
            }
        }
    }

    private var brandHeader: some View {
        HStack(spacing: BCSpace.x2) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 0) {
                Text("PORTIX")
                    .font(BCFont.brandTitle)
                    .foregroundStyle(BCColor.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Text("Super powered by 关耳同学 · Professional Network Terminal")
                    .font(BCFont.brandSubtitle)
                    .foregroundStyle(BCColor.secondaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, BCSpace.x3)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var sidebarControls: some View {
        HStack {
            Text("设备")
                .font(BCFont.sectionHeader)
                .foregroundStyle(BCColor.secondaryText)
            Spacer()
            Button {
                groupEditor = UnifiedGroupEditorContext(mode: .add)
            } label: {
                Label("新建分组", systemImage: "folder.badge.plus")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .foregroundStyle(BCColor.secondaryText)
            .help("新建设备分组")
        }
        .padding(.horizontal, BCSpace.x3)
        .padding(.vertical, BCSpace.x2)
    }

    private var deviceList: some View {
        List(selection: $selection) {
            commonBluetoothSection

            Section {
                let items = ungroupedItems()
                if items.isEmpty {
                    emptyRow("暂无未分组设备")
                } else {
                    ForEach(items) { item in
                        deviceRow(item)
                    }
                }
            } header: {
                BCSectionHeader(
                    title: "未分组",
                    systemImage: "tray",
                    count: ungroupedItems().count
                )
                .textCase(nil)
            }

            ForEach(model.unifiedDeviceGroups) { group in
                Section {
                    if group.isExpanded {
                        let items = items(in: group)
                        if items.isEmpty {
                            emptyRow("此分组中暂无设备")
                        } else {
                            ForEach(items) { item in
                                deviceRow(item)
                            }
                        }
                    }
                } header: {
                    unifiedGroupHeader(group)
                        .textCase(nil)
                }
            }
        }
        .listStyle(.sidebar)
    }

    private var commonBluetoothSection: some View {
        Section {
            if model.favoriteDevices.isEmpty {
                Text("暂无常用蓝牙适配器。点击“+”连接蓝牙适配器。")
                    .font(BCFont.caption)
                    .foregroundStyle(BCColor.secondaryText)
                    .padding(.vertical, 5)
            } else {
                ForEach(sortedFavoriteBluetoothDevices) { device in
                    unifiedBluetoothRow(device)
                }
            }
        } header: {
            BCSectionHeader(
                title: "常用蓝牙适配器",
                systemImage: "star.fill",
                count: model.favoriteDevices.count
            )
            .textCase(nil)
        }
    }

    private var sortedFavoriteBluetoothDevices: [DeviceRecord] {
        model.favoriteDevices.sorted {
            switch ($0.lastConnectedAt, $1.lastConnectedAt) {
            case let (left?, right?) where left != right:
                return left > right
            case (nil, _?):
                return false
            case (_?, nil):
                return true
            default:
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        }
    }

    private func ungroupedItems() -> [UnifiedSidebarItem] {
        var result = model.devices(in: nil).map(UnifiedSidebarItem.bluetooth)
        result.append(contentsOf: sshManager.hosts(in: nil).map(UnifiedSidebarItem.ssh))
        return sortItems(result)
    }

    private func items(in group: UnifiedDeviceGroup) -> [UnifiedSidebarItem] {
        var result: [UnifiedSidebarItem] = []
        if let bluetoothGroupID = group.bluetoothGroupID {
            result.append(
                contentsOf: model.devices(in: bluetoothGroupID).map(UnifiedSidebarItem.bluetooth)
            )
        }
        if let sshGroupID = group.sshGroupID {
            result.append(
                contentsOf: sshManager.hosts(in: sshGroupID).map(UnifiedSidebarItem.ssh)
            )
        }
        return sortItems(result)
    }

    private func sortItems(_ items: [UnifiedSidebarItem]) -> [UnifiedSidebarItem] {
        items.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private func emptyRow(_ text: String) -> some View {
        Text(text)
            .font(BCFont.caption)
            .foregroundStyle(BCColor.tertiaryText)
            .padding(.vertical, 4)
    }

    @ViewBuilder
    private func deviceRow(_ item: UnifiedSidebarItem) -> some View {
        switch item {
        case .bluetooth(let device):
            unifiedBluetoothRow(device)
        case .ssh(let host):
            unifiedSSHRow(host)
        }
    }

    private func unifiedBluetoothRow(_ device: DeviceRecord) -> some View {
        UnifiedDeviceRow(
            title: device.name,
            detail: device.address,
            note: device.notes,
            protocolKind: .bluetooth,
            isFavorite: device.isFavorite,
            isEnabled: true,
            state: bluetoothState(for: device),
            toggleFavorite: {
                model.toggleFavorite(address: device.address)
            }
        )
        .tag(UnifiedDeviceSelection.bluetooth(device.address))
        .onTapGesture {
            model.selectedDeviceAddress = device.address
            model.sidebarMode = .bluetooth
        }
        .onTapGesture(count: 2) {
            model.selectedDeviceAddress = device.address
            model.connectSelected()
        }
        .contextMenu {
            Button("连接") {
                model.selectedDeviceAddress = device.address
                model.connectSelected()
            }
            Button("编辑") {
                deviceEditor = DeviceEditorContext(mode: .edit(device))
            }
            moveBluetoothMenu(device)
            Divider()
            Button("删除", role: .destructive) {
                deleteConfirmation = UnifiedDeleteConfirmation(device: device)
            }
        }
    }

    private func unifiedSSHRow(_ host: SSHHostRecord) -> some View {
        UnifiedDeviceRow(
            title: host.name,
            detail: "\(host.username)@\(host.host):\(host.port)",
            note: host.notes,
            protocolKind: .ssh,
            isFavorite: host.isFavorite,
            isEnabled: host.isEnabled,
            state: sshConnectionState(for: host),
            toggleFavorite: {
                sshManager.toggleFavorite(id: host.id)
            }
        )
        .tag(UnifiedDeviceSelection.ssh(host.id))
        .onTapGesture {
            sshManager.selectedHostID = host.id
            model.sidebarMode = .ssh
        }
        .onTapGesture(count: 2) {
            model.requestSSHConnection(to: host)
        }
        .contextMenu {
            Button("连接") {
                model.requestSSHConnection(to: host)
            }
            Button("新建独立会话") {
                model.requestSSHConnection(to: host, forceNewSession: true)
            }
            Button("编辑") {
                sshEditor = SSHHostEditorContext(mode: .edit(host))
            }
            Button(host.isFavorite ? "取消收藏" : "收藏") {
                sshManager.toggleFavorite(id: host.id)
            }
            Button(host.isEnabled ? "停用" : "启用") {
                sshManager.setEnabled(id: host.id, isEnabled: !host.isEnabled)
            }
            moveSSHMenu(host)
            Divider()
            Button("删除", role: .destructive) {
                deleteConfirmation = UnifiedDeleteConfirmation(host: host)
            }
        }
    }

    private func moveBluetoothMenu(_ device: DeviceRecord) -> some View {
        Menu("移动到分组") {
            Button {
                model.moveBluetoothDeviceToUnifiedGroup(
                    address: device.address,
                    groupID: nil
                )
            } label: {
                Label("未分组", systemImage: device.groupID == nil ? "checkmark" : "tray")
            }
            Divider()
            ForEach(model.unifiedDeviceGroups) { group in
                Button {
                    model.moveBluetoothDeviceToUnifiedGroup(
                        address: device.address,
                        groupID: group.id
                    )
                } label: {
                    Label(
                        group.name,
                        systemImage: device.groupID == group.bluetoothGroupID
                            ? "checkmark"
                            : "folder"
                    )
                }
            }
        }
    }

    private func moveSSHMenu(_ host: SSHHostRecord) -> some View {
        Menu("移动到分组") {
            Button {
                model.moveSSHHostToUnifiedGroup(hostID: host.id, groupID: nil)
            } label: {
                Label("未分组", systemImage: host.groupID == nil ? "checkmark" : "tray")
            }
            Divider()
            ForEach(model.unifiedDeviceGroups) { group in
                Button {
                    model.moveSSHHostToUnifiedGroup(
                        hostID: host.id,
                        groupID: group.id
                    )
                } label: {
                    Label(
                        group.name,
                        systemImage: host.groupID == group.sshGroupID
                            ? "checkmark"
                            : "folder"
                    )
                }
            }
        }
    }

    private func unifiedGroupHeader(_ group: UnifiedDeviceGroup) -> some View {
        UnifiedGroupHeader(
            group: group,
            deviceCount: items(in: group).count,
            isDragging: draggedGroupID == group.id,
            isDropTarget: dropTargetGroupID == group.id,
            toggle: {
                model.setUnifiedGroupExpanded(
                    id: group.id,
                    isExpanded: !group.isExpanded
                )
            },
            rename: {
                groupEditor = UnifiedGroupEditorContext(mode: .rename(group))
            },
            delete: {
                deleteConfirmation = UnifiedDeleteConfirmation(group: group)
            }
        )
        .onDrag {
            draggedGroupID = group.id
            return NSItemProvider(object: group.id as NSString)
        }
        .onDrop(
            of: [UTType.text],
            delegate: UnifiedGroupDropDelegate(
                targetID: group.id,
                draggedGroupID: $draggedGroupID,
                dropTargetGroupID: $dropTargetGroupID,
                move: model.moveUnifiedGroup
            )
        )
    }

    private func bluetoothState(for device: DeviceRecord) -> TerminalConnectionState {
        if let session = model.activeSession,
           session.deviceAddress == device.address {
            return session.transportState
        }
        return .disconnected
    }

    private func sshConnectionState(for host: SSHHostRecord) -> TerminalConnectionState {
        model.sshConnectionState(forHostID: host.id) ?? .disconnected
    }

    private func synchronizeSelection() {
        if model.sidebarMode == .ssh, let hostID = sshManager.selectedHostID {
            selection = .ssh(hostID)
        } else if let address = model.selectedDeviceAddress {
            selection = .bluetooth(address)
        }
    }

    private func applySelection(_ selection: UnifiedDeviceSelection?) {
        switch selection {
        case .bluetooth(let address):
            model.selectedDeviceAddress = address
            sshManager.selectedHostID = nil
            model.sidebarMode = .bluetooth
        case .ssh(let hostID):
            sshManager.selectedHostID = hostID
            model.selectedDeviceAddress = nil
            model.sidebarMode = .ssh
        case nil:
            break
        }
    }

    private func deleteAlert(_ confirmation: UnifiedDeleteConfirmation) -> Alert {
        switch confirmation.kind {
        case .bluetooth(let device):
            return Alert(
                title: Text("删除蓝牙设备？"),
                message: Text("“\(device.name)”将从常用设备和设备列表中删除。"),
                primaryButton: .destructive(Text("删除")) {
                    model.deleteDevice(address: device.address)
                },
                secondaryButton: .cancel(Text("取消"))
            )
        case .ssh(let host):
            return Alert(
                title: Text("删除 SSH 主机？"),
                message: Text("“\(host.name)”及其已保存的加密凭据将被删除。"),
                primaryButton: .destructive(Text("删除")) {
                    sshManager.deleteHost(id: host.id)
                },
                secondaryButton: .cancel(Text("取消"))
            )
        case .group(let group):
            return Alert(
                title: Text("删除设备分组？"),
                message: Text("“\(group.name)”将被删除，组内蓝牙和 SSH 设备都会保留并移入“未分组”。"),
                primaryButton: .destructive(Text("删除")) {
                    model.deleteUnifiedGroup(id: group.id)
                },
                secondaryButton: .cancel(Text("取消"))
            )
        }
    }
}

private enum UnifiedProtocolKind {
    case bluetooth
    case ssh
    case telnet
}

private struct UnifiedDeviceRow: View {
    let title: String
    let detail: String
    let note: String
    let protocolKind: UnifiedProtocolKind
    let isFavorite: Bool
    let isEnabled: Bool
    let state: TerminalConnectionState
    let toggleFavorite: () -> Void

    var body: some View {
        HStack(spacing: BCSpace.x2) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(stateColor)
                    .frame(width: 24, height: 24)
                protocolBadge
                    .offset(x: 4, y: 3)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(BCFont.primaryMedium)
                    .foregroundStyle(BCColor.primaryText)
                    .lineLimit(1)
                Text(detail)
                    .font(BCFont.monospacedMetadata)
                    .foregroundStyle(BCColor.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(note)
                        .font(BCFont.caption)
                        .foregroundStyle(BCColor.tertiaryText)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: BCSpace.x1)

            Button(action: toggleFavorite) {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isFavorite ? Color.yellow : BCColor.secondaryText)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help(isFavorite ? "取消收藏" : "收藏")
        }
        .frame(minHeight: note.isEmpty ? 42 : 52)
        .opacity(isEnabled ? 1 : 0.58)
        .contentShape(Rectangle())
    }

    private var protocolBadge: some View {
        Group {
            switch protocolKind {
            case .bluetooth:
                Image(systemName: "wave.3.right")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(Color.accentColor)
            case .ssh:
                Text("SSH")
                    .font(.system(size: 6.5, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.green)
            case .telnet:
                Text("TELNET")
                    .font(.system(size: 5.3, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.blue)
            }
        }
        .frame(width: 18, height: 11)
        .background(protocolColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 3))
        .overlay {
            RoundedRectangle(cornerRadius: 3)
                .strokeBorder(protocolColor.opacity(0.24), lineWidth: 0.5)
        }
    }

    private var protocolColor: Color {
        switch protocolKind {
        case .bluetooth:
            return .accentColor
        case .ssh:
            return .green
        case .telnet:
            return .blue
        }
    }

    private var stateColor: Color {
        switch state {
        case .connected:
            return .green
        case .connecting, .disconnecting:
            return .orange
        case .failed:
            return .red
        case .disconnected:
            return BCColor.secondaryText
        }
    }
}

private struct UnifiedGroupHeader: View {
    let group: UnifiedDeviceGroup
    let deviceCount: Int
    let isDragging: Bool
    let isDropTarget: Bool
    let toggle: () -> Void
    let rename: () -> Void
    let delete: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: toggle) {
                Image(systemName: group.isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 14, height: 18)
            }
            .buttonStyle(.plain)
            Label(group.name, systemImage: "folder")
                .font(BCFont.sectionHeader)
                .lineLimit(1)
            Spacer()
            Text("\(deviceCount)")
                .font(.system(size: 11, weight: .regular, design: .monospaced))
        }
        .foregroundStyle(BCColor.secondaryText)
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(
            isDropTarget ? Color.accentColor.opacity(0.14) : Color.clear,
            in: RoundedRectangle(cornerRadius: BCRadius.control)
        )
        .opacity(isDragging ? 0.55 : 1)
        .contextMenu {
            Button("重命名分组") {
                rename()
            }
            Button("删除分组", role: .destructive) {
                delete()
            }
        }
    }
}

private struct UnifiedGroupDropDelegate: DropDelegate {
    let targetID: String
    @Binding var draggedGroupID: String?
    @Binding var dropTargetGroupID: String?
    let move: (String, String) -> Void

    func dropEntered(info: DropInfo) {
        guard draggedGroupID != nil else { return }
        dropTargetGroupID = targetID
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if dropTargetGroupID == targetID {
            dropTargetGroupID = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        if let draggedGroupID, draggedGroupID != targetID {
            move(draggedGroupID, targetID)
        }
        draggedGroupID = nil
        dropTargetGroupID = nil
        return true
    }
}

private struct UnifiedDeleteConfirmation: Identifiable {
    enum Kind {
        case bluetooth(DeviceRecord)
        case ssh(SSHHostRecord)
        case group(UnifiedDeviceGroup)
    }

    let id = UUID()
    let kind: Kind

    init(device: DeviceRecord) {
        kind = .bluetooth(device)
    }

    init(host: SSHHostRecord) {
        kind = .ssh(host)
    }

    init(group: UnifiedDeviceGroup) {
        kind = .group(group)
    }
}

struct UnifiedGroupEditorContext: Identifiable {
    enum Mode {
        case add
        case rename(UnifiedDeviceGroup)
    }

    let id = UUID()
    let mode: Mode
}

private struct UnifiedGroupEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: AppModel
    let context: UnifiedGroupEditorContext

    @State private var name: String
    @State private var saveError: String?
    @FocusState private var isNameFocused: Bool

    init(model: AppModel, context: UnifiedGroupEditorContext) {
        self.model = model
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
                Text(isRenaming ? "重命名分组" : "新建设备分组")
                    .font(BCFont.sheetTitle)
                Text("同一分组可以同时包含蓝牙和 SSH 设备")
                    .font(BCFont.caption)
                    .foregroundStyle(BCColor.secondaryText)
            }

            TextField("分组名称", text: $name, prompt: Text("例如：核心机房"))
                .textFieldStyle(.roundedBorder)
                .focused($isNameFocused)
                .onSubmit {
                    save()
                }

            if let saveError {
                Label(saveError, systemImage: "exclamationmark.circle.fill")
                    .font(BCFont.status)
                    .foregroundStyle(.red)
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
        saveError = nil
        switch context.mode {
        case .add:
            guard model.addUnifiedGroup(name: name) else {
                saveError = model.errorMessage ?? "无法创建分组"
                return
            }
        case .rename(let group):
            guard model.renameUnifiedGroup(id: group.id, name: name) else {
                saveError = model.errorMessage ?? "无法重命名分组"
                return
            }
        }
        dismiss()
    }
}
