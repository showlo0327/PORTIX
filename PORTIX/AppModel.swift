import AppKit
import Foundation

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

    let browser: BluetoothBrowser
    let database: Database
    let defaultLogFolderURL: URL
    private let logFolderStore = LogFolderStore()

    var activeSession: TerminalSession? {
        guard let activeTabID else { return nil }
        return tabs.first(where: { $0.id == activeTabID })
    }

    /// Grouping is hidden in the 1.0.1 UI, but existing databases still keep
    /// group identifiers. New devices use the legacy fallback group silently.
    var defaultStorageGroupID: UUID? {
        groups.first(where: { $0.name == "其他设备" })?.id ?? groups.last?.id
    }

    init() {
        let fileManager = FileManager.default
        let support = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        let appFolder = support.appendingPathComponent("PORTIX", isDirectory: true)
        let downloadsFolder = fileManager.urls(
            for: .downloadsDirectory,
            in: .userDomainMask
        ).first ?? fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Downloads", isDirectory: true)
        try? fileManager.createDirectory(at: downloadsFolder, withIntermediateDirectories: true)
        do {
            database = try Database(fileURL: appFolder.appendingPathComponent("portix.sqlite3"))
        } catch {
            fatalError("PORTIX 无法初始化本地数据库：\(error.localizedDescription)")
        }
        defaultLogFolderURL = downloadsFolder
        logFolderURL = logFolderStore.load(defaultURL: downloadsFolder)
        browser = BluetoothBrowser()

        groups = (try? database.loadGroups()) ?? []
        devices = (try? database.loadDevices()) ?? []
        logHistory = (try? database.loadLogHistory()) ?? []
        createInitialTab()
    }

    private func createInitialTab() {
        let session = makeSession(title: "新终端")
        tabs = [session]
        activeTabID = session.id
    }

    private func makeSession(title: String) -> TerminalSession {
        let session = TerminalSession(title: title)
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
        browser.presentSystemDeviceSelector()
        guard let address = browser.lastSystemSelectedAddress,
              let peer = browser.peers.first(where: { $0.address == address }) else {
            return
        }
        if devices.first(where: { $0.address == peer.address }) == nil {
            _ = remember(peer: peer)
        }
        if let index = devices.firstIndex(where: { $0.address == peer.address }),
           !devices[index].isFavorite {
            do {
                try database.setFavorite(address: peer.address, isFavorite: true)
                devices = try database.loadDevices()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        connect(peer: peer)
    }

    func connect(peer: BluetoothPeer) {
        let session = sessionForConnection()
        if devices.first(where: { $0.address == peer.address }) == nil {
            remember(peer: peer)
        }
        selectedDeviceAddress = peer.address
        session.connect(to: peer)
    }

    private func sessionForConnection() -> TerminalSession {
        if let activeSession,
           !activeSession.connectionState.isConnected,
           !activeSession.connectionState.isBusy {
            return activeSession
        }
        let session = makeSession(title: "新终端")
        tabs.append(session)
        activeTabID = session.id
        return session
    }

    func reconnectActive() {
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
            selectedDeviceAddress = record.address
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func updateDevice(_ device: DeviceRecord) {
        do {
            try database.saveDevice(device)
            devices = try database.loadDevices()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteDevice(address: String) {
        do {
            try database.deleteDevice(address: address)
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
        do {
            try database.setFavorite(address: address, isFavorite: !devices[index].isFavorite)
            devices = try database.loadDevices()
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
        let normalized = url.standardizedFileURL
        if normalized == defaultLogFolderURL.standardizedFileURL {
            resetLogFolderToDefault()
            return
        }
        try FileManager.default.createDirectory(
            at: normalized,
            withIntermediateDirectories: true
        )
        logFolderStore.save(normalized)
        logFolderURL = normalized
    }

    func resetLogFolderToDefault() {
        try? FileManager.default.createDirectory(
            at: defaultLogFolderURL,
            withIntermediateDirectories: true
        )
        logFolderStore.clear()
        logFolderURL = defaultLogFolderURL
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
        for tab in tabs {
            tab.disconnect()
            if tab.logger.isLogging {
                tab.logger.stop()
            }
        }
    }
}
