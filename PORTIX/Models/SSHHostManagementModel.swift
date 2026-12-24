import Combine
import Foundation

enum SidebarConnectionMode: String, CaseIterable, Identifiable {
    case bluetooth = "蓝牙设备"
    case ssh = "SSH 主机"

    var id: String { rawValue }
}

enum SSHHostDataLoadState: Equatable {
    case idle
    case loading
    case loaded
    case failed(String)
}

struct SSHHostFormDraft: Equatable {
    var name = ""
    var host = ""
    var portText = "22"
    var username = ""
    var groupID: UUID?
    var notes = ""
    var isFavorite = false
    var isEnabled = true

    init() {}

    init(record: SSHHostRecord) {
        name = record.name
        host = record.host
        portText = String(record.port)
        username = record.username
        groupID = record.groupID
        notes = record.notes
        isFavorite = record.isFavorite
        isEnabled = record.isEnabled
    }

    var parsedPort: Int? {
        guard let value = Int(portText), (1...65_535).contains(value) else {
            return nil
        }
        return value
    }

    var validationError: String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "主机名称不能为空"
        }
        if host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "主机地址不能为空"
        }
        if parsedPort == nil {
            return "SSH 端口必须在 1 至 65535 之间"
        }
        if username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "用户名不能为空"
        }
        return nil
    }

    func makeRecord(from original: SSHHostRecord) -> SSHHostRecord {
        var record = original
        record.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        record.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        record.port = parsedPort ?? original.port
        record.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        record.groupID = groupID
        record.notes = notes
        record.isFavorite = isFavorite
        record.isEnabled = isEnabled
        return record
    }
}

@MainActor
final class SSHHostManagementModel: ObservableObject {
    let database: Database
    let vaultSession: VaultSession

    @Published private(set) var hosts: [SSHHostRecord] = []
    @Published private(set) var groups: [SSHHostGroupRecord] = []
    @Published private(set) var loadState: SSHHostDataLoadState = .idle
    @Published private(set) var errorMessage: String?
    @Published private(set) var credentialPresence: [UUID: Bool] = [:]
    @Published var selectedHostID: UUID?

    init(database: Database, vaultSession: VaultSession) {
        self.database = database
        self.vaultSession = vaultSession
    }

    func load() {
        loadState = .loading
        errorMessage = nil
        do {
            let loadedHosts = try database.loadSSHHosts()
            let loadedGroups = try database.loadSSHHostGroups()
            hosts = loadedHosts
            groups = loadedGroups
            refreshCredentialPresence()
            loadState = .loaded
            if let selectedHostID, !hosts.contains(where: { $0.id == selectedHostID }) {
                self.selectedHostID = nil
            }
        } catch {
            let message = Self.userMessage(for: error)
            loadState = .failed(message)
            errorMessage = message
        }
    }

    @discardableResult
    func addHost(from draft: SSHHostFormDraft) -> SSHHostRecord? {
        if let validationError = draft.validationError {
            errorMessage = validationError
            return nil
        }
        guard let port = draft.parsedPort else { return nil }
        do {
            let record = try database.addSSHHost(
                name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
                host: draft.host.trimmingCharacters(in: .whitespacesAndNewlines),
                port: port,
                username: draft.username.trimmingCharacters(in: .whitespacesAndNewlines),
                groupID: draft.groupID,
                notes: draft.notes,
                isFavorite: draft.isFavorite,
                isEnabled: draft.isEnabled
            )
            hosts.append(record)
            credentialPresence[record.id] = false
            sortHosts()
            selectedHostID = record.id
            if record.isFavorite {
                FavoriteActivityStore.markSSH(id: record.id)
            }
            errorMessage = nil
            return record
        } catch {
            errorMessage = Self.userMessage(for: error)
            return nil
        }
    }

    func updateHost(_ original: SSHHostRecord, with draft: SSHHostFormDraft) -> Bool {
        if let validationError = draft.validationError {
            errorMessage = validationError
            return false
        }
        let updated = draft.makeRecord(from: original)
        do {
            try database.updateSSHHost(updated)
            var local = updated
            local.updatedAt = Date()
            replaceHost(local)
            if original.isFavorite != updated.isFavorite {
                if updated.isFavorite {
                    FavoriteActivityStore.markSSH(id: updated.id)
                } else {
                    FavoriteActivityStore.clearSSH(id: updated.id)
                }
            }
            errorMessage = nil
            return true
        } catch {
            errorMessage = Self.userMessage(for: error)
            return false
        }
    }

