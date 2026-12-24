import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct UnifiedDeviceSidebarContent: View {
    @ObservedObject var model: AppModel
    @ObservedObject var sshManager: SSHHostManagementModel
    @Binding var addConnectionMenuPresented: Bool

    @State private var deviceEditor: DeviceEditorContext?
    @State private var sshEditor: SSHHostEditorContext?
    @State private var groupEditor: UnifiedGroupEditorContext?
    @State private var connectionInfo: UnifiedConnectionInfoContext?
    @State private var deleteConfirmation: UnifiedDeleteConfirmation?
    @State private var draggedGroupID: String?
    @State private var dropTargetGroupID: String?
    @State private var draggedDeviceSelection: UnifiedDeviceSelection?
    @State private var deviceDropTargetID: UnifiedDeviceSelection?
    @State private var searchText = ""
    @State private var searchCollapsedGroupIDs: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            sidebarHeader
            PortixDivider()
            sidebarBody
            PortixDivider()
            footer
        }
        .background(PortixColors.chrome)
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
        .sheet(item: $connectionInfo) { context in
            DeviceConnectionInfoView(
                model: model,
                sshManager: sshManager,
                context: context
            )
        }
        .sheet(item: $deleteConfirmation) { confirmation in
            deleteDialog(confirmation)
        }
        .onChange(of: searchText) { _, newValue in
            if SidebarSearch.normalizedQuery(newValue).isEmpty {
                searchCollapsedGroupIDs.removeAll()
            }
        }
    }

    private var sidebarHeader: some View {
        VStack(spacing: 14) {
            AddConnectionButton(isPresented: $addConnectionMenuPresented)

            PortixSearchField(
                text: $searchText,
                prompt: "搜索已保存连接"
            )
        }
        .padding(.horizontal, PortixSpacing.x3)
        .padding(.top, PortixSpacing.x3)
        .padding(.bottom, 14)
    }

    @ViewBuilder
    private var sidebarBody: some View {
        if isSearching && !hasSearchResults {
            searchEmptyState
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            deviceList
        }
    }

    private var deviceList: some View {
        List {
            commonFavoriteRows
            ungroupedRows

            ForEach(visibleGroups) { group in
                groupRows(group)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(PortixColors.chrome)
    }

    @ViewBuilder
    private var commonFavoriteRows: some View {
        let favorites = displayedFavoriteItems
        if !isSearching || !favorites.isEmpty {
            SidebarStaticSectionHeader(
                title: "常用设备",
                systemImage: "star.fill",
                systemImageTint: PortixColors.accentForeground,
                count: favorites.count
            )
            .padding(.top, 4)
            .sidebarListRow()
            .selectionDisabled(true)

            if favorites.isEmpty {
                SidebarEmptyRow(text: "暂无常用设备")
                    .sidebarListRow()
                    .selectionDisabled(true)
            } else {
                ForEach(favorites) { item in
                    favoriteRow(item)
                }
            }
        }
    }

    @ViewBuilder
    private var ungroupedRows: some View {
        let items = displayedUngroupedItems
        if !isSearching || !items.isEmpty {
            SidebarStaticSectionHeader(
                title: "未分组",
                systemImage: "tray",
                count: items.count
            )
            .padding(.top, 8)
            .sidebarListRow()
            .selectionDisabled(true)

            if items.isEmpty {
                SidebarEmptyRow(text: "暂无未分组设备")
                    .sidebarListRow()
                    .selectionDisabled(true)
            } else {
                ForEach(items) { item in
                    deviceRow(item, inGroupID: nil)
                }
            }
        }
    }

    @ViewBuilder
    private func groupRows(_ group: UnifiedDeviceGroup) -> some View {
        let items = displayedItems(in: group)
        groupHeaderRow(group, matchingCount: items.count)
            .padding(.top, 8)
            .sidebarListRow()
            .selectionDisabled(true)

        if isGroupExpanded(group) {
            if items.isEmpty {
                SidebarEmptyRow(text: "此分组中暂无设备")
                    .sidebarListRow()
                    .selectionDisabled(true)
            } else {
                ForEach(items) { item in
                    deviceRow(item, inGroupID: group.id)
                }
            }
        }
    }

    @ViewBuilder
    private func groupHeaderRow(
        _ group: UnifiedDeviceGroup,
        matchingCount: Int
    ) -> some View {
        let header = UnifiedGroupHeader(
            group: group,
            isExpanded: isGroupExpanded(group),
            deviceCount: matchingCount,
            isDragging: draggedGroupID == group.id,
            isDropTarget: dropTargetGroupID == group.id,
            toggle: {
                toggleGroup(group)
            },
            rename: {
                groupEditor = UnifiedGroupEditorContext(mode: .rename(group))
            },
            delete: {
                deleteConfirmation = UnifiedDeleteConfirmation(group: group)
            }
        )

        if isSearching {
            header
        } else {
            header
                .onDrag {
                    draggedGroupID = group.id
                    draggedDeviceSelection = nil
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
    }

    private var footer: some View {
        SidebarFooterButton(title: "新建分组", systemImage: "folder.badge.plus") {
            groupEditor = UnifiedGroupEditorContext(mode: .add)
        }
        .padding(.horizontal, PortixSpacing.x3)
        .padding(.top, PortixSpacing.x1)
        .padding(.bottom, PortixSpacing.x3)
    }

    private var searchEmptyState: some View {
        VStack(spacing: PortixSpacing.x2) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(PortixColors.textSecondary)
            Text("没有匹配的设备")
                .font(PortixTypography.primaryMedium)
                .foregroundStyle(PortixColors.textPrimary)
            Text("试试名称、地址、端口、用户名或备注")
                .font(PortixTypography.caption)
                .foregroundStyle(PortixColors.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, PortixSpacing.x4)
        .accessibilityElement(children: .combine)
    }

    private var normalizedQuery: String {
        SidebarSearch.normalizedQuery(searchText)
    }

    private var isSearching: Bool {
        !normalizedQuery.isEmpty
    }

    private var displayedFavoriteItems: [UnifiedSidebarItem] {
        var favorites = model.favoriteDevices.map(UnifiedSidebarItem.bluetooth)
        favorites.append(
            contentsOf: sshManager.hosts
                .filter(\.isFavorite)
                .map(UnifiedSidebarItem.ssh)
        )
        favorites = FavoriteActivityStore.sortedFavorites(favorites)
        guard isSearching else { return favorites }
        return favorites.filter {
            SidebarSearch.matches(query: searchText, item: $0)
        }
    }

    private var displayedUngroupedItems: [UnifiedSidebarItem] {
        filter(model.unifiedSidebarItems(in: nil))
    }

    private var visibleGroups: [UnifiedDeviceGroup] {
        let groups = model.unifiedDeviceGroups
        guard isSearching else { return groups }
        return groups.filter { !displayedItems(in: $0).isEmpty }
    }

    private var hasSearchResults: Bool {
        !displayedFavoriteItems.isEmpty
            || !displayedUngroupedItems.isEmpty
            || model.unifiedDeviceGroups.contains { !displayedItems(in: $0).isEmpty }
    }

    private func displayedItems(in group: UnifiedDeviceGroup) -> [UnifiedSidebarItem] {
        filter(model.unifiedSidebarItems(in: group.id))
    }

    private func filter(_ items: [UnifiedSidebarItem]) -> [UnifiedSidebarItem] {
        guard isSearching else { return items }
        return items.filter {
            SidebarSearch.matches(query: searchText, item: $0)
        }
    }

    private func isGroupExpanded(_ group: UnifiedDeviceGroup) -> Bool {
        if isSearching {
            return !searchCollapsedGroupIDs.contains(group.id)
        }
        return group.isExpanded
    }

    private func toggleGroup(_ group: UnifiedDeviceGroup) {
        if isSearching {
            if searchCollapsedGroupIDs.contains(group.id) {
                searchCollapsedGroupIDs.remove(group.id)
            } else {
                searchCollapsedGroupIDs.insert(group.id)
            }
        } else {
            model.setUnifiedGroupExpanded(
                id: group.id,
                isExpanded: !group.isExpanded
            )
        }
    }

    @ViewBuilder
    private func deviceRow(
        _ item: UnifiedSidebarItem,
        inGroupID groupID: String?
    ) -> some View {
        switch item {
        case .bluetooth(let device):
            unifiedBluetoothRow(device, inGroupID: groupID, allowsDragging: true)
        case .ssh(let host):
            unifiedSSHRow(host, inGroupID: groupID)
        }
    }

    @ViewBuilder
    private func favoriteRow(_ item: UnifiedSidebarItem) -> some View {
        switch item {
        case .bluetooth(let device):
            unifiedBluetoothRow(device, inGroupID: nil, allowsDragging: false)
        case .ssh(let host):
            unifiedSSHRow(host, inGroupID: nil, allowsDragging: false)
        }
    }

    @ViewBuilder
    private func unifiedBluetoothRow(
        _ device: DeviceRecord,
        inGroupID groupID: String?,
        allowsDragging: Bool
    ) -> some View {
        let row = UnifiedDeviceRow(
            title: device.name,
            detail: device.address,
            note: device.notes,
            protocolKind: .bluetooth,
            isFavorite: device.isFavorite,
            isEnabled: true,
            state: bluetoothState(for: device),
            isSelected: false,
            isDropTarget: deviceDropTargetID == .bluetooth(device.address),
            toggleFavorite: {
                model.toggleFavorite(address: device.address)
            }
        )
        .sidebarListRow()

        if allowsDragging {
            row
                .onDrag {
                    let itemID = UnifiedDeviceSelection.bluetooth(device.address)
                    draggedDeviceSelection = itemID
                    draggedGroupID = nil
                    return NSItemProvider(object: "device:\(device.address)" as NSString)
                }
                .onDrop(
                    of: [UTType.text],
                    delegate: UnifiedDeviceDropDelegate(
                        draggedDevice: $draggedDeviceSelection,
                        targetID: .bluetooth(device.address),
                        dropTargetID: $deviceDropTargetID,
                        move: { source, target in
                            model.moveUnifiedDevice(
                                source,
                                toGroupID: groupID,
                                before: target
                            )
                        }
                    )
                )
                .onTapGesture(count: 2) {
                    model.selectedDeviceAddress = device.address
                    model.connectSelected()
                }
                .contextMenu {
                    bluetoothContextMenu(device)
                }
        } else {
            row
                .onTapGesture(count: 2) {
                    model.selectedDeviceAddress = device.address
                    model.connectSelected()
                }
                .contextMenu {
                    bluetoothContextMenu(device)
                }
        }
    }

    @ViewBuilder
    private func bluetoothContextMenu(_ device: DeviceRecord) -> some View {
        Button("设备连接信息") {
            connectionInfo = .bluetooth(device.address)
        }
        Divider()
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

    @ViewBuilder
    private func unifiedSSHRow(
        _ host: SSHHostRecord,
        inGroupID groupID: String?,
        allowsDragging: Bool = true
    ) -> some View {
        let row = UnifiedDeviceRow(
            title: host.name,
            detail: "\(host.username)@\(host.host):\(host.port)",
            note: host.notes,
            protocolKind: .ssh,
            isFavorite: host.isFavorite,
            isEnabled: host.isEnabled,
            state: sshConnectionState(for: host),
            isSelected: false,
            isDropTarget: deviceDropTargetID == .ssh(host.id),
            toggleFavorite: {
                sshManager.toggleFavorite(id: host.id)
            }
        )
        .sidebarListRow()

        if allowsDragging {
            row
                .onDrag {
                    let itemID = UnifiedDeviceSelection.ssh(host.id)
                    draggedDeviceSelection = itemID
                    draggedGroupID = nil
                    return NSItemProvider(
                        object: "device:\(host.id.uuidString)" as NSString
                    )
                }
                .onDrop(
                    of: [UTType.text],
                    delegate: UnifiedDeviceDropDelegate(
                        draggedDevice: $draggedDeviceSelection,
                        targetID: .ssh(host.id),
                        dropTargetID: $deviceDropTargetID,
                        move: { source, target in
                            model.moveUnifiedDevice(
                                source,
                                toGroupID: groupID,
                                before: target
                            )
                        }
                    )
                )
                .onTapGesture(count: 2) {
                    model.requestSSHConnection(to: host)
                }
                .contextMenu {
                    sshContextMenu(host)
                }
        } else {
            row
                .onTapGesture(count: 2) {
                    model.requestSSHConnection(to: host)
                }
                .contextMenu {
                    sshContextMenu(host)
                }
        }
    }

    @ViewBuilder
    private func sshContextMenu(_ host: SSHHostRecord) -> some View {
        Button("设备连接信息") {
            connectionInfo = .ssh(host.id)
        }
        Divider()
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
                model.moveSSHHostToUnifiedGroup(
                    hostID: host.id,
                    groupID: nil
                )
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

    private func deleteDialog(
        _ confirmation: UnifiedDeleteConfirmation
    ) -> PortixAlertDialog {
        switch confirmation.kind {
        case .bluetooth(let device):
            return PortixAlertDialog(
                title: "删除蓝牙设备？",
                message: "“\(device.name)”将从常用设备和设备列表中删除。",
                tone: .warning,
                primaryTitle: "删除",
                primarySystemImage: "trash",
                isPrimaryDestructive: true,
                secondaryTitle: "取消",
                onPrimary: {
                    deleteConfirmation = nil
                    model.deleteDevice(address: device.address)
                },
                onSecondary: {
                    deleteConfirmation = nil
                }
            )
        case .ssh(let host):
            return PortixAlertDialog(
                title: "删除 SSH 主机？",
                message: "“\(host.name)”及其已保存的加密凭据将被删除。",
                tone: .warning,
                primaryTitle: "删除",
                primarySystemImage: "trash",
                isPrimaryDestructive: true,
                secondaryTitle: "取消",
                onPrimary: {
                    deleteConfirmation = nil
                    sshManager.deleteHost(id: host.id)
                },
                onSecondary: {
                    deleteConfirmation = nil
                }
            )
        case .group(let group):
            return PortixAlertDialog(
                title: "删除设备分组？",
                message: "“\(group.name)”将被删除，组内蓝牙和 SSH 设备都会保留并移入“未分组”。",
                tone: .warning,
                primaryTitle: "删除",
                primarySystemImage: "trash",
                isPrimaryDestructive: true,
                secondaryTitle: "取消",
                onPrimary: {
                    deleteConfirmation = nil
                    model.deleteUnifiedGroup(id: group.id)
                },
                onSecondary: {
                    deleteConfirmation = nil
                }
            )
        }
    }
}

private struct SidebarStaticSectionHeader: View {
    let title: String
    let systemImage: String
    var systemImageTint: Color = PortixColors.textSecondary
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(systemImageTint)
                .frame(width: 14)
            Text(title)
                .font(PortixTypography.sectionHeader)
                .foregroundStyle(PortixColors.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text("\(count)")
                .font(PortixTypography.monospacedCounter)
                .foregroundStyle(PortixColors.textSecondary)
        }
        .padding(.horizontal, 6)
        .frame(height: 24)
        .accessibilityElement(children: .combine)
    }
}

private struct SidebarEmptyRow: View {
    let text: String

    var body: some View {
        Text(text)
            .font(PortixTypography.caption)
            .foregroundStyle(PortixColors.textSecondary)
            .padding(.horizontal, 34)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SidebarFooterButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: PortixSpacing.x2) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 14)
                Text(title)
                    .font(PortixTypography.search)
                Spacer(minLength: 0)
            }
            .foregroundStyle(
                isHovered ? PortixColors.textPrimary : PortixColors.textSecondary
            )
            .padding(.horizontal, PortixSpacing.x1 + 2)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(
                isHovered ? PortixColors.textPrimary.opacity(0.055) : Color.clear,
                in: RoundedRectangle(
                    cornerRadius: PortixRadius.control,
                    style: .continuous
                )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("新建设备分组")
        .accessibilityLabel(title)
    }
}

private struct UnifiedDeviceRow: View {
    let title: String
    let detail: String
    let note: String
    let protocolKind: PortixProtocolKind
    let isFavorite: Bool
    let isEnabled: Bool
    let state: TerminalConnectionState
    let isSelected: Bool
    let isDropTarget: Bool
    let toggleFavorite: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: PortixSpacing.x2) {
            ConnectionStateIcon(state: state, isEnabled: isEnabled)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(PortixTypography.primaryMedium)
                    .foregroundStyle(PortixColors.textPrimary)
                    .lineLimit(1)

                Text(secondaryLine)
                    .font(PortixTypography.monospacedMetadata)
                    .foregroundStyle(PortixColors.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: PortixSpacing.x1)

            PortixProtocolBadge(kind: protocolKind)

            Button(action: toggleFavorite) {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(
                        isFavorite ? PortixColors.warning : PortixColors.textSecondary
                    )
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isFavorite ? "取消收藏" : "收藏")
            .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: PortixMetrics.deviceRowHeight)
        .background {
            RoundedRectangle(
                cornerRadius: PortixRadius.control,
                style: .continuous
            )
            .fill(rowBackground)
        }
        .overlay {
            RoundedRectangle(
                cornerRadius: PortixRadius.control,
                style: .continuous
            )
            .strokeBorder(
                isDropTarget
                    ? PortixColors.accentForeground
                    : (isSelected ? PortixColors.accentForeground.opacity(0.5) : Color.clear),
                lineWidth: isDropTarget ? 1.5 : 1
            )
        }
        .padding(.horizontal, PortixSpacing.x3)
        .opacity(isEnabled ? 1 : 0.58)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .help(helpText)
    }

    private var secondaryLine: String {
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedNote.isEmpty else { return detail }
        return "\(detail) · \(trimmedNote)"
    }

    private var helpText: String {
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedNote.isEmpty else { return detail }
        return "\(detail)\n\(trimmedNote)"
    }

    private var rowBackground: Color {
        if isDropTarget {
            return PortixColors.activeBackground
        }
        if isSelected {
            return PortixColors.surface
        }
        if isHovered {
            return PortixColors.textPrimary.opacity(0.05)
        }
        return .clear
    }
}

