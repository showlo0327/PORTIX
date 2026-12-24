import Combine
import Foundation

@MainActor
final class AppCoordinator: ObservableObject {
    let vaultSession: VaultSession
    @Published private(set) var appModel: AppModel?

    private var didShutdown = false

    init() {
        let fileManager = FileManager.default
        let support = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        let appFolder = support.appendingPathComponent("PORTIX", isDirectory: true)

        let database: Database
        do {
            database = try Database(
                fileURL: appFolder.appendingPathComponent("portix.sqlite3")
            )
        } catch {
            fatalError("PORTIX 无法初始化本地数据库：\(error.localizedDescription)")
        }
        vaultSession = VaultSession(database: database)
    }

    func prepareVault() {
        vaultSession.prepare()
    }

    func handleVaultState(_ state: VaultSessionState) {
        if state == .unlocked {
            initializeBusinessIfUnlocked()
            return
        }
        guard appModel != nil else { return }
        if state == .locked || state == .error {
            appModel?.shutdown()
            appModel = nil
        }
    }

    func initializeBusinessIfUnlocked() {
        guard !didShutdown,
              vaultSession.isUnlocked,
              appModel == nil else {
            return
        }
        // Bluetooth browser, device data and the initial terminal session are
        // created only here, after the vault has been authenticated.
        appModel = AppModel(
            database: vaultSession.database,
            vaultSession: vaultSession
        )
    }

    func shutdown() {
        guard !didShutdown else { return }
        didShutdown = true
        vaultSession.lock()
        appModel?.shutdown()
        appModel = nil
    }
}
