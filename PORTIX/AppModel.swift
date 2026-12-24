import AppKit
import Foundation

struct SSHOneTimePasswordPrompt: Identifiable, Equatable {
    let id = UUID()
    let hostID: UUID
    let hostName: String
    let destination: String
}

struct SSHHostKeyPrompt: Identifiable, Equatable {
    enum Kind: Equatable {
        case firstUse
        case changed(previousFingerprint: String)
    }

    let id: UUID
    let sessionID: UUID
    let hostName: String
    let host: String
    let port: Int
    let algorithm: String
    let fingerprint: String
    let kind: Kind
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var groups: [DeviceGroup] = []
    @Published private(set) var devices: [DeviceRecord] = []
    @Published var tabs: [TerminalSession] = []
    @Published var activeTabID: UUID?
    @Published var selectedDeviceAddress: String?
    @Published var errorMessage: String?
    @Published var isLogSettingsPresented = false
    @Published var isLogHistoryPresented = false
    @Published var isRemoteConnectionPresented = false
    @Published var sessionPendingClose: TerminalSession?
    @Published var terminalFindRequestID = 0
    @Published var logFolderURL: URL
    @Published private(set) var logHistory: [LogHistoryEntry] = []
    @Published var sidebarMode: SidebarConnectionMode = .bluetooth
    @Published var sshOneTimePasswordPrompt: SSHOneTimePasswordPrompt?
    @Published var sshHostKeyPrompt: SSHHostKeyPrompt?

    let browser: BluetoothBrowser
    let database: Database
    let vaultSession: VaultSession
    let sshHostManager: SSHHostManagementModel
    let hostKeyTrustStore: SSHHostKeyTrustStore
    let defaultLogFolderURL: URL
    private let logFolderStore = LogFolderStore()
    private var sshSessionHostIDs: [UUID: UUID] = [:]
    private var pendingHostKeyPrompts: [PendingHostKeyPrompt] = []

    private struct PendingHostKeyPrompt {
        let prompt: SSHHostKeyPrompt
        let continuation: CheckedContinuation<Bool, Never>
    }

    var activeSession: TerminalSession? {
        guard let activeTabID else { return nil }
        return tabs.first(where: { $0.id == activeTabID })
    }

    /// Grouping is hidden in the 1.0.1 UI, but existing databases still keep
    /// group identifiers. New devices use the legacy fallback group silently.
    var defaultStorageGroupID: UUID? {
        groups.first(where: { $0.name == "其他设备" })?.id ?? groups.last?.id
    }

    init(
        database: Database,
        vaultSession: VaultSession,
        hostKeyTrustStore: SSHHostKeyTrustStore = SSHHostKeyTrustStore()
    ) {
        self.database = database
        self.vaultSession = vaultSession
        self.hostKeyTrustStore = hostKeyTrustStore
        sshHostManager = SSHHostManagementModel(
            database: database,
            vaultSession: vaultSession
        )
        let fileManager = FileManager.default
        let downloadsFolder = fileManager.urls(
            for: .downloadsDirectory,
            in: .userDomainMask
        ).first ?? fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Downloads", isDirectory: true)
        try? fileManager.createDirectory(at: downloadsFolder, withIntermediateDirectories: true)
        defaultLogFolderURL = downloadsFolder
        logFolderURL = logFolderStore.load(defaultURL: downloadsFolder)
        browser = BluetoothBrowser()

        groups = (try? database.loadGroups()) ?? []
        devices = (try? database.loadDevices()) ?? []
        logHistory = (try? database.loadLogHistory()) ?? []
        createInitialTab()
        sshHostManager.load()
        ensureUnifiedGroupsForSSH()
    }

    private func createInitialTab() {
        _ = newLocalShellSession()
    }

    @discardableResult
    func newLocalShellSession() -> TerminalSession {
        let session = makeSession(
            title: "本地终端",
            transportKind: .localShell
        )
        tabs.append(session)
        activeTabID = session.id
        session.connect(to: .localShell)
        return session
    }