private struct ConnectionStateIcon: View {
    let state: TerminalConnectionState
    let isEnabled: Bool

    var body: some View {
        Image(systemName: symbolName)
            .font(.system(size: symbolSize, weight: .semibold))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(color)
            .frame(width: 14, height: 18)
            .accessibilityLabel(accessibilityText)
            .help(accessibilityText)
    }

    private var symbolName: String {
        guard isEnabled else { return "minus.circle.fill" }
        switch state {
        case .disconnected: return "circle.fill"
        case .connecting: return "ellipsis.circle.fill"
        case .connected: return "checkmark.circle.fill"
        case .disconnecting: return "arrow.triangle.2.circlepath"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private var symbolSize: CGFloat {
        guard isEnabled else { return 11 }
        if case .disconnected = state {
            return 7
        }
        return 12
    }

    private var color: Color {
        guard isEnabled else { return PortixColors.textSecondary }
        switch state {
        case .disconnected: return PortixColors.textSecondary
        case .connecting, .disconnecting: return PortixColors.warning
        case .connected: return PortixColors.success
        case .failed: return PortixColors.error
        }
    }

    private var accessibilityText: String {
        guard isEnabled else { return "已停用" }
        switch state {
        case .disconnected: return "未连接"
        case .connecting: return "正在连接"
        case .connected: return "已连接"
        case .disconnecting: return "正在断开"
        case .failed: return "连接失败"
        }
    }
}

private struct UnifiedGroupHeader: View {
    let group: UnifiedDeviceGroup
    let isExpanded: Bool
    let deviceCount: Int
    let isDragging: Bool
    let isDropTarget: Bool
    let toggle: () -> Void
    let rename: () -> Void
    let delete: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: toggle) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(PortixColors.textSecondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "折叠 \(group.name)" : "展开 \(group.name)")

            Text(group.name)
                .font(PortixTypography.sectionHeader)
                .foregroundStyle(PortixColors.textSecondary)
                .lineLimit(1)

            Spacer(minLength: 4)

            Text("\(deviceCount)")
                .font(PortixTypography.monospacedCounter)
                .foregroundStyle(PortixColors.textSecondary)
        }
        .padding(.horizontal, 4)
        .frame(height: 24)
        .background(
            isDropTarget ? PortixColors.activeBackground : Color.clear,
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
                isDropTarget ? PortixColors.accentForeground : Color.clear,
                lineWidth: 1
            )
        }
        .opacity(isDragging ? 0.55 : 1)
        .contentShape(Rectangle())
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

