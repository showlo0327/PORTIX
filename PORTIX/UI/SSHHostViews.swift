import SwiftUI

struct SSHHostSidebarContent: View {
    @ObservedObject var manager: SSHHostManagementModel
    let addGroup: () -> Void
    let renameGroup: (SSHHostGroupRecord) -> Void
    let deleteGroup: (SSHHostGroupRecord) -> Void
    let editHost: (SSHHostRecord) -> Void
    let deleteHost: (SSHHostRecord) -> Void
    let connectHost: (SSHHostRecord, Bool) -> Void

    var body: some View {
        VStack(spacing: 0) {
            sidebarHeader
            if case .failed(let message) = manager.loadState {
                errorBanner(message)
            }
            Divider()
            content
        }
    }

    private var sidebarHeader: some View {
        HStack(spacing: BCSpace.x2) {
            VStack(alignment: .leading, spacing: 1) {
                Text("SSH 主机")
                    .font(BCFont.sectionHeader)
                    .foregroundStyle(BCColor.secondaryText)
                Text("\(manager.hosts.count) 个配置")
                    .font(BCFont.caption)
                    .foregroundStyle(BCColor.tertiaryText)
            }
            Spacer()
            BCIconButton(
                systemImage: "arrow.clockwise",
                help: "刷新 SSH 主机",
                isDisabled: manager.loadState == .loading,
                action: manager.load
            )
            BCIconButton(
                systemImage: "folder.badge.plus",
                help: "新建 SSH 分组",
                action: addGroup
            )
        }
        .padding(.horizontal, BCSpace.x3)
        .padding(.vertical, BCSpace.x2)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: BCSpace.x2) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(BCFont.caption)
                .foregroundStyle(BCColor.secondaryText)
                .lineLimit(2)
            Spacer(minLength: 0)
            Button {
                manager.clearError()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(BCColor.secondaryText)
            .help("关闭错误提示")
        }
        .padding(.horizontal, BCSpace.x3)
        .padding(.vertical, BCSpace.x2)
        .background(Color.orange.opacity(0.08))
    }

    @ViewBuilder
    private var content: some View {
        if manager.loadState == .loading && manager.hosts.isEmpty {
            VStack(spacing: BCSpace.x2) {
                ProgressView()
                    .controlSize(.small)
                Text("正在加载 SSH 主机…")
                    .font(BCFont.caption)
                    .foregroundStyle(BCColor.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if manager.hosts.isEmpty && manager.groups.isEmpty {
            ContentUnavailableView(
                "还没有 SSH 主机",
                systemImage: "server.rack",
                description: Text("点击“+”添加第一台 SSH 主机。")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            hostList
        }
    }

    private var hostList: some View {
        List(selection: $manager.selectedHostID) {
            if !manager.favoriteHosts.isEmpty {
                Section {
                    ForEach(manager.favoriteHosts) { host in
                        hostRow(host)
                    }
                } header: {
                    BCSectionHeader(
                        title: "收藏",
                        systemImage: "star.fill",
                        count: manager.favoriteHosts.count
                    )
                    .textCase(nil)
                }
            }

            ForEach(manager.groups) { group in
                Section {
                    if group.isExpanded {
                        let items = manager.hosts(
                            in: group.id,
                            excludingFavorites: true
                        )
                        if items.isEmpty {
                            Text("此分组中暂无其他主机")
                                .font(BCFont.caption)
                                .foregroundStyle(BCColor.tertiaryText)
                                .padding(.vertical, 4)
                        } else {
                            ForEach(items) { host in
                                hostRow(host)
                            }
                        }
                    }
                } header: {
                    SSHGroupHeader(
                        group: group,
                        hostCount: manager.hosts(in: group.id).count,
                        toggle: {
                            manager.setGroupExpanded(
                                id: group.id,
                                isExpanded: !group.isExpanded
                            )
                        },
                        rename: { renameGroup(group) },
                        delete: { deleteGroup(group) }
                    )
                    .textCase(nil)
                }
            }

            let ungrouped = manager.hosts(in: nil, excludingFavorites: true)
            if !ungrouped.isEmpty {
                Section {
                    ForEach(ungrouped) { host in
                        hostRow(host)
                    }
                } header: {
                    BCSectionHeader(
                        title: "未分组",
                        systemImage: "tray",
                        count: ungrouped.count
                    )
                    .textCase(nil)
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func hostRow(_ host: SSHHostRecord) -> some View {
        SSHHostRow(
            host: host,
            isSelected: manager.selectedHostID == host.id,
            hasSavedPassword: manager.credentialPresence[host.id] == true,
            toggleFavorite: {
                manager.toggleFavorite(id: host.id)
            }
        )
        .tag(host.id)
        .onTapGesture(count: 2) {
            connectHost(host, false)
        }
        .contextMenu {
            Button("连接") {
                connectHost(host, false)
            }
            Button("新建独立会话") {
                connectHost(host, true)
            }
            Divider()
            Button("编辑") {
                editHost(host)
            }
            Button(host.isFavorite ? "取消收藏" : "收藏") {
                manager.toggleFavorite(id: host.id)
            }
            Button(host.isEnabled ? "停用" : "启用") {
                manager.setEnabled(id: host.id, isEnabled: !host.isEnabled)
            }
            Menu("移动到分组") {
                Button {
                    manager.moveHost(id: host.id, toGroup: nil)
                } label: {
                    Label(
                        "未分组",
                        systemImage: host.groupID == nil ? "checkmark" : "tray"
                    )
                }
                Divider()
                ForEach(manager.groups) { group in
                    Button {
                        manager.moveHost(id: host.id, toGroup: group.id)
                    } label: {
                        Label(
                            group.name,
                            systemImage: host.groupID == group.id ? "checkmark" : "folder"
                        )
                    }
                }
            }
            Divider()
            Button("删除", role: .destructive) {
                deleteHost(host)
            }
        }
    }
}

private struct SSHGroupHeader: View {
    let group: SSHHostGroupRecord
    let hostCount: Int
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
            Text("\(hostCount)")
                .font(.system(size: 11, weight: .regular, design: .monospaced))
        }
        .foregroundStyle(BCColor.secondaryText)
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

private struct SSHHostRow: View {
    let host: SSHHostRecord
    let isSelected: Bool
    let hasSavedPassword: Bool
    let toggleFavorite: () -> Void

    var body: some View {
        HStack(spacing: BCSpace.x2) {
            Image(systemName: host.isEnabled ? "server.rack" : "pause.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(host.isEnabled ? statusColor : BCColor.tertiaryText)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(host.name)
                    .font(BCFont.primaryMedium)
                    .foregroundStyle(primaryColor)
                    .lineLimit(1)
                Text("\(host.username)@\(host.host):\(host.port)")
                    .font(BCFont.monospacedMetadata)
                    .foregroundStyle(secondaryColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !host.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(host.notes)
                        .font(BCFont.caption)
                        .foregroundStyle(isSelected ? secondaryColor : BCColor.tertiaryText)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: BCSpace.x1)

            if hasSavedPassword {
                Image(systemName: "key.fill")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(secondaryColor)
                    .help("已保存加密密码")
            }

            Button(action: toggleFavorite) {
                Image(systemName: host.isFavorite ? "star.fill" : "star")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(
                        host.isFavorite
                            ? (isSelected ? primaryColor : Color.yellow)
                            : secondaryColor
                    )
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help(host.isFavorite ? "取消收藏" : "收藏 SSH 主机")
        }
        .frame(minHeight: host.notes.isEmpty ? 42 : 54)
        .opacity(host.isEnabled ? 1 : 0.58)
        .contentShape(Rectangle())
    }

    private var primaryColor: Color {
        isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : BCColor.primaryText
    }

    private var secondaryColor: Color {
        isSelected
            ? Color(nsColor: .alternateSelectedControlTextColor).opacity(0.82)
            : BCColor.secondaryText
    }

    private var statusColor: Color {
        isSelected
            ? Color(nsColor: .alternateSelectedControlTextColor)
            : Color.accentColor
    }
}

struct SSHHostDetailView: View {
    @ObservedObject var manager: SSHHostManagementModel
    let connect: (SSHHostRecord) -> Void

    var body: some View {
        Group {
            if let host = manager.host(id: manager.selectedHostID) {
                detail(host)
            } else {
                ContentUnavailableView(
                    "选择一台 SSH 主机",
                    systemImage: "server.rack",
                    description: Text("在左侧选择一个 SSH 主机查看配置详情。")
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BCColor.window)
        .navigationTitle("SSH 主机")
    }

    private func detail(_ host: SSHHostRecord) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BCSpace.x6) {
                HStack(spacing: BCSpace.x4) {
                    Image(systemName: host.isEnabled ? "server.rack" : "pause.circle.fill")
                        .font(.system(size: 25, weight: .medium))
                        .foregroundStyle(
                            host.isEnabled
                                ? PortixColors.accentForeground
                                : PortixColors.textSecondary
                        )
                        .frame(width: 52, height: 52)
                        .background(
                            host.isEnabled
                                ? PortixColors.activeBackground
                                : PortixColors.surface,
                            in: RoundedRectangle(cornerRadius: 12)
                        )
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: BCSpace.x2) {
                            Text(host.name)
                                .font(.system(size: 21, weight: .semibold))
                            if host.isFavorite {
                                Image(systemName: "star.fill")
                                    .foregroundStyle(.yellow)
                                    .help("已收藏")
                            }
                        }
                        Text("\(host.username)@\(host.host):\(host.port)")
                            .font(BCFont.monospacedUI)
                            .foregroundStyle(BCColor.secondaryText)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    PortixPrimaryButton(
                        title: "连接",
                        systemImage: "network",
                        isDisabled: !host.isEnabled
                    ) {
                        connect(host)
                    }
                }

                Divider()

                VStack(spacing: BCSpace.x3) {
                    detailRow("主机名称", host.name)
                    detailRow("地址", host.host)
                    detailRow("端口", String(host.port))
                    detailRow("用户名", host.username)
                    detailRow("所属分组", manager.group(id: host.groupID)?.name ?? "未分组")
                    detailRow("状态", host.isEnabled ? "已启用" : "已停用")
                    detailRow("收藏", host.isFavorite ? "已收藏" : "未收藏")
                    detailRow("密码状态", credentialStatusText(for: host))
                    if let lastConnectedAt = host.lastConnectedAt {
                        detailRow("最近连接", lastConnectedAt.formatted(date: .abbreviated, time: .shortened))
                    }
                }

                VStack(alignment: .leading, spacing: BCSpace.x2) {
                    Text("备注")
                        .font(BCFont.sectionHeader)
                        .foregroundStyle(BCColor.secondaryText)
                    Text(host.notes.isEmpty ? "无备注" : host.notes)
                        .font(BCFont.primary)
                        .foregroundStyle(host.notes.isEmpty ? BCColor.tertiaryText : BCColor.primaryText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(BCSpace.x3)
                        .background(
                            BCColor.control.opacity(0.7),
                            in: RoundedRectangle(cornerRadius: BCRadius.panel)
                        )
                }
            }
            .padding(BCSpace.x6)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func credentialStatusText(for host: SSHHostRecord) -> String {
        switch manager.credentialPresence[host.id] {
        case true?:
            return "已保存加密密码"
        case false?:
            return "尚未保存密码"
        case nil:
            return "暂时无法读取"
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: BCSpace.x4) {
            Text(title)
                .font(BCFont.status)
                .foregroundStyle(BCColor.secondaryText)
                .frame(width: 76, alignment: .leading)
            Text(value)
                .font(BCFont.primary)
                .foregroundStyle(BCColor.primaryText)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }
}