    func deleteHost(id: UUID) {
        do {
            try database.deleteSSHHost(id: id)
            FavoriteActivityStore.clearSSH(id: id)
            hosts.removeAll { $0.id == id }
            credentialPresence[id] = nil
            if selectedHostID == id {
                selectedHostID = nil
            }
            errorMessage = nil
        } catch {
            errorMessage = Self.userMessage(for: error)
        }
    }

    func toggleFavorite(id: UUID) {
        guard let host = hosts.first(where: { $0.id == id }) else { return }
        setFavorite(id: id, isFavorite: !host.isFavorite)
    }

    func setFavorite(id: UUID, isFavorite: Bool) {
        do {
            try database.setSSHHostFavorite(id: id, isFavorite: isFavorite)
            guard let index = hosts.firstIndex(where: { $0.id == id }) else { return }
            hosts[index].isFavorite = isFavorite
            hosts[index].updatedAt = Date()
            if isFavorite {
                FavoriteActivityStore.markSSH(id: id)
            } else {
                FavoriteActivityStore.clearSSH(id: id)
            }
            errorMessage = nil
        } catch {
            errorMessage = Self.userMessage(for: error)
        }
    }

    func setEnabled(id: UUID, isEnabled: Bool) {
        do {
            try database.setSSHHostEnabled(id: id, isEnabled: isEnabled)
            guard let index = hosts.firstIndex(where: { $0.id == id }) else { return }
            hosts[index].isEnabled = isEnabled
            hosts[index].updatedAt = Date()
            errorMessage = nil
        } catch {
            errorMessage = Self.userMessage(for: error)
        }
    }

    func moveHost(id: UUID, toGroup groupID: UUID?) {
        do {
            try database.updateSSHHostGroup(id: id, groupID: groupID)
            guard let index = hosts.firstIndex(where: { $0.id == id }) else { return }
            hosts[index].groupID = groupID
            hosts[index].updatedAt = Date()
            sortHosts()
            errorMessage = nil
        } catch {
            errorMessage = Self.userMessage(for: error)
        }
    }

    @discardableResult
    func addGroup(
        name: String,
        sortOrder: Int = 0
    ) -> SSHHostGroupRecord? {
        do {
            let group = try database.addSSHHostGroup(
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                sortOrder: sortOrder
            )
            groups.append(group)
            sortGroups()
            errorMessage = nil
            return group
        } catch {
            errorMessage = Self.groupMessage(for: error)
            return nil
        }
    }

    func renameGroup(id: UUID, name: String) -> Bool {
        do {
            let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
            try database.renameSSHHostGroup(id: id, name: normalized)
            guard let index = groups.firstIndex(where: { $0.id == id }) else { return true }
            groups[index].name = normalized
            groups[index].updatedAt = Date()
            sortGroups()
            errorMessage = nil
            return true
        } catch {
            errorMessage = Self.groupMessage(for: error)
            return false
        }
    }

    func setGroupExpanded(id: UUID, isExpanded: Bool) {
        do {
            try database.setSSHHostGroupExpanded(id: id, isExpanded: isExpanded)
            guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
            groups[index].isExpanded = isExpanded
            groups[index].updatedAt = Date()
            errorMessage = nil
        } catch {
            errorMessage = Self.userMessage(for: error)
        }
    }

    func deleteGroup(id: UUID) {
        do {
            try database.deleteSSHHostGroup(id: id)
            groups.removeAll { $0.id == id }
            for index in hosts.indices where hosts[index].groupID == id {
                hosts[index].groupID = nil
            }
            sortHosts()
            errorMessage = nil
        } catch {
            errorMessage = Self.userMessage(for: error)
        }
    }

    func updateGroupSortOrders(_ ordered: [(id: UUID, sortOrder: Int)]) -> Bool {
        do {
            for item in ordered {
                try database.updateSSHHostGroupSortOrder(
                    id: item.id,
                    sortOrder: item.sortOrder
                )
            }
            for item in ordered {
                guard let index = groups.firstIndex(where: { $0.id == item.id }) else {
                    continue
                }
                groups[index].sortOrder = item.sortOrder
                groups[index].updatedAt = Date()
            }
            sortGroups()
            errorMessage = nil
            return true
        } catch {
            errorMessage = Self.userMessage(for: error)
            return false
        }
    }