private struct UnifiedDeviceDropDelegate: DropDelegate {
    @Binding var draggedDevice: UnifiedDeviceSelection?
    let targetID: UnifiedDeviceSelection
    @Binding var dropTargetID: UnifiedDeviceSelection?
    let move: (UnifiedDeviceSelection, UnifiedDeviceSelection) -> Void

    func dropEntered(info: DropInfo) {
        guard let draggedDevice, draggedDevice != targetID else { return }
        dropTargetID = targetID
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard draggedDevice != nil else { return nil }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if dropTargetID == targetID {
            dropTargetID = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let draggedDevice else { return false }
        if draggedDevice != targetID {
            move(draggedDevice, targetID)
        }
        self.draggedDevice = nil
        dropTargetID = nil
        return true
    }
}

private enum UnifiedConnectionInfoContext: Identifiable {
    case bluetooth(String)
    case ssh(UUID)

    var id: String {
        switch self {
        case .bluetooth(let address):
            return "bluetooth:\(address)"
        case .ssh(let id):
            return "ssh:\(id.uuidString)"
        }
    }
}

private struct DeviceConnectionInfoView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: AppModel
    @ObservedObject var sshManager: SSHHostManagementModel
    let context: UnifiedConnectionInfoContext

    @State private var passwordSaved: Bool?
    @State private var passwordStatusChecked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            PortixDivider()
            details
            HStack {
                Spacer()
                PortixPrimaryButton(
                    title: "关闭",
                    systemImage: "checkmark"
                ) {
                    dismiss()
                }
            }
        }
        .padding(24)
        .frame(width: 460, alignment: .leading)
        .background(PortixColors.canvas)
        .onAppear {
            if case .ssh(let id) = context {
                passwordSaved = sshManager.credentialStatus(for: id)
                passwordStatusChecked = true
            }
        }
    }

    private var header: some View {
        HStack(spacing: PortixSpacing.x3) {
            Image(systemName: iconName)
                .font(.system(size: 18, weight: .medium))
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
                Text(deviceName)
                    .font(PortixTypography.sheetTitle)
                    .foregroundStyle(PortixColors.textPrimary)
                    .lineLimit(1)
                HStack(spacing: PortixSpacing.x2) {
                    Text("设备连接信息")
                        .font(PortixTypography.caption)
                        .foregroundStyle(PortixColors.textSecondary)
                    if let protocolKind {
                        PortixProtocolBadge(kind: protocolKind)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var details: some View {
        switch context {
        case .bluetooth(let address):
            if let device = model.devices.first(where: { $0.address == address }) {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 11) {
                    ConnectionInfoRow(label: "连接协议", value: "蓝牙 SPP")
                    ConnectionInfoRow(label: "蓝牙地址", value: device.address, monospaced: true)
                    ConnectionInfoRow(
                        label: "所属分组",
                        value: unifiedGroupName(bluetoothGroupID: device.groupID)
                    )
                    ConnectionInfoRow(
                        label: "连接状态",
                        value: connectionStatusText(
                            model.activeSession?.deviceAddress == device.address
                                ? model.activeSession?.transportState ?? .disconnected
                                : .disconnected
                        )
                    )
                    ConnectionInfoRow(
                        label: "收藏状态",
                        value: device.isFavorite ? "已收藏" : "未收藏"
                    )
                    ConnectionInfoRow(
                        label: "记住密码",
                        value: "不适用（由 macOS 蓝牙配对管理）"
                    )
                    ConnectionInfoRow(
                        label: "备注",
                        value: displayNotes(device.notes)
                    )
                }
            } else {
                unavailableState
            }

        case .ssh(let id):
            if let host = sshManager.host(id: id) {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 11) {
                    ConnectionInfoRow(label: "连接协议", value: "SSH")
                    ConnectionInfoRow(label: "主机地址", value: host.host, monospaced: true)
                    ConnectionInfoRow(label: "端口", value: String(host.port), monospaced: true)
                    ConnectionInfoRow(label: "用户名", value: host.username, monospaced: true)
                    ConnectionInfoRow(
                        label: "所属分组",
                        value: unifiedGroupName(sshGroupID: host.groupID)
                    )
                    ConnectionInfoRow(
                        label: "连接状态",
                        value: host.isEnabled
                            ? connectionStatusText(
                                model.sshConnectionState(forHostID: host.id) ?? .disconnected
                            )
                            : "已停用"
                    )
                    ConnectionInfoRow(
                        label: "启用状态",
                        value: host.isEnabled ? "已启用" : "已停用"
                    )
                    ConnectionInfoRow(
                        label: "收藏状态",
                        value: host.isFavorite ? "已收藏" : "未收藏"
                    )
                    ConnectionInfoRow(
                        label: "记住密码",
                        value: passwordStatusText
                    )
                    ConnectionInfoRow(
                        label: "备注",
                        value: displayNotes(host.notes)
                    )
                }
            } else {
                unavailableState
            }
        }
    }

    private var unavailableState: some View {
        PortixStatusText(
            text: "设备记录已不存在",
            tone: .error,
            systemImage: "exclamationmark.triangle.fill"
        )
    }

    private var deviceName: String {
        switch context {
        case .bluetooth(let address):
            return model.devices.first(where: { $0.address == address })?.name ?? "蓝牙设备"
        case .ssh(let id):
            return sshManager.host(id: id)?.name ?? "SSH 主机"
        }
    }

    private var iconName: String {
        switch context {
        case .bluetooth: return "wave.3.right.circle.fill"
        case .ssh: return "network"
        }
    }

    private var protocolKind: PortixProtocolKind? {
        switch context {
        case .bluetooth: return .bluetooth
        case .ssh: return .ssh
        }
    }

    private var passwordStatusText: String {
        guard passwordStatusChecked else { return "正在检查…" }
        switch passwordSaved {
        case .some(true): return "是（保存在 PORTIX 密码库）"
        case .some(false): return "否（未保存密码）"
        case .none: return "暂时无法读取"
        }
    }

    private func connectionStatusText(_ state: TerminalConnectionState) -> String {
        switch state {
        case .disconnected: return "未连接"
        case .connecting: return "正在连接"
        case .connected: return "已连接"
        case .disconnecting: return "正在断开"
        case .failed: return "连接失败"
        }
    }

    private func unifiedGroupName(bluetoothGroupID: UUID?) -> String {
        guard let bluetoothGroupID,
              let group = model.unifiedDeviceGroups.first(where: {
                  $0.bluetoothGroupID == bluetoothGroupID
              }) else {
            return "未分组"
        }
        return group.name
    }

    private func unifiedGroupName(sshGroupID: UUID?) -> String {
        guard let sshGroupID,
              let group = model.unifiedDeviceGroups.first(where: {
                  $0.sshGroupID == sshGroupID
              }) else {
            return "未分组"
        }
        return group.name
    }

    private func displayNotes(_ notes: String) -> String {
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "无" : trimmed
    }
}

private struct ConnectionInfoRow: View {
    let label: String
    let value: String
    var monospaced = false

    var body: some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label)
                .font(PortixTypography.caption)
                .foregroundStyle(PortixColors.textSecondary)
                .frame(width: 82, alignment: .leading)
            Text(value)
                .font(
                    monospaced
                        ? PortixTypography.monospacedUI
                        : PortixTypography.primary
                )
                .foregroundStyle(PortixColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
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
        VStack(alignment: .leading, spacing: 20) {
            Text(isRenaming ? "重命名分组" : "新建设备分组")
                .font(PortixTypography.sheetTitle)
                .foregroundStyle(PortixColors.textPrimary)

            TextField("", text: $name)
                .textFieldStyle(.plain)
                .font(PortixTypography.primary)
                .foregroundStyle(PortixColors.textPrimary)
                .focused($isNameFocused)
                .onSubmit {
                    save()
                }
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
                    .strokeBorder(
                        isNameFocused
                            ? PortixColors.accentForeground
                            : PortixColors.border,
                        lineWidth: 1
                    )
                }

            if let saveError {
                Label(saveError, systemImage: "exclamationmark.circle.fill")
                    .font(PortixTypography.caption)
                    .foregroundStyle(PortixColors.errorForeground)
            }

            HStack(spacing: PortixSpacing.x2) {
                Spacer()

                SidebarSheetSecondaryButton(title: "取消") {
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

private struct SidebarSheetSecondaryButton: View {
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
    func sidebarListRow() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(PortixColors.chrome)
    }
}