    private func makeSession(
        title: String,
        transportKind: TerminalTransportKind = .bluetooth
    ) -> TerminalSession {
        let transport: any TerminalTransport
        switch transportKind {
        case .bluetooth:
            transport = BluetoothTerminalTransportAdapter()
        case .ssh:
            transport = SSHTerminalTransportAdapter()
        case .localShell:
            transport = LocalShellTransport()
        }
        let session = TerminalSession(title: title, transport: transport)
        if transportKind == .localShell {
            session.onTransportStateChanged = { [weak self] state in
                if case .failed(let failure) = state {
                    self?.errorMessage = failure.portixDisplayMessage
                }
            }
        }
        session.onConnected = { [weak self] address, name in
            self?.didConnect(address: address, name: name)
        }
        session.logger.onLogStarted = { [weak self, weak session] url, date in
            guard let self, let session else { return }
            let identity = session.currentLogIdentity()
            do {
                try self.database.insertLogHistory(
                    path: url.path,
                    deviceAddress: identity.address,
                    deviceName: identity.name,
                    startedAt: date
                )
                self.logHistory = try self.database.loadLogHistory()
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
        return session
    }

    func closeTab(_ session: TerminalSession) {
        cancelHostKeyPrompts(for: session.id)
        sshSessionHostIDs.removeValue(forKey: session.id)
        session.disconnect()
        if session.logger.isLogging {
            session.logger.stop()
        }
        guard let index = tabs.firstIndex(where: { $0.id == session.id }) else { return }
        let wasActive = activeTabID == session.id
        tabs.remove(at: index)
        if tabs.isEmpty {
            activeTabID = nil
        } else if wasActive {
            activeTabID = tabs[min(index, tabs.count - 1)].id
        }
    }

    func requestCloseTab(_ session: TerminalSession) {
        guard tabs.contains(where: { $0.id == session.id }) else { return }
        if session.connectionState.isConnected {
            sessionPendingClose = session
        } else {
            closeTab(session)
        }
    }

    func cancelClosePendingTab() {
        sessionPendingClose = nil
    }

    func confirmClosePendingTab() {
        guard let session = sessionPendingClose else { return }
        sessionPendingClose = nil
        closeTab(session)
    }

    func selectTab(_ session: TerminalSession) {
        guard tabs.contains(where: { $0.id == session.id }) else { return }
        activeTabID = session.id
        if let address = session.deviceAddress {
            selectedDeviceAddress = address
        }
    }

    func selectedPeer() -> BluetoothPeer? {
        if let address = selectedDeviceAddress {
            if let device = devices.first(where: { $0.address == address }) {
                return BluetoothPeer(
                    address: device.address,
                    name: device.name,
                    isPaired: browser.peers.first(where: { $0.address == address })?.isPaired ?? false
                )
            }
            if let peer = browser.peers.first(where: { $0.address == address }) {
                return peer
            }
        }
        return nil
    }

    func connectSelected() {
        guard let peer = selectedPeer() else {
            errorMessage = "请先在左侧选择一个蓝牙设备。"
            return
        }
        connect(peer: peer)
    }

    func connectBluetoothAdapter() {
        guard let window = NSApp.keyWindow
                ?? NSApp.mainWindow
                ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeKey }) else {
            errorMessage = "找不到可用于显示蓝牙选择器的窗口。"
            return
        }
        browser.presentSystemDeviceSelector(in: window) { [weak self] address in
            guard let self,
                  let address,
                  let peer = self.browser.peers.first(where: {
                      $0.address == address
                  }) else {
                return
            }
            self.selectBluetoothAdapter(peer)
        }
    }