    /// Applies the unified sidebar's persisted order without changing the
    /// database schema. Bluetooth devices use the same numeric ranks in their
    /// own table, so both protocols can participate in one visual ordering.
    func updateUnifiedHostOrder(
        _ ordered: [(id: UUID, groupID: UUID?, sortOrder: Int)]
    ) -> Bool {
        do {
            for item in ordered {
                try database.updateSSHHostGroup(id: item.id, groupID: item.groupID)
                try database.updateSSHHostSortOrder(id: item.id, sortOrder: item.sortOrder)
            }
            for item in ordered {
                guard let index = hosts.firstIndex(where: { $0.id == item.id }) else {
                    continue
                }
                hosts[index].groupID = item.groupID
                hosts[index].sortOrder = item.sortOrder
                hosts[index].updatedAt = Date()
            }
            sortHosts()
            errorMessage = nil
            return true
        } catch {
            errorMessage = Self.userMessage(for: error)
            return false
        }
    }

    func hosts(in groupID: UUID?, excludingFavorites: Bool = false) -> [SSHHostRecord] {
        hosts.filter {
            $0.groupID == groupID && (!excludingFavorites || !$0.isFavorite)
        }
    }

    var favoriteHosts: [SSHHostRecord] {
        hosts.filter(\.isFavorite)
    }

    func host(id: UUID?) -> SSHHostRecord? {
        guard let id else { return nil }
        return hosts.first(where: { $0.id == id })
    }

    func group(id: UUID?) -> SSHHostGroupRecord? {
        guard let id else { return nil }
        return groups.first(where: { $0.id == id })
    }

    func clearError() {
        errorMessage = nil
    }

    func saveCredential(password: String, for hostID: UUID) -> Bool {
        do {
            try vaultSession.saveSSHCredential(password: password, for: hostID)
            credentialPresence[hostID] = true
            errorMessage = nil
            return true
        } catch {
            errorMessage = "密码保存失败：\(Self.userMessage(for: error))"
            return false
        }
    }

    func deleteCredential(for hostID: UUID) -> Bool {
        do {
            try vaultSession.deleteSSHCredential(for: hostID)
            credentialPresence[hostID] = false
            errorMessage = nil
            return true
        } catch {
            errorMessage = "删除已保存密码失败：\(Self.userMessage(for: error))"
            return false
        }
    }

    func credentialStatus(for hostID: UUID) -> Bool? {
        if let cached = credentialPresence[hostID] {
            return cached
        }
        do {
            let saved = try vaultSession.hasSSHCredential(for: hostID)
            credentialPresence[hostID] = saved
            return saved
        } catch {
            errorMessage = "无法读取密码保存状态：\(Self.userMessage(for: error))"
            return nil
        }
    }

    func markConnected(hostID: UUID, at date: Date = Date()) {
        do {
            try database.updateSSHHostLastConnected(id: hostID, date: date)
            guard let index = hosts.firstIndex(where: { $0.id == hostID }) else {
                return
            }
            hosts[index].lastConnectedAt = date
            hosts[index].updatedAt = date
        } catch {
            errorMessage = Self.userMessage(for: error)
        }
    }

    private func refreshCredentialPresence() {
        var refreshed: [UUID: Bool] = [:]
        for host in hosts {
            if let saved = try? vaultSession.hasSSHCredential(for: host.id) {
                refreshed[host.id] = saved
            }
        }
        credentialPresence = refreshed
    }

    private func replaceHost(_ host: SSHHostRecord) {
        if let index = hosts.firstIndex(where: { $0.id == host.id }) {
            hosts[index] = host
        } else {
            hosts.append(host)
        }
        sortHosts()
    }

    private func sortHosts() {
        hosts.sort {
            if $0.sortOrder != $1.sortOrder {
                return $0.sortOrder < $1.sortOrder
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private func sortGroups() {
        groups.sort {
            if $0.sortOrder != $1.sortOrder {
                return $0.sortOrder < $1.sortOrder
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private static func userMessage(for error: Error) -> String {
        if let databaseError = error as? DatabaseError {
            return databaseError.localizedDescription
        }
        return "SSH 主机数据操作失败：\(error.localizedDescription)"
    }

    private static func groupMessage(for error: Error) -> String {
        let message = userMessage(for: error)
        if message.localizedCaseInsensitiveContains("UNIQUE constraint failed")
            && message.localizedCaseInsensitiveContains("ssh_host_groups.name") {
            return "SSH 分组名称已存在"
        }
        return message
    }
}
