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
    @Published var isLogInspectorPresented = false
    @Published var isLogHistoryPresented = false
    @Published var terminalFindRequestID = 0
    @Published var logFolderURL: URL
    @Published var logFormat: LogFormat = .txt
    @Published private(set) var logHistory: [LogHistoryEntry] = []

    let browser: BluetoothBrowser
    let database: Database
    let defaultLogFolderURL: URL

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
        let logsFolder = appFolder.appendingPathComponent("Logs", isDirectory: true)
        do {
            try fileManager.createDirectory(at: logsFolder, withIntermediateDirectories: true)
            database = try Database(fileURL: appFolder.appendingPathComponent("portix.sqlite3"))
        } catch {
            fatalError("PORTIX 无法初始化本地数据库：\(error.localizedDescription)")
        }
        defaultLogFolderURL = logsFolder
        logFolderURL = logsFolder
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

    func newTab() {
        let session = makeSession(title: "终端 \(tabs.count + 1)")
        tabs.append(session)
        activeTabID = session.id
    }

    func closeTab(_ session: TerminalSession) {
        session.disconnect()
        if session.logger.isLogging {
            session.logger.stop()
        }
        guard let index = tabs.firstIndex(where: { $0.id == session.id }) else { return }
        tabs.remove(at: index)
        if tabs.isEmpty {
            let replacement = makeSession(title: "新终端")
            tabs = [replacement]
            activeTabID = replacement.id
        } else if activeTabID == session.id {
            activeTabID = tabs[min(index, tabs.count - 1)].id
        }
    }

    func selectTab(_ session: TerminalSession) {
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
        guard let peer = selectedPeer(), activeSession != nil else {
            errorMessage = "请先在左侧选择一个蓝牙设备。"
            return
        }
        connect(peer: peer)
    }

    func connect(peer: BluetoothPeer) {
        guard let session = activeSession else { return }
        if devices.first(where: { $0.address == peer.address }) == nil {
            remember(peer: peer)
        }
        selectedDeviceAddress = peer.address
        session.connect(to: peer)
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

    func chooseLogFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择日志保存文件夹"
        panel.prompt = "选择"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = logFolderURL
        if panel.runModal() == .OK, let url = panel.url {
            logFolderURL = url
        }
    }

    func resetLogFolderToDefault() {
        try? FileManager.default.createDirectory(
            at: defaultLogFolderURL,
            withIntermediateDirectories: true
        )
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
                folder: logFolderURL,
                format: logFormat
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