    func selectBluetoothAdapter(_ peer: BluetoothPeer) {
        if devices.first(where: { $0.address == peer.address }) == nil {
            _ = remember(peer: peer)
        }
        if let index = devices.firstIndex(where: { $0.address == peer.address }),
           !devices[index].isFavorite {
            do {
                try database.setFavorite(address: peer.address, isFavorite: true)
                devices = try database.loadDevices()
                FavoriteActivityStore.markBluetooth(address: peer.address)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        connect(peer: peer)
    }

    func connect(peer: BluetoothPeer) {
        let session = sessionForConnection(for: .bluetooth)
        if devices.first(where: { $0.address == peer.address }) == nil {
            remember(peer: peer)
        }
        selectedDeviceAddress = peer.address
        session.connect(to: peer)
    }

    func requestSSHConnection(
        to host: SSHHostRecord,
        forceNewSession: Bool = false
    ) {
        guard let current = sshHostManager.host(id: host.id) else {
            errorMessage = "SSH 主机不存在，可能已被删除。"
            return
        }
        guard current.isEnabled else {
            errorMessage = "SSH 主机“\(current.name)”已停用，请先启用。"
            return
        }
        guard vaultSession.isUnlocked else {
            errorMessage = "密码库尚未解锁，无法读取 SSH 密码。"
            return
        }

        if !forceNewSession,
           let existing = existingSSHSession(for: current.id),
           existing.connectionState.isBusy || existing.connectionState.isConnected {
            activateSSHSession(existing)
            return
        }

        do {
            if let password = try vaultSession.decryptSSHCredential(for: current.id) {
                beginSSHConnection(
                    to: current,
                    password: password,
                    forceNewSession: forceNewSession
                )
            } else {
                let prompt = SSHOneTimePasswordPrompt(
                    hostID: current.id,
                    hostName: current.name,
                    destination: "\(current.username)@\(current.host):\(current.port)"
                )
                if sshOneTimePasswordPrompt?.hostID != current.id {
                    sshOneTimePasswordPrompt = prompt
                }
            }
        } catch {
            errorMessage = "无法读取该主机已保存的 SSH 密码，请重新保存密码后再试。"
        }
    }

    func sshConnectionState(forHostID hostID: UUID) -> TerminalConnectionState? {
        existingSSHSession(for: hostID)?.transportState
    }

    func connectSSHHostWithTemporaryPassword(
        hostID: UUID,
        password: String
    ) {
        guard sshOneTimePasswordPrompt?.hostID == hostID else {
            return
        }
        guard !password.isEmpty else {
            errorMessage = "请输入一次性 SSH 密码。"
            return
        }
        guard let host = sshHostManager.host(id: hostID) else {
            sshOneTimePasswordPrompt = nil
            errorMessage = "SSH 主机不存在。"
            return
        }
        sshOneTimePasswordPrompt = nil
        beginSSHConnection(
            to: host,
            password: password,
            forceNewSession: false
        )
    }

    func cancelSSHOneTimePasswordPrompt() {
        sshOneTimePasswordPrompt = nil
    }

    func respondSSHHostKeyPrompt(trusted: Bool) {
        guard let current = sshHostKeyPrompt,
              let index = pendingHostKeyPrompts.firstIndex(where: {
                  $0.prompt.id == current.id
              }) else {
            sshHostKeyPrompt = nil
            return
        }
        let pending = pendingHostKeyPrompts.remove(at: index)

        if trusted {
            do {
                try hostKeyTrustStore.save(
                    host: current.host,
                    port: current.port,
                    algorithm: current.algorithm,
                    fingerprint: current.fingerprint
                )
            } catch {
                errorMessage = "已允许本次连接，但无法保存主机指纹信任记录：\(error.localizedDescription)"
            }
        }

        sshHostKeyPrompt = nil
        pending.continuation.resume(returning: trusted)
        DispatchQueue.main.async { [weak self] in
            self?.showNextHostKeyPromptIfNeeded()
        }
    }

    private func beginSSHConnection(
        to host: SSHHostRecord,
        password: String,
        forceNewSession: Bool
    ) {
        let session: TerminalSession
        if !forceNewSession,
           let existing = existingSSHSession(for: host.id),
           !existing.connectionState.isConnected,
           !existing.connectionState.isBusy {
            session = existing
        } else {
            session = makeSession(title: host.name, transportKind: .ssh)
            sshSessionHostIDs[session.id] = host.id
            tabs.append(session)
        }

        session.onTransportStateChanged = { [weak self, weak session] state in
            guard let self, let session,
                  let hostID = self.sshSessionHostIDs[session.id] else {
                return
            }
            switch state {
            case .connected:
                self.sshHostManager.markConnected(hostID: hostID)
                self.errorMessage = nil
            case .failed(let failure):
                self.errorMessage = failure.portixDisplayMessage
            case .disconnected, .connecting, .disconnecting:
                break
            }
        }

        let sessionID = session.id
        let request = SSHConnectionRequest(
            displayName: host.name,
            host: host.host,
            port: host.port,
            username: host.username,
            password: password,
            terminalSize: TerminalWindowSize(columns: 120, rows: 40),
            timeout: 15,
            hostKeyHandler: { [weak self] key in
                guard let self else { return false }
                return await self.confirmSSHHostKey(
                    key,
                    hostName: host.name,
                    host: host.host,
                    port: host.port,
                    sessionID: sessionID
                )
            }
        )

        activeTabID = session.id
        selectedSSHHostID = host.id
        sidebarMode = .bluetooth
        session.connect(to: .ssh(request))
    }

    private func existingSSHSession(for hostID: UUID) -> TerminalSession? {
        for (sessionID, mappedHostID) in sshSessionHostIDs where mappedHostID == hostID {
            if let session = tabs.first(where: { $0.id == sessionID }) {
                return session
            }
        }
        return nil
    }

    private func activateSSHSession(_ session: TerminalSession) {
        activeTabID = session.id
        if let hostID = sshSessionHostIDs[session.id] {
            selectedSSHHostID = hostID
        }
        sidebarMode = .bluetooth
    }

    private var selectedSSHHostID: UUID? {
        get { sshHostManager.selectedHostID }
        set { sshHostManager.selectedHostID = newValue }
    }

    private func confirmSSHHostKey(
        _ key: TerminalHostKeyInfo,
        hostName: String,
        host: String,
        port: Int,
        sessionID: UUID
    ) async -> Bool {
        if let trusted = hostKeyTrustStore.record(host: host, port: port),
           trusted.fingerprint == key.sha256Fingerprint {
            return true
        }

        let kind: SSHHostKeyPrompt.Kind
        if let trusted = hostKeyTrustStore.record(host: host, port: port) {
            kind = .changed(previousFingerprint: trusted.fingerprint)
        } else {
            kind = .firstUse
        }
        let prompt = SSHHostKeyPrompt(
            id: UUID(),
            sessionID: sessionID,
            hostName: hostName,
            host: host,
            port: port,
            algorithm: key.algorithm,
            fingerprint: key.sha256Fingerprint,
            kind: kind
        )

        return await withCheckedContinuation { continuation in
            pendingHostKeyPrompts.append(PendingHostKeyPrompt(
                prompt: prompt,
                continuation: continuation
            ))
            showNextHostKeyPromptIfNeeded()
        }
    }

    private func showNextHostKeyPromptIfNeeded() {
        guard sshHostKeyPrompt == nil else { return }
        sshHostKeyPrompt = pendingHostKeyPrompts.first?.prompt
    }

    private func cancelHostKeyPrompts(for sessionID: UUID) {
        var remaining: [PendingHostKeyPrompt] = []
        for pending in pendingHostKeyPrompts {
            if pending.prompt.sessionID == sessionID {
                pending.continuation.resume(returning: false)
            } else {
                remaining.append(pending)
            }
        }
        pendingHostKeyPrompts = remaining
        if sshHostKeyPrompt?.sessionID == sessionID {
            sshHostKeyPrompt = nil
            showNextHostKeyPromptIfNeeded()
        }
    }

    private func cancelAllHostKeyPrompts() {
        let pending = pendingHostKeyPrompts
        pendingHostKeyPrompts = []
        sshHostKeyPrompt = nil
        for item in pending {
            item.continuation.resume(returning: false)
        }
    }

    private func sessionForConnection(for kind: TerminalTransportKind) -> TerminalSession {
        if let activeSession,
           activeSession.capabilities.kind == kind,
           !activeSession.connectionState.isConnected,
           !activeSession.connectionState.isBusy {
            return activeSession
        }
        let session = makeSession(title: "新终端", transportKind: kind)
        tabs.append(session)
        activeTabID = session.id
        return session
    }

    func reconnectActive() {
        if let session = activeSession,
           let hostID = sshSessionHostIDs[session.id],
           let host = sshHostManager.host(id: hostID),
           !session.connectionState.isConnected {
            requestSSHConnection(to: host)
            return
        }
        activeSession?.reconnect()
    }

    func disconnectActive() {
        activeSession?.disconnect()
    }

    private func didConnect(address: String, name: String) {
        if let index = devices.firstIndex(where: { $0.address == address }) {
            devices[index].lastConnectedAt = Date()
            try? database.updateLastConnected(address: address, date: Date())
            if devices[index].name == address, !name.isEmpty {
                devices[index].name = name
                try? database.saveDevice(devices[index])
            }
        } else {
            let peer = BluetoothPeer(address: address, name: name, isPaired: false)
            remember(peer: peer)
            if let index = devices.firstIndex(where: { $0.address == address }) {
                devices[index].lastConnectedAt = Date()
                try? database.updateLastConnected(address: address, date: Date())
            }
        }
    }

    @discardableResult
    func remember(peer: BluetoothPeer, groupID: UUID? = nil) -> DeviceRecord? {
        do {
            let selectedGroup = groupID ?? devices.first(where: { $0.address == peer.address })?.groupID
                ?? defaultStorageGroupID
            let record = try database.addDevice(
                name: peer.name,
                address: peer.address,
                groupID: selectedGroup
            )
            devices = try database.loadDevices()
            return devices.first(where: { $0.address == record.address }) ?? record
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func addManualDevice(name: String, address: String, favorite: Bool, notes: String) {
        do {
            let record = try database.addDevice(
                name: name,
                address: address,
                groupID: defaultStorageGroupID
            )
            if favorite {
                try database.setFavorite(address: record.address, isFavorite: true)
            }
            var updated = record
            updated.isFavorite = favorite
            updated.notes = notes
            try database.saveDevice(updated)
            devices = try database.loadDevices()
            if favorite {
                FavoriteActivityStore.markBluetooth(address: record.address)
            }
            selectedDeviceAddress = record.address
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func updateDevice(_ device: DeviceRecord) {
        let wasFavorite = devices.first(where: {
            $0.address == device.address
        })?.isFavorite
        do {
            try database.saveDevice(device)
            devices = try database.loadDevices()
            if let wasFavorite, wasFavorite != device.isFavorite {
                if device.isFavorite {
                    FavoriteActivityStore.markBluetooth(address: device.address)
                } else {
                    FavoriteActivityStore.clearBluetooth(address: device.address)
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteDevice(address: String) {
        do {
            try database.deleteDevice(address: address)
            FavoriteActivityStore.clearBluetooth(address: address)
            devices = try database.loadDevices()
            if selectedDeviceAddress == address {
                selectedDeviceAddress = nil
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func toggleFavorite(address: String) {
        guard let index = devices.firstIndex(where: { $0.address == address }) else { return }
        let willFavorite = !devices[index].isFavorite
        do {
            try database.setFavorite(address: address, isFavorite: willFavorite)
            devices = try database.loadDevices()
            if willFavorite {
                FavoriteActivityStore.markBluetooth(address: address)
            } else {
                FavoriteActivityStore.clearBluetooth(address: address)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func moveDevice(address: String, toGroup groupID: UUID?, before targetAddress: String?) {
        do {
            try database.moveDevice(
                address: address,
                toGroup: groupID,
                before: targetAddress
            )
            devices = try database.loadDevices()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func addGroup(name: String) {
        do {
            _ = try database.addGroup(name: name)
            groups = try database.loadGroups()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func renameGroup(id: UUID, name: String) {
        do {
            try database.renameGroup(id: id, name: name)
            groups = try database.loadGroups()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteGroup(id: UUID) {
        do {
            try database.deleteGroup(id: id)
            groups = try database.loadGroups()
            devices = try database.loadDevices()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setGroupExpanded(id: UUID, isExpanded: Bool) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[index].isExpanded = isExpanded
        try? database.setGroupExpanded(id: id, isExpanded: isExpanded)
    }

    func devices(in groupID: UUID?) -> [DeviceRecord] {
        devices
            .filter { $0.groupID == groupID }
            .sorted {
                if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
    }

    var favoriteDevices: [DeviceRecord] {
        devices.filter(\.isFavorite)
    }

    func pickLogFolder(startingAt currentFolder: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.title = "选择日志保存文件夹"
        panel.prompt = "选择"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = currentFolder
        return panel.runModal() == .OK ? panel.url : nil
    }

    func applyLogFolder(_ url: URL) throws {
        if url.standardizedFileURL == defaultLogFolderURL.standardizedFileURL {
            resetLogFolderToDefault()
            try restartActiveLoggingIfNeeded()
            return
        }
        // Keep the original URL returned by NSOpenPanel or resolved from the
        // security-scoped bookmark. Replacing it with a normalized URL can
        // discard the temporary security scope needed by FileHandle.
        let folderURL = url
        let scopedAccess = folderURL.startAccessingSecurityScopedResource()
        defer {
            if scopedAccess {
                folderURL.stopAccessingSecurityScopedResource()
            }
        }
        try FileManager.default.createDirectory(
            at: folderURL,
            withIntermediateDirectories: true
        )
        guard FileManager.default.isWritableFile(atPath: folderURL.path) else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [
                NSFilePathErrorKey: folderURL.path
            ])
        }
        try logFolderStore.save(folderURL)
        logFolderURL = folderURL
        try restartActiveLoggingIfNeeded()
    }

    func resetLogFolderToDefault() {
        try? FileManager.default.createDirectory(
            at: defaultLogFolderURL,
            withIntermediateDirectories: true
        )
        logFolderStore.clear()
        logFolderURL = defaultLogFolderURL
    }

    private func restartActiveLoggingIfNeeded() throws {
        guard let session = activeSession, session.logger.isLogging else {
            return
        }
        let identity = session.currentLogIdentity()
        session.logger.stop()
        guard session.logger.start(
            deviceName: identity.name,
            deviceAddress: identity.address,
            folder: logFolderURL
        ) != nil else {
            throw CocoaError(.fileWriteUnknown, userInfo: [
                NSLocalizedDescriptionKey: "无法在所选目录创建新的会话日志文件。"
            ])
        }
    }

    func toggleLoggingForActiveSession() {
        guard let session = activeSession else { return }
        if session.logger.isLogging {
            session.logger.stop()
        } else {
            let identity = session.currentLogIdentity()
            _ = session.logger.start(
                deviceName: identity.name,
                deviceAddress: identity.address,
                folder: logFolderURL
            )
        }
    }

    func refreshLogHistory() {
        logHistory = (try? database.loadLogHistory()) ?? []
    }

    func shutdown() {
        cancelAllHostKeyPrompts()
        for tab in tabs {
            tab.disconnect()
            if tab.logger.isLogging {
                tab.logger.stop()
            }
        }
    }
}

extension AppModel {
    var unifiedDeviceGroups: [UnifiedDeviceGroup] {
        var values: [String: UnifiedGroupAccumulator] = [:]

        for group in groups {
            let key = Self.unifiedGroupKey(group.name)
            values[key] = UnifiedGroupAccumulator(
                name: group.name,
                sortOrder: group.sortOrder,
                isExpanded: group.isExpanded,
                bluetoothGroupID: group.id,
                sshGroupID: nil
            )
        }
        for group in sshHostManager.groups {
            let key = Self.unifiedGroupKey(group.name)
            if var existing = values[key] {
                existing.sshGroupID = group.id
                existing.sortOrder = min(existing.sortOrder, group.sortOrder)
                values[key] = existing
            } else {
                values[key] = UnifiedGroupAccumulator(
                    name: group.name,
                    sortOrder: group.sortOrder,
                    isExpanded: group.isExpanded,
                    bluetoothGroupID: nil,
                    sshGroupID: group.id
                )
            }
        }

        return values.map { key, value in
            UnifiedDeviceGroup(
                id: key,
                name: value.name,
                sortOrder: value.sortOrder,
                isExpanded: value.isExpanded,
                bluetoothGroupID: value.bluetoothGroupID,
                sshGroupID: value.sshGroupID
            )
        }
        .sorted {
            if $0.sortOrder != $1.sortOrder {
                return $0.sortOrder < $1.sortOrder
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    func unifiedSidebarItems(in unifiedGroupID: String?) -> [UnifiedSidebarItem] {
        let bluetoothGroupID: UUID?
        let sshGroupID: UUID?

        if let unifiedGroupID {
            guard let group = unifiedDeviceGroups.first(where: { $0.id == unifiedGroupID }) else {
                return []
            }
            bluetoothGroupID = group.bluetoothGroupID
            sshGroupID = group.sshGroupID
        } else {
            bluetoothGroupID = nil
            sshGroupID = nil
        }

        var items = devices
            .filter { $0.groupID == bluetoothGroupID }
            .map(UnifiedSidebarItem.bluetooth)
        items.append(
            contentsOf: sshHostManager.hosts
                .filter { $0.groupID == sshGroupID }
                .map(UnifiedSidebarItem.ssh)
        )
        return UnifiedSidebarOrder.sorted(items)
    }

    /// Moves one unified row and persists numeric ranks into the existing
    /// Bluetooth and SSH sort-order columns. No grouping tables or schema are
    /// changed.
    func moveUnifiedDevice(
        _ itemID: UnifiedDeviceSelection,
        toGroupID targetGroupID: String?,
        before targetID: UnifiedDeviceSelection?
    ) {
        guard itemID != targetID,
              let movedItem = unifiedSidebarItem(for: itemID) else {
            return
        }
        if let targetGroupID,
           !unifiedDeviceGroups.contains(where: { $0.id == targetGroupID }) {
            errorMessage = "分组不存在"
            return
        }

        let sourceGroupID = unifiedGroupID(containing: itemID)
        let destinationItems = unifiedSidebarItems(in: targetGroupID)
            .filter { $0.id != itemID }
        let reorderedDestination = UnifiedSidebarOrder.moving(
            movedItem,
            in: destinationItems,
            before: targetID
        )
        let reorderedSource: [UnifiedSidebarItem]
        if sourceGroupID != targetGroupID {
            reorderedSource = unifiedSidebarItems(in: sourceGroupID)
                .filter { $0.id != itemID }
        } else {
            reorderedSource = []
        }

        do {
            if !reorderedSource.isEmpty {
                try persistUnifiedOrder(reorderedSource, in: sourceGroupID)
            }
            try persistUnifiedOrder(reorderedDestination, in: targetGroupID)
            devices = try database.loadDevices()
            sshHostManager.load()
            errorMessage = nil
        } catch {
            devices = (try? database.loadDevices()) ?? devices
            sshHostManager.load()
            errorMessage = sshHostManager.errorMessage
                ?? Database.describe(error)
        }
    }

    private func unifiedSidebarItem(
        for selection: UnifiedDeviceSelection
    ) -> UnifiedSidebarItem? {
        switch selection {
        case .bluetooth(let address):
            guard let device = devices.first(where: { $0.address == address }) else {
                return nil
            }
            return .bluetooth(device)
        case .ssh(let id):
            guard let host = sshHostManager.host(id: id) else { return nil }
            return .ssh(host)
        }
    }

    private func unifiedGroupID(containing selection: UnifiedDeviceSelection) -> String? {
        switch selection {
        case .bluetooth(let address):
            guard let groupID = devices.first(where: { $0.address == address })?.groupID else {
                return nil
            }
            return unifiedDeviceGroups.first(where: {
                $0.bluetoothGroupID == groupID
            })?.id
        case .ssh(let id):
            guard let groupID = sshHostManager.host(id: id)?.groupID else {
                return nil
            }
            return unifiedDeviceGroups.first(where: {
                $0.sshGroupID == groupID
            })?.id
        }
    }

    private func persistUnifiedOrder(
        _ items: [UnifiedSidebarItem],
        in unifiedGroupID: String?
    ) throws {
        let group = unifiedGroupID.flatMap { id in
            unifiedDeviceGroups.first(where: { $0.id == id })
        }
        guard unifiedGroupID == nil || group != nil else {
            throw UnifiedSidebarOrderError.missingGroup
        }

        var bluetoothGroupID = group?.bluetoothGroupID
        var sshGroupID = group?.sshGroupID

        if items.contains(where: { if case .bluetooth = $0 { return true } else { return false } }),
           let unifiedGroupID,
           bluetoothGroupID == nil {
            guard let created = ensureBluetoothGroup(forUnifiedGroupID: unifiedGroupID) else {
                throw UnifiedSidebarOrderError.bluetoothPersistence
            }
            bluetoothGroupID = created
        }
        if items.contains(where: { if case .ssh = $0 { return true } else { return false } }),
           let unifiedGroupID,
           sshGroupID == nil {
            guard let created = ensureSSHGroup(forUnifiedGroupID: unifiedGroupID) else {
                throw UnifiedSidebarOrderError.sshPersistence
            }
            sshGroupID = created
        }

        var sshUpdates: [(id: UUID, groupID: UUID?, sortOrder: Int)] = []
        for (rank, item) in items.enumerated() {
            switch item {
            case .bluetooth(let original):
                guard var updated = devices.first(where: {
                    $0.address == original.address
                }) else {
                    continue
                }
                updated.groupID = bluetoothGroupID
                updated.sortOrder = rank
                try database.saveDevice(updated)
            case .ssh(let original):
                sshUpdates.append((
                    id: original.id,
                    groupID: sshGroupID,
                    sortOrder: rank
                ))
            }
        }

        if !sshUpdates.isEmpty,
           !sshHostManager.updateUnifiedHostOrder(sshUpdates) {
            throw UnifiedSidebarOrderError.sshPersistence
        }
    }

    @discardableResult
    func addUnifiedGroup(name: String) -> Bool {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            errorMessage = "分组名称不能为空"
            return false
        }
        let key = Self.unifiedGroupKey(normalized)
        guard !unifiedDeviceGroups.contains(where: { $0.id == key }) else {
            errorMessage = "分组“\(normalized)”已经存在"
            return false
        }

        let nextOrder = (unifiedDeviceGroups.map(\.sortOrder).max() ?? -1) + 1
        do {
            let bluetoothGroup = try database.addGroup(
                name: normalized,
                sortOrder: nextOrder
            )
            guard sshHostManager.addGroup(
                name: normalized,
                sortOrder: nextOrder
            ) != nil else {
                try? database.deleteGroup(id: bluetoothGroup.id)
                groups = try database.loadGroups()
                errorMessage = sshHostManager.errorMessage ?? "无法创建 SSH 分组"
                return false
            }
            groups = try database.loadGroups()
            errorMessage = nil
            return true
        } catch {
            errorMessage = Database.describe(error)
            return false
        }
    }

    @discardableResult
    func renameUnifiedGroup(id: String, name: String) -> Bool {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            errorMessage = "分组名称不能为空"
            return false
        }
        guard let group = unifiedDeviceGroups.first(where: { $0.id == id }) else {
            errorMessage = "分组不存在"
            return false
        }
        let newKey = Self.unifiedGroupKey(normalized)
        guard !unifiedDeviceGroups.contains(where: { $0.id == newKey && $0.id != id }) else {
            errorMessage = "分组“\(normalized)”已经存在"
            return false
        }

        do {
            if let bluetoothID = group.bluetoothGroupID {
                try database.renameGroup(id: bluetoothID, name: normalized)
            }
            if let sshID = group.sshGroupID,
               !sshHostManager.renameGroup(id: sshID, name: normalized) {
                if let bluetoothID = group.bluetoothGroupID {
                    try? database.renameGroup(id: bluetoothID, name: group.name)
                }
                groups = try database.loadGroups()
                errorMessage = sshHostManager.errorMessage ?? "无法重命名 SSH 分组"
                return false
            }
            groups = try database.loadGroups()
            errorMessage = nil
            return true
        } catch {
            groups = (try? database.loadGroups()) ?? groups
            errorMessage = Database.describe(error)
            return false
        }
    }

    func deleteUnifiedGroup(id: String) {
        guard let group = unifiedDeviceGroups.first(where: { $0.id == id }) else {
            return
        }
        do {
            if let bluetoothID = group.bluetoothGroupID {
                for device in devices where device.groupID == bluetoothID {
                    try database.moveDevice(
                        address: device.address,
                        toGroup: nil,
                        before: nil
                    )
                }
                try database.deleteGroup(id: bluetoothID)
            }
            if let sshID = group.sshGroupID {
                sshHostManager.deleteGroup(id: sshID)
                if sshHostManager.errorMessage != nil {
                    errorMessage = sshHostManager.errorMessage
                    groups = try database.loadGroups()
                    devices = try database.loadDevices()
                    return
                }
            }
            groups = try database.loadGroups()
            devices = try database.loadDevices()
            errorMessage = nil
        } catch {
            groups = (try? database.loadGroups()) ?? groups
            devices = (try? database.loadDevices()) ?? devices
            errorMessage = Database.describe(error)
        }
    }

    func setUnifiedGroupExpanded(id: String, isExpanded: Bool) {
        guard let group = unifiedDeviceGroups.first(where: { $0.id == id }) else {
            return
        }
        if let bluetoothID = group.bluetoothGroupID {
            setGroupExpanded(id: bluetoothID, isExpanded: isExpanded)
        }
        if let sshID = group.sshGroupID {
            sshHostManager.setGroupExpanded(id: sshID, isExpanded: isExpanded)
        }
    }

    func moveUnifiedGroup(id: String, before targetID: String) {
        guard id != targetID else { return }
        var ordered = unifiedDeviceGroups
        guard let sourceIndex = ordered.firstIndex(where: { $0.id == id }),
              let targetIndex = ordered.firstIndex(where: { $0.id == targetID }) else {
            return
        }
        let moved = ordered.remove(at: sourceIndex)
        let adjustedTarget = sourceIndex < targetIndex ? targetIndex - 1 : targetIndex
        ordered.insert(moved, at: adjustedTarget)

        do {
            for (order, group) in ordered.enumerated() {
                if let bluetoothID = group.bluetoothGroupID {
                    try database.updateGroupSortOrder(id: bluetoothID, sortOrder: order)
                }
            }
            let sshOrders = ordered.enumerated().compactMap { index, group -> (id: UUID, sortOrder: Int)? in
                guard let sshID = group.sshGroupID else { return nil }
                return (sshID, index)
            }
            guard sshHostManager.updateGroupSortOrders(sshOrders) else {
                groups = try database.loadGroups()
                sshHostManager.load()
                errorMessage = sshHostManager.errorMessage ?? "无法保存分组顺序"
                return
            }
            groups = try database.loadGroups()
            errorMessage = nil
        } catch {
            groups = (try? database.loadGroups()) ?? groups
            sshHostManager.load()
            errorMessage = Database.describe(error)
        }
    }

    func moveBluetoothDeviceToUnifiedGroup(
        address: String,
        groupID: String?
    ) {
        moveUnifiedDevice(
            .bluetooth(address),
            toGroupID: groupID,
            before: nil
        )
    }

    func moveSSHHostToUnifiedGroup(
        hostID: UUID,
        groupID: String?
    ) {
        moveUnifiedDevice(
            .ssh(hostID),
            toGroupID: groupID,
            before: nil
        )
    }

    func ensureUnifiedGroupsForSSH() {
        for group in unifiedDeviceGroups where group.sshGroupID == nil {
            _ = sshHostManager.addGroup(name: group.name, sortOrder: group.sortOrder)
        }
    }

    private func ensureBluetoothGroup(forUnifiedGroupID id: String) -> UUID? {
        guard let group = unifiedDeviceGroups.first(where: { $0.id == id }) else {
            errorMessage = "分组不存在"
            return nil
        }
        if let existing = group.bluetoothGroupID {
            return existing
        }
        do {
            let created = try database.addGroup(
                name: group.name,
                sortOrder: group.sortOrder
            )
            groups = try database.loadGroups()
            return created.id
        } catch {
            errorMessage = Database.describe(error)
            return nil
        }
    }

    private func ensureSSHGroup(forUnifiedGroupID id: String) -> UUID? {
        guard let group = unifiedDeviceGroups.first(where: { $0.id == id }) else {
            errorMessage = "分组不存在"
            return nil
        }
        if let existing = group.sshGroupID {
            return existing
        }
        guard let created = sshHostManager.addGroup(
            name: group.name,
            sortOrder: group.sortOrder
        ) else {
            errorMessage = sshHostManager.errorMessage ?? "无法创建 SSH 分组"
            return nil
        }
        return created.id
    }

    private static func unifiedGroupKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

private struct UnifiedGroupAccumulator {
    var name: String
    var sortOrder: Int
    var isExpanded: Bool
    var bluetoothGroupID: UUID?
    var sshGroupID: UUID?
}

private enum UnifiedSidebarOrderError: Error {
    case missingGroup
    case bluetoothPersistence
    case sshPersistence
}
