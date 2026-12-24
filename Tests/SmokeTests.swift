import AppKit
import CryptoKit
import Foundation
import SQLite3
import SwiftUI

@main
struct PORTIXSmokeTests {
    @MainActor
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PORTIXSmoke-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try testVaultCrypto()
        try await testVaultSessionLifecycle(root: root)
        try testVaultMasterPasswordChange(root: root)
        try testVaultCredentialManagement(root: root)
        try testDatabase(root: root)
        try testDatabaseMigrationInfrastructure(root: root)
        try testSSHHostPersistence(root: root)
        try testSSHHostManagement(root: root)
        testSidebarSearchAndOrdering()
        try testSSHHostKeyTrustStore(root: root)
        try testVaultPersistence(root: root)
        try testLogFolderStore(root: root)
        try await testLogger(root: root)
        await testTerminal()
        testRemoteConnectionDraft()
        testTerminalInput()
        testTerminalCanvasInputAndClipboard()
        testTerminalTransportModels()
        testTerminalTheme()
        await testTerminalColorAttributes()
        await testScrollCoordinator()
        print("PORTIX smoke tests passed.")
    }

    private static func testDatabase(root: URL) throws {
        let database = try Database(fileURL: root.appendingPathComponent("test.sqlite3"))
        let schemaVersion = try database.schemaVersion()
        precondition(schemaVersion == 4, "新数据库应连续迁移至 v4")
        let groups = try database.loadGroups()
        precondition(groups.count == 5, "应自动创建五个默认分组")
        let firstGroup = try XCTUnwrap(groups.first)
        try database.updateGroupSortOrder(id: firstGroup.id, sortOrder: 99)
        let reorderedGroups = try database.loadGroups()
        precondition(reorderedGroups.last?.id == firstGroup.id)

        let core = try XCTUnwrap(groups.first(where: { $0.name == "核心交换机" }))
        let other = try XCTUnwrap(groups.first(where: { $0.name == "其他设备" }))
        let device = try database.addDevice(
            name: "WF610Pro 测试",
            address: "aa-bb-cc-dd-ee-ff",
            groupID: core.id
        )
        precondition(device.address == "AA:BB:CC:DD:EE:FF", "地址应规范化为大写")

        try database.setFavorite(address: device.address, isFavorite: true)
        var updated = try XCTUnwrap(database.loadDevices().first)
        updated.notes = "核心机房 Console"
        try database.saveDevice(updated)
        try database.updateLastConnected(address: device.address, date: Date())

        let restored = try XCTUnwrap(database.loadDevices().first)
        precondition(restored.isFavorite)
        precondition(restored.notes == "核心机房 Console")
        precondition(restored.lastConnectedAt != nil)

        let reorderedDevice = try database.addDevice(
            name: "排序测试设备",
            address: "10:20:30:40:50:60",
            groupID: core.id
        )
        try database.moveDevice(
            address: reorderedDevice.address,
            toGroup: core.id,
            before: device.address
        )
        let orderedDevices = try database.loadDevices()
        precondition(
            orderedDevices.map(\.address) == [reorderedDevice.address, device.address],
            "蓝牙设备拖动必须写回既有的 sort_order"
        )
        try database.deleteDevice(address: reorderedDevice.address)

        try database.deleteGroup(id: core.id)
        let moved = try XCTUnwrap(database.loadDevices().first)
        precondition(moved.groupID == other.id, "删除分组后设备应迁移到其他设备")

        let started = Date()
        try database.insertLogHistory(
            path: "/tmp/sample.log",
            deviceAddress: device.address,
            deviceName: device.name,
            startedAt: started
        )
        let history = try database.loadLogHistory()
        precondition(history.count == 1)
        precondition(history.first?.deviceAddress == device.address)
    }

    private static func testDatabaseMigrationInfrastructure(root: URL) throws {
        try testLegacyDatabaseUpgrade(root: root)
        try testVersionOneDatabaseMigratesToVersionFour(root: root)
        try testVersionTwoDatabaseMigratesToVersionFour(root: root)
        try testVersionThreeDatabaseMigratesToVersionFour(root: root)
        try testIncompleteDatabaseIsRejected(root: root)
        try testV2MigrationFailureRollsBack(root: root)
        try testV3MigrationFailureRollsBack(root: root)
        try testV4MigrationFailureRollsBack(root: root)
        try testMigrationFailureRollsBack(root: root)
        try testFutureSchemaVersionIsRejected(root: root)
        try testRepeatedInitializationIsIdempotent(root: root)
    }

    private static func testLegacyDatabaseUpgrade(root: URL) throws {
        let url = root.appendingPathComponent("legacy-v1.sqlite3")
        try createRawDatabase(url: url, sql: legacyV1SchemaWithDataSQL)

        let beforeSchema = try rawSchemaSnapshot(url: url)
        let legacyVersion = try rawScalarInt(url: url, sql: "PRAGMA user_version;")
        precondition(legacyVersion == 0)

        let database = try Database(fileURL: url)
        let migratedVersion = try database.schemaVersion()
        precondition(migratedVersion == 4)

        let groups = try database.loadGroups()
        precondition(
            groups.map(\.name) == ["核心交换机", "接入交换机", "防火墙", "无线设备", "其他设备"],
            "旧库升级后不得重建或重复默认分组"
        )
        let devices = try database.loadDevices()
        precondition(devices.count == 1)
        let device = try XCTUnwrap(devices.first)
        precondition(device.address == "AA:BB:CC:DD:EE:FF")
        precondition(device.name == "旧蓝牙设备")
        precondition(device.notes == "旧备注")
        precondition(device.isFavorite)
        precondition(device.sortOrder == 7)
        let history = try database.loadLogHistory()
        precondition(history.count == 1)
        precondition(history.first?.path == "/tmp/legacy.log")
        precondition(history.first?.deviceName == "旧蓝牙设备")

        let afterSchema = try rawSchemaSnapshot(url: url)
        for entry in beforeSchema {
            precondition(
                afterSchema.contains(entry),
                "旧库升级至 v4 不得重建或修改任何原有表：\(entry)"
            )
        }
    }

    private static func testVersionOneDatabaseMigratesToVersionFour(root: URL) throws {
        let url = root.appendingPathComponent("registered-v1.sqlite3")
        try createRawDatabase(
            url: url,
            sql: legacyV1SchemaWithDataSQL + "\nPRAGMA user_version = 1;"
        )
        let beforeSchema = try rawSchemaSnapshot(url: url)

        let database = try Database(fileURL: url)
        let version = try database.schemaVersion()
        precondition(version == 4)
        let devices = try database.loadDevices()
        let history = try database.loadLogHistory()
        precondition(devices.map(\.name) == ["旧蓝牙设备"])
        precondition(history.map(\.path) == ["/tmp/legacy.log"])

        let afterSchema = try rawSchemaSnapshot(url: url)
        for entry in beforeSchema {
            precondition(afterSchema.contains(entry), "v1 → v4 不得重建原有对象")
        }
        precondition(
            afterSchema.contains(where: { $0.hasPrefix("table|ssh_hosts|") })
        )
        precondition(
            afterSchema.contains(where: { $0.hasPrefix("table|ssh_host_groups|") })
        )
        precondition(
            afterSchema.contains(where: { $0.hasPrefix("index|idx_ssh_hosts_group_sort|") })
        )
        precondition(
            afterSchema.contains(where: { $0.hasPrefix("table|app_vault_metadata|") })
        )
        precondition(
            afterSchema.contains(where: { $0.hasPrefix("table|ssh_credentials|") })
        )
    }

    private static func testVersionTwoDatabaseMigratesToVersionFour(root: URL) throws {
        let url = root.appendingPathComponent("registered-v2.sqlite3")
        try createRawDatabase(url: url, sql: legacyV2SchemaWithDataSQL)
        let beforeRootPage = try rawScalarInt(
            url: url,
            sql: "SELECT rootpage FROM sqlite_master WHERE type = 'table' AND name = 'ssh_hosts';"
        )

        let database = try Database(fileURL: url)
        let version = try database.schemaVersion()
        precondition(version == 4)
        let devices = try database.loadDevices()
        let history = try database.loadLogHistory()
        let hosts = try database.loadSSHHosts()
        precondition(devices.map(\.name) == ["旧蓝牙设备"])
        precondition(history.map(\.path) == ["/tmp/legacy.log"])
        precondition(hosts.map(\.name) == ["旧 SSH 主机"])
        precondition(hosts.first?.isFavorite == false)

        let afterSchema = try rawSchemaSnapshot(url: url)
        let afterRootPage = try rawScalarInt(
            url: url,
            sql: "SELECT rootpage FROM sqlite_master WHERE type = 'table' AND name = 'ssh_hosts';"
        )
        precondition(afterRootPage == beforeRootPage, "v2 → v4 不得重建 ssh_hosts")
        let metadata = try database.loadVaultMetadata()
        precondition(metadata == nil)
        precondition(
            afterSchema.contains(where: { $0.hasPrefix("table|app_vault_metadata|") })
        )
        precondition(
            afterSchema.contains(where: { $0.hasPrefix("table|ssh_credentials|") })
        )
    }

    private static func testVersionThreeDatabaseMigratesToVersionFour(
        root: URL
    ) throws {
        let url = root.appendingPathComponent("registered-v3.sqlite3")
        try createRawDatabase(url: url, sql: legacyV3SchemaWithDataSQL)
        let beforeRootPage = try rawScalarInt(
            url: url,
            sql: "SELECT rootpage FROM sqlite_master WHERE type = 'table' AND name = 'ssh_hosts';"
        )

        let database = try Database(fileURL: url)
        let version = try database.schemaVersion()
        precondition(version == 4)
        let hosts = try database.loadSSHHosts()
        let host = try XCTUnwrap(hosts.first)
        precondition(host.id == UUID(uuidString: "77777777-7777-7777-7777-777777777777"))
        precondition(host.name == "旧 SSH 主机")
        precondition(host.host == "legacy.example.com")
        precondition(host.isFavorite == false, "旧主机收藏必须默认为 false")

        let metadata = try XCTUnwrap(database.loadVaultMetadata())
        precondition(metadata.salt == Data(repeating: 0, count: 32))
        precondition(metadata.wrappedKeyCiphertext == Data(repeating: 0, count: 32))
        let credential = try XCTUnwrap(
            database.loadSSHCredential(
                sshHostID: UUID(uuidString: "77777777-7777-7777-7777-777777777777")!
            )
        )
        precondition(credential.id == UUID(uuidString: "99999999-9999-9999-9999-999999999999"))
        precondition(credential.nonce == Data(repeating: 0, count: 12))
        precondition(credential.ciphertext == Data(repeating: 0x5A, count: 6))
        precondition(credential.tag == Data(repeating: 0, count: 16))

        let afterRootPage = try rawScalarInt(
            url: url,
            sql: "SELECT rootpage FROM sqlite_master WHERE type = 'table' AND name = 'ssh_hosts';"
        )
        precondition(afterRootPage == beforeRootPage, "v4 不得重建 ssh_hosts")
    }

    private static func testIncompleteDatabaseIsRejected(root: URL) throws {
        let missingColumnURL = root.appendingPathComponent("incomplete-column.sqlite3")
        let missingColumnSQL = """
        CREATE TABLE device_groups (
            id TEXT PRIMARY KEY NOT NULL,
            name TEXT NOT NULL UNIQUE,
            sort_order INTEGER NOT NULL DEFAULT 0,
            is_expanded INTEGER NOT NULL DEFAULT 1
        );
        CREATE TABLE devices (
            address TEXT PRIMARY KEY NOT NULL,
            name TEXT NOT NULL,
            group_id TEXT,
            is_favorite INTEGER NOT NULL DEFAULT 0,
            last_connected_at REAL,
            sort_order INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL
        );
        CREATE TABLE log_history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            path TEXT NOT NULL UNIQUE,
            device_address TEXT NOT NULL,
            device_name TEXT NOT NULL,
            started_at REAL NOT NULL
        );
        INSERT INTO device_groups VALUES('saved-group', '已有分组', 0, 1);
        """
        try createRawDatabase(url: missingColumnURL, sql: missingColumnSQL)
        try assertDatabaseRejectedWithoutChanges(url: missingColumnURL)

        let missingConstraintURL = root.appendingPathComponent("incomplete-constraint.sqlite3")
        let missingConstraintSQL = legacyV1SchemaSQL
            .replacingOccurrences(
                of: "group_id TEXT REFERENCES device_groups(id) ON DELETE SET NULL",
                with: "group_id TEXT"
            )
            .replacingOccurrences(
                of: """
                CREATE INDEX idx_devices_group_sort
                    ON devices(group_id, sort_order);
                """,
                with: ""
            )
        try createRawDatabase(
            url: missingConstraintURL,
            sql: missingConstraintSQL + "\nINSERT INTO device_groups VALUES('saved-group', '已有分组', 0, 1);"
        )
        try assertDatabaseRejectedWithoutChanges(url: missingConstraintURL)
    }

    private static func assertDatabaseRejectedWithoutChanges(url: URL) throws {
        let beforeSchema = try rawSchemaSnapshot(url: url)
        do {
            _ = try Database(fileURL: url)
            preconditionFailure("不完整数据库不应初始化成功")
        } catch let error as DatabaseError {
            guard case .invalidSchema = error else {
                preconditionFailure("应以 invalidSchema 拒绝不完整数据库，实际为：\(error)")
            }
        }
        let version = try rawScalarInt(url: url, sql: "PRAGMA user_version;")
        let afterSchema = try rawSchemaSnapshot(url: url)
        let groupCount = try rawScalarInt(
            url: url,
            sql: "SELECT COUNT(*) FROM device_groups;"
        )
        precondition(version == 0)
        precondition(afterSchema == beforeSchema)
        precondition(groupCount == 1)
    }

    private static func testV2MigrationFailureRollsBack(root: URL) throws {
        let url = root.appendingPathComponent("v2-rollback.sqlite3")
        try createRawDatabase(url: url, sql: legacyV1SchemaWithDataSQL)
        let beforeSchema = try rawSchemaSnapshot(url: url)
        let failingMigration = DatabaseMigration(
            name: "intentional_v2_failure",
            fromVersion: 1,
            toVersion: 2
        ) { handle in
            try Database.createSSHSchema(on: handle)
            throw IntentionalMigrationError()
        }

        do {
            _ = try Database(fileURL: url, migrations: [failingMigration])
            preconditionFailure("故意失败的 v2 迁移不应提交")
        } catch let error as DatabaseError {
            guard case .migration(1, 2, let reason, nil) = error else {
                preconditionFailure("应返回 v1 → v2 迁移错误，实际为：\(error)")
            }
            precondition(reason.contains("intentional migration failure"))
        }

        let versionAfterFailure = try rawScalarInt(
            url: url,
            sql: "PRAGMA user_version;"
        )
        precondition(versionAfterFailure == 1, "v2 迁移失败后必须保留 v1")
        let schemaAfterFailure = try rawSchemaSnapshot(url: url)
        precondition(schemaAfterFailure == beforeSchema)
        let sshObjectCount = try rawScalarInt(
            url: url,
            sql: """
            SELECT COUNT(*) FROM sqlite_master
            WHERE name IN ('ssh_hosts', 'ssh_host_groups', 'idx_ssh_hosts_group_sort');
            """
        )
        precondition(sshObjectCount == 0, "v2 失败后不得残留 SSH 表或索引")
        let deviceCountAfterFailure = try rawScalarInt(
            url: url,
            sql: "SELECT COUNT(*) FROM devices;"
        )
        precondition(deviceCountAfterFailure == 1)
        let historyCountAfterFailure = try rawScalarInt(
            url: url,
            sql: "SELECT COUNT(*) FROM log_history;"
        )
        precondition(historyCountAfterFailure == 1)

        let migrated = try Database(fileURL: url)
        let migratedVersion = try migrated.schemaVersion()
        precondition(migratedVersion == 4)
        let migratedDevices = try migrated.loadDevices()
        precondition(migratedDevices.count == 1)
    }

    private static func testV3MigrationFailureRollsBack(root: URL) throws {
        let url = root.appendingPathComponent("v3-rollback.sqlite3")
        try createRawDatabase(url: url, sql: legacyV2SchemaWithDataSQL)
        let beforeSchema = try rawSchemaSnapshot(url: url)
        let failingMigration = DatabaseMigration(
            name: "intentional_v3_failure",
            fromVersion: 2,
            toVersion: 3
        ) { handle in
            try Database.createVaultSchema(on: handle)
            throw IntentionalMigrationError()
        }

        do {
            _ = try Database(fileURL: url, migrations: [failingMigration])
            preconditionFailure("故意失败的 v3 迁移不应提交")
        } catch let error as DatabaseError {
            guard case .migration(2, 3, let reason, nil) = error else {
                preconditionFailure("应返回 v2 → v3 迁移错误，实际为：\(error)")
            }
            precondition(reason.contains("intentional migration failure"))
        }

        let versionAfterFailure = try rawScalarInt(
            url: url,
            sql: "PRAGMA user_version;"
        )
        precondition(versionAfterFailure == 2, "v3 迁移失败后必须保留 v2")
        let schemaAfterFailure = try rawSchemaSnapshot(url: url)
        precondition(schemaAfterFailure == beforeSchema)
        let vaultObjectCount = try rawScalarInt(
            url: url,
            sql: """
            SELECT COUNT(*) FROM sqlite_master
            WHERE name IN ('app_vault_metadata', 'ssh_credentials');
            """
        )
        precondition(vaultObjectCount == 0, "v3 失败后不得残留密码库表")
        let deviceCount = try rawScalarInt(
            url: url,
            sql: "SELECT COUNT(*) FROM devices;"
        )
        let historyCount = try rawScalarInt(
            url: url,
            sql: "SELECT COUNT(*) FROM log_history;"
        )
        let hostCount = try rawScalarInt(
            url: url,
            sql: "SELECT COUNT(*) FROM ssh_hosts;"
        )
        precondition(deviceCount == 1)
        precondition(historyCount == 1)
        precondition(hostCount == 1)

        let migrated = try Database(fileURL: url)
        let migratedVersion = try migrated.schemaVersion()
        precondition(migratedVersion == 4)
        let migratedDevices = try migrated.loadDevices()
        let migratedHosts = try migrated.loadSSHHosts()
        precondition(migratedDevices.count == 1)
        precondition(migratedHosts.count == 1)
    }

    private static func testV4MigrationFailureRollsBack(root: URL) throws {
        let url = root.appendingPathComponent("v4-rollback.sqlite3")
        try createRawDatabase(url: url, sql: legacyV3SchemaWithDataSQL)
        let beforeSchema = try rawSchemaSnapshot(url: url)
        let failingMigration = DatabaseMigration(
            name: "intentional_v4_failure",
            fromVersion: 3,
            toVersion: 4
        ) { handle in
            try Database.addSSHHostFavoriteColumn(on: handle)
            throw IntentionalMigrationError()
        }

        do {
            _ = try Database(fileURL: url, migrations: [failingMigration])
            preconditionFailure("故意失败的 v4 迁移不应提交")
        } catch let error as DatabaseError {
            guard case .migration(3, 4, let reason, nil) = error else {
                preconditionFailure("应返回 v3 → v4 迁移错误，实际为：\(error)")
            }
            precondition(reason.contains("intentional migration failure"))
        }

        let versionAfterFailure = try rawScalarInt(
            url: url,
            sql: "PRAGMA user_version;"
        )
        precondition(versionAfterFailure == 3, "v4 迁移失败后必须保留 v3")
        let schemaAfterFailure = try rawSchemaSnapshot(url: url)
        precondition(schemaAfterFailure == beforeSchema, "v4 失败后必须移除新增列")

        let hostID = UUID(uuidString: "77777777-7777-7777-7777-777777777777")!
        let credentialCount = try rawScalarInt(
            url: url,
            sql: "SELECT COUNT(*) FROM ssh_credentials;"
        )
        let deviceCount = try rawScalarInt(
            url: url,
            sql: "SELECT COUNT(*) FROM devices;"
        )
        let historyCount = try rawScalarInt(
            url: url,
            sql: "SELECT COUNT(*) FROM log_history;"
        )
        precondition(credentialCount == 1)
        precondition(deviceCount == 1)
        precondition(historyCount == 1)

        let migrated = try Database(fileURL: url)
        let migratedVersion = try migrated.schemaVersion()
        let host = try XCTUnwrap(migrated.loadSSHHost(id: hostID))
        let credential = try XCTUnwrap(migrated.loadSSHCredential(sshHostID: hostID))
        precondition(migratedVersion == 4)
        precondition(host.isFavorite == false)
        precondition(credential.id == UUID(uuidString: "99999999-9999-9999-9999-999999999999"))
    }

    private static func testMigrationFailureRollsBack(root: URL) throws {
        let url = root.appendingPathComponent("rollback.sqlite3")
        let database = try Database(fileURL: url)
        _ = try database.addDevice(
            name: "回滚保护设备",
            address: "11:22:33:44:55:66",
            groupID: try XCTUnwrap(database.loadGroups().last?.id)
        )
        let beforeSchema = try rawSchemaSnapshot(url: url)
        let failingMigration = DatabaseMigration(
            name: "intentional_failure",
            fromVersion: 4,
            toVersion: 5
        ) { handle in
            try database.executeSQL(
                "CREATE TABLE migration_probe(id INTEGER PRIMARY KEY, value TEXT NOT NULL);",
                on: handle
            )
            try database.executeSQL(
                "INSERT INTO migration_probe(value) VALUES('must roll back');",
                on: handle
            )
            throw IntentionalMigrationError()
        }

        do {
            try DatabaseMigrator(database: database).apply(failingMigration)
            preconditionFailure("故意失败的迁移不应提交")
        } catch let error as DatabaseError {
            guard case .migration(
                let fromVersion,
                let toVersion,
                let reason,
                let rollbackFailure
            ) = error else {
                preconditionFailure("迁移失败应返回 DatabaseError.migration，实际为：\(error)")
            }
            precondition(fromVersion == 4)
            precondition(toVersion == 5)
            precondition(reason.contains("intentional migration failure"))
            precondition(rollbackFailure == nil, "正常回滚不应报告回滚失败")
        }

        let versionAfterRollback = try database.schemaVersion()
        let schemaAfterRollback = try rawSchemaSnapshot(url: url)
        let devicesAfterRollback = try database.loadDevices()
        precondition(versionAfterRollback == 4)
        precondition(schemaAfterRollback == beforeSchema)
        precondition(devicesAfterRollback.map(\.name) == ["回滚保护设备"])
        // The same connection remains usable after rollback.
        _ = try database.addDevice(
            name: "回滚后仍可写",
            address: "66:55:44:33:22:11",
            groupID: try XCTUnwrap(database.loadGroups().last?.id)
        )
        let devicesAfterWrite = try database.loadDevices()
        precondition(devicesAfterWrite.count == 2)
    }

    private static func testFutureSchemaVersionIsRejected(root: URL) throws {
        let url = root.appendingPathComponent("future-schema.sqlite3")
        try createRawDatabase(
            url: url,
            sql: legacyV3SchemaWithDataSQL + "\nPRAGMA user_version = 5;"
        )
        let beforeSchema = try rawSchemaSnapshot(url: url)
        do {
            _ = try Database(fileURL: url)
            preconditionFailure("高于 v4 的数据库必须被拒绝")
        } catch let error as DatabaseError {
            guard case .unsupportedSchemaVersion(current: 5, supported: 4) = error else {
                preconditionFailure("应返回版本过高错误，实际为：\(error)")
            }
        }
        let version = try rawScalarInt(url: url, sql: "PRAGMA user_version;")
        let afterSchema = try rawSchemaSnapshot(url: url)
        precondition(version == 5)
        precondition(afterSchema == beforeSchema)
    }

    private static func testRepeatedInitializationIsIdempotent(root: URL) throws {
        let url = root.appendingPathComponent("repeat-init.sqlite3")
        do {
            let first = try Database(fileURL: url)
            _ = try first.addDevice(
                name: "重复初始化保留设备",
                address: "12:34:56:78:9A:BC",
                groupID: try XCTUnwrap(first.loadGroups().last?.id)
            )
            _ = try first.addSSHHostGroup(name: "重复初始化 SSH 分组")
            _ = try first.addSSHHost(
                name: "重复初始化 SSH 主机",
                host: "repeat.example.com",
                username: "ops"
            )
            let firstVersion = try first.schemaVersion()
            precondition(firstVersion == 4)
        }

        let second = try Database(fileURL: url)
        let secondVersion = try second.schemaVersion()
        let secondGroups = try second.loadGroups()
        let secondDevices = try second.loadDevices()
        let secondHistory = try second.loadLogHistory()
        let secondSSHHostGroups = try second.loadSSHHostGroups()
        let secondSSHHosts = try second.loadSSHHosts()
        precondition(secondVersion == 4)
        precondition(secondGroups.count == 5)
        precondition(secondDevices.map(\.name) == ["重复初始化保留设备"])
        precondition(secondHistory.isEmpty)
        precondition(secondSSHHostGroups.map(\.name) == ["重复初始化 SSH 分组"])
        precondition(secondSSHHosts.map(\.name) == ["重复初始化 SSH 主机"])
    }

    private struct IntentionalMigrationError: LocalizedError {
        var errorDescription: String? {
            "intentional migration failure"
        }
    }

    private static func testSSHHostPersistence(root: URL) throws {
        let url = root.appendingPathComponent("ssh-hosts.sqlite3")
        let database = try Database(fileURL: url)
        let initialVersion = try database.schemaVersion()
        precondition(initialVersion == 4)
        let initialGroups = try database.loadSSHHostGroups()
        let initialHosts = try database.loadSSHHosts()
        precondition(initialGroups.isEmpty)
        precondition(initialHosts.isEmpty)

        do {
            _ = try database.addSSHHostGroup(name: " \n")
            preconditionFailure("空 SSH 分组名称必须被拒绝")
        } catch let error as DatabaseError {
            guard case .validation = error else {
                preconditionFailure("SSH 分组名称校验应返回 validation，实际为：\(error)")
            }
        }

        let group = try database.addSSHHostGroup(
            name: "核心 SSH",
            sortOrder: 3,
            isExpanded: true
        )
        precondition(group.name == "核心 SSH")
        precondition(group.sortOrder == 3)
        precondition(group.isExpanded)
        try database.renameSSHHostGroup(id: group.id, name: "机房 SSH")
        try database.updateSSHHostGroupSortOrder(id: group.id, sortOrder: 1)
        try database.setSSHHostGroupExpanded(id: group.id, isExpanded: false)

        let savedGroups = try database.loadSSHHostGroups()
        let savedGroup = try XCTUnwrap(savedGroups.first)
        precondition(savedGroup.id == group.id)
        precondition(savedGroup.name == "机房 SSH")
        precondition(savedGroup.sortOrder == 1)
        precondition(!savedGroup.isExpanded)
        precondition(datesMatch(savedGroup.createdAt, group.createdAt))
        precondition(savedGroup.updatedAt.timeIntervalSince(group.updatedAt) > -0.000_001)

        let secondaryGroup = try database.addSSHHostGroup(name: "分支 SSH")
        do {
            _ = try database.addSSHHostGroup(name: "分支 SSH")
            preconditionFailure("SSH 分组名称必须唯一")
        } catch let error as DatabaseError {
            guard case .execute = error else {
                preconditionFailure("重复分组应由 SQLite 唯一约束拒绝，实际为：\(error)")
            }
        }

        let domainHost = try database.addSSHHost(
            name: "核心管理",
            host: "Core.Example.COM",
            port: 22,
            username: "ops",
            groupID: group.id,
            notes: "主管理入口",
            sortOrder: 2,
            isEnabled: true
        )
        let sameAddressPrimary = try database.addSSHHost(
            name: "实验机日常",
            host: "192.0.2.10",
            port: 22,
            username: "admin"
        )
        let sameAddressSecondary = try database.addSSHHost(
            name: "实验机备用端口",
            host: "192.0.2.10",
            port: 2_222,
            username: "backup"
        )
        let ipv6Host = try database.addSSHHost(
            name: "IPv6 设备",
            host: "2001:db8::10",
            port: 22,
            username: "netops",
            groupID: secondaryGroup.id,
            isFavorite: true
        )

        let allHosts = try database.loadSSHHosts()
        precondition(allHosts.count == 4)
        precondition(Set(allHosts.map(\.id)).count == 4)
        precondition(allHosts.filter { $0.host == "192.0.2.10" }.count == 2)
        precondition(ipv6Host.host == "2001:db8::10")
        precondition(ipv6Host.isFavorite)
        precondition(allHosts.first(where: { $0.id == ipv6Host.id })?.isFavorite == true)
        let loadedDomain = try XCTUnwrap(database.loadSSHHost(id: domainHost.id))
        precondition(loadedDomain.id == domainHost.id)
        precondition(loadedDomain.name == domainHost.name)
        precondition(loadedDomain.host == domainHost.host)
        precondition(loadedDomain.port == domainHost.port)
        precondition(loadedDomain.username == domainHost.username)
        precondition(loadedDomain.groupID == domainHost.groupID)
        precondition(loadedDomain.notes == domainHost.notes)
        precondition(loadedDomain.sortOrder == domainHost.sortOrder)
        precondition(loadedDomain.isFavorite == false)
        precondition(loadedDomain.isEnabled == domainHost.isEnabled)
        precondition(datesMatch(loadedDomain.createdAt, domainHost.createdAt))
        precondition(datesMatch(loadedDomain.updatedAt, domainHost.updatedAt))

        try database.setSSHHostFavorite(id: domainHost.id, isFavorite: true)
        var editedDomain = try XCTUnwrap(database.loadSSHHost(id: domainHost.id))
        precondition(editedDomain.isFavorite)
        editedDomain.name = "核心管理（修改）"
        editedDomain.host = "core-new.example.com"
        editedDomain.port = 2_200
        editedDomain.username = "netops"
        editedDomain.notes = "修改后的备注"
        editedDomain.sortOrder = 7
        editedDomain.isEnabled = false
        try database.updateSSHHost(editedDomain)

        let updatedDomain = try XCTUnwrap(database.loadSSHHost(id: domainHost.id))
        precondition(updatedDomain.name == "核心管理（修改）")
        precondition(updatedDomain.host == "core-new.example.com")
        precondition(updatedDomain.port == 2_200)
        precondition(updatedDomain.username == "netops")
        precondition(updatedDomain.notes == "修改后的备注")
        precondition(updatedDomain.sortOrder == 7)
        precondition(updatedDomain.isFavorite, "更新其他字段不得重置收藏状态")
        precondition(!updatedDomain.isEnabled)
        precondition(datesMatch(updatedDomain.createdAt, domainHost.createdAt))
        precondition(
            updatedDomain.updatedAt.timeIntervalSince(domainHost.updatedAt) > -0.000_001
        )
        try database.setSSHHostFavorite(id: domainHost.id, isFavorite: false)
        let unfavoritedDomain = try XCTUnwrap(database.loadSSHHost(id: domainHost.id))
        precondition(unfavoritedDomain.isFavorite == false)

        try database.updateSSHHostGroup(
            id: sameAddressPrimary.id,
            groupID: secondaryGroup.id
        )
        try database.updateSSHHostSortOrder(id: sameAddressPrimary.id, sortOrder: 12)
        try database.setSSHHostEnabled(id: sameAddressPrimary.id, isEnabled: false)
        let connectedAt = Date(timeIntervalSince1970: 1_700_000_000.125)
        try database.updateSSHHostLastConnected(
            id: sameAddressPrimary.id,
            date: connectedAt
        )
        var primary = try XCTUnwrap(database.loadSSHHost(id: sameAddressPrimary.id))
        precondition(primary.groupID == secondaryGroup.id)
        precondition(primary.sortOrder == 12)
        precondition(!primary.isEnabled)
        precondition(
            primary.lastConnectedAt.map { datesMatch($0, connectedAt) } == true
        )
        let primaryCreatedAt = primary.createdAt
        try database.setSSHHostFavorite(id: primary.id, isFavorite: true)
        primary = try XCTUnwrap(database.loadSSHHost(id: primary.id))
        precondition(primary.isFavorite)
        precondition(primary.id == sameAddressPrimary.id)
        precondition(datesMatch(primary.createdAt, primaryCreatedAt))
        precondition(
            primary.lastConnectedAt.map { datesMatch($0, connectedAt) } == true,
            "更新收藏不得修改最近连接时间"
        )
        try database.setSSHHostFavorite(id: primary.id, isFavorite: false)
        primary = try XCTUnwrap(database.loadSSHHost(id: primary.id))
        precondition(primary.isFavorite == false)
        precondition(
            primary.lastConnectedAt.map { datesMatch($0, connectedAt) } == true
        )

        try database.updateSSHHostLastConnected(id: primary.id, date: nil)
        primary = try XCTUnwrap(database.loadSSHHost(id: primary.id))
        precondition(primary.lastConnectedAt == nil)

        try database.setSSHHostEnabled(id: primary.id, isEnabled: true)
        primary = try XCTUnwrap(database.loadSSHHost(id: primary.id))
        precondition(primary.isEnabled)

        try database.deleteSSHHostGroup(id: secondaryGroup.id)
        primary = try XCTUnwrap(database.loadSSHHost(id: primary.id))
        let ipv6AfterGroupDelete = try XCTUnwrap(database.loadSSHHost(id: ipv6Host.id))
        precondition(primary.groupID == nil, "删除 SSH 分组后主机应保留且分组置空")
        precondition(ipv6AfterGroupDelete.groupID == nil)

        try database.deleteSSHHost(id: sameAddressSecondary.id)
        let deletedHost = try database.loadSSHHost(id: sameAddressSecondary.id)
        precondition(deletedHost == nil)
        let hostsAfterDelete = try database.loadSSHHosts()
        precondition(hostsAfterDelete.count == 3)

        try database.deleteSSHHostGroup(id: group.id)
        let domainAfterGroupDelete = try XCTUnwrap(
            database.loadSSHHost(id: domainHost.id)
        )
        precondition(domainAfterGroupDelete.groupID == nil)
        let groupsAfterDelete = try database.loadSSHHostGroups()
        precondition(groupsAfterDelete.isEmpty)

        for invalidPort in [0, 65_536] {
            do {
                _ = try database.addSSHHost(
                    name: "非法端口",
                    host: "invalid-port.example.com",
                    port: invalidPort,
                    username: "ops"
                )
                preconditionFailure("端口 \(invalidPort) 必须被拒绝")
            } catch let error as DatabaseError {
                guard case .validation = error else {
                    preconditionFailure("端口校验应返回 validation，实际为：\(error)")
                }
            }
        }

        for invalidHost in ["", " \n\t"] {
            do {
                _ = try database.addSSHHost(
                    name: "空地址",
                    host: invalidHost,
                    username: "ops"
                )
                preconditionFailure("空 host 必须被拒绝")
            } catch let error as DatabaseError {
                guard case .validation = error else {
                    preconditionFailure("host 校验应返回 validation，实际为：\(error)")
                }
            }
        }

        for invalidUsername in ["", "  "] {
            do {
                _ = try database.addSSHHost(
                    name: "空用户名",
                    host: "empty-user.example.com",
                    username: invalidUsername
                )
                preconditionFailure("空 username 必须被拒绝")
            } catch let error as DatabaseError {
                guard case .validation = error else {
                    preconditionFailure("username 校验应返回 validation，实际为：\(error)")
                }
            }
        }

        do {
            _ = try database.addSSHHost(
                name: " ",
                host: "empty-name.example.com",
                username: "ops"
            )
            preconditionFailure("空 SSH 主机名称必须被拒绝")
        } catch let error as DatabaseError {
            guard case .validation = error else {
                preconditionFailure("名称校验应返回 validation，实际为：\(error)")
            }
        }

        try assertRawSQLiteRejected(
            url: url,
            sql: """
            INSERT INTO ssh_hosts(
                id, name, host, port, username, created_at, updated_at
            ) VALUES(
                'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
                'raw-port-0', '192.0.2.20', 0, 'ops', 0, 0
            );
            """
        )
        try assertRawSQLiteRejected(
            url: url,
            sql: """
            INSERT INTO ssh_hosts(
                id, name, host, port, username, created_at, updated_at
            ) VALUES(
                'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
                'raw-port-65536', '192.0.2.20', 65536, 'ops', 0, 0
            );
            """
        )
        try assertRawSQLiteRejected(
            url: url,
            sql: """
            INSERT INTO ssh_hosts(
                id, name, host, port, username, is_enabled, created_at, updated_at
            ) VALUES(
                'cccccccc-cccc-cccc-cccc-cccccccccccc',
                'raw-enabled', '192.0.2.20', 22, 'ops', 2, 0, 0
            );
            """
        )
    }

    @MainActor
    private static func testSSHHostManagement(root: URL) throws {
        let url = root.appendingPathComponent("ssh-host-management.sqlite3")
        let database = try Database(fileURL: url)
        let session = VaultSession(database: database)
        session.prepare()
        let masterPassword = "SSH-management-master!"
        precondition(session.createVault(
            masterPassword: masterPassword,
            confirmation: masterPassword
        ))
        let manager = SSHHostManagementModel(
            database: database,
            vaultSession: session
        )
        manager.load()
        precondition(manager.loadState == .loaded)
        precondition(manager.hosts.isEmpty)
        precondition(manager.groups.isEmpty)

        var invalidDraft = SSHHostFormDraft()
        precondition(invalidDraft.validationError != nil)
        invalidDraft.name = "invalid"
        invalidDraft.host = "switch.example.com"
        invalidDraft.portText = "0"
        invalidDraft.username = "ops"
        precondition(invalidDraft.validationError?.contains("65535") == true)
        invalidDraft.portText = "65536"
        precondition(invalidDraft.validationError != nil)
        invalidDraft.portText = "22"
        invalidDraft.username = "  "
        precondition(invalidDraft.validationError != nil)

        let coreGroup = try XCTUnwrap(manager.addGroup(name: "核心网络"))
        let branchGroup = try XCTUnwrap(manager.addGroup(name: "分支机构"))
        precondition(Set(manager.groups.map(\.name)) == ["核心网络", "分支机构"])
        precondition(manager.updateGroupSortOrders([
            (id: branchGroup.id, sortOrder: 0),
            (id: coreGroup.id, sortOrder: 1)
        ]))
        let reorderedManager = SSHHostManagementModel(
            database: database,
            vaultSession: session
        )
        reorderedManager.load()
        precondition(
            reorderedManager.groups.map(\.id) == [branchGroup.id, coreGroup.id],
            "SSH 分组拖动顺序必须持久化"
        )
        let duplicateGroup = manager.addGroup(name: "核心网络")
        precondition(duplicateGroup == nil)
        precondition(manager.errorMessage?.contains("已存在") == true)
        precondition(manager.groups.count == 2)

        var firstDraft = SSHHostFormDraft()
        firstDraft.name = "  核心交换机  "
        firstDraft.host = "2001:db8::20"
        firstDraft.portText = "2222"
        firstDraft.username = "netops"
        firstDraft.groupID = coreGroup.id
        firstDraft.notes = "生产核心管理地址"
        firstDraft.isFavorite = true
        firstDraft.isEnabled = true
        let firstHost = try XCTUnwrap(manager.addHost(from: firstDraft))
        precondition(firstHost.name == "核心交换机")
        precondition(firstHost.host == "2001:db8::20")
        precondition(firstHost.port == 2222)
        precondition(firstHost.isFavorite)
        precondition(firstHost.isEnabled)
        precondition(manager.hosts.count == 1)
        precondition(manager.selectedHostID == firstHost.id)
        precondition(manager.favoriteHosts.map(\.id) == [firstHost.id])

        var secondDraft = SSHHostFormDraft()
        secondDraft.name = "备用管理"
        secondDraft.host = "192.0.2.88"
        secondDraft.username = "backup"
        secondDraft.groupID = branchGroup.id
        let secondHost = try XCTUnwrap(manager.addHost(from: secondDraft))
        precondition(manager.hosts.count == 2)
        precondition(manager.selectedHostID == secondHost.id)

        let initialCredentialStatus = manager.credentialStatus(for: firstHost.id)
        precondition(initialCredentialStatus == false)
        precondition(manager.saveCredential(
            password: "  management-secret  ",
            for: firstHost.id
        ))
        precondition(manager.credentialStatus(for: firstHost.id) == true)
        let firstCredential = try XCTUnwrap(
            database.loadSSHCredential(sshHostID: firstHost.id)
        )
        let initialSavedPassword = try session.decryptSSHCredential(for: firstHost.id)
        precondition(initialSavedPassword == "  management-secret  ")

        var editedDraft = SSHHostFormDraft(record: firstHost)
        editedDraft.name = "核心交换机（已编辑）"
        editedDraft.username = "admin"
        editedDraft.notes = "已更新备注"
        editedDraft.groupID = nil
        precondition(manager.updateHost(firstHost, with: editedDraft))
        let editedHost = try XCTUnwrap(manager.host(id: firstHost.id))
        precondition(editedHost.name == "核心交换机（已编辑）")
        precondition(editedHost.username == "admin")
        precondition(editedHost.notes == "已更新备注")
        precondition(editedHost.groupID == nil)
        precondition(editedHost.isFavorite, "编辑主机不得重置收藏状态")
        let credentialAfterHostEdit = try XCTUnwrap(
            database.loadSSHCredential(sshHostID: firstHost.id)
        )
        precondition(credentialAfterHostEdit.id == firstCredential.id)
        precondition(credentialAfterHostEdit.nonce == firstCredential.nonce)
        let passwordAfterHostEdit = try session.decryptSSHCredential(for: firstHost.id)
        precondition(passwordAfterHostEdit == "  management-secret  ")

        precondition(manager.saveCredential(
            password: "updated-management-secret",
            for: firstHost.id
        ))
        let updatedCredential = try XCTUnwrap(
            database.loadSSHCredential(sshHostID: firstHost.id)
        )
        precondition(updatedCredential.id == firstCredential.id)
        precondition(updatedCredential.nonce != firstCredential.nonce)
        precondition(updatedCredential.ciphertext != firstCredential.ciphertext)
        let passwordAfterUpdate = try session.decryptSSHCredential(for: firstHost.id)
        precondition(passwordAfterUpdate == "updated-management-secret")
        precondition(manager.deleteCredential(for: firstHost.id))
        precondition(manager.credentialStatus(for: firstHost.id) == false)
        let deletedCredential = try database.loadSSHCredential(sshHostID: firstHost.id)
        precondition(deletedCredential == nil)
        let deletedPassword = try session.decryptSSHCredential(for: firstHost.id)
        precondition(deletedPassword == nil)
        let hostAfterCredentialDelete = try database.loadSSHHost(id: firstHost.id)
        precondition(hostAfterCredentialDelete != nil)

        manager.toggleFavorite(id: firstHost.id)
        precondition(manager.host(id: firstHost.id)?.isFavorite == false)
        manager.toggleFavorite(id: firstHost.id)
        precondition(manager.host(id: firstHost.id)?.isFavorite == true)

        manager.setEnabled(id: firstHost.id, isEnabled: false)
        precondition(manager.host(id: firstHost.id)?.isEnabled == false)
        manager.setEnabled(id: firstHost.id, isEnabled: true)
        precondition(manager.host(id: firstHost.id)?.isEnabled == true)

        manager.moveHost(id: firstHost.id, toGroup: coreGroup.id)
        manager.moveHost(id: secondHost.id, toGroup: coreGroup.id)
        precondition(manager.hosts(in: coreGroup.id).count == 2)
        precondition(manager.hosts(in: coreGroup.id, excludingFavorites: true).count == 1)
        precondition(manager.hosts(in: nil).isEmpty)
        precondition(manager.updateUnifiedHostOrder([
            (id: secondHost.id, groupID: coreGroup.id, sortOrder: 0),
            (id: firstHost.id, groupID: coreGroup.id, sortOrder: 1)
        ]))
        precondition(
            manager.hosts(in: coreGroup.id).map(\.id) == [secondHost.id, firstHost.id],
            "统一侧栏的排序名次必须写回 SSH 的既有 sort_order 字段"
        )

        precondition(manager.renameGroup(id: coreGroup.id, name: "核心机房"))
        manager.setGroupExpanded(id: coreGroup.id, isExpanded: false)
        let renamedGroup = try XCTUnwrap(manager.group(id: coreGroup.id))
        precondition(renamedGroup.name == "核心机房")
        precondition(renamedGroup.isExpanded == false)

        let favoriteBeforeFailure = try XCTUnwrap(
            manager.host(id: firstHost.id)?.isFavorite
        )
        try executeRawSQL(
            url: url,
            sql: """
            CREATE TRIGGER reject_ssh_host_favorite
            BEFORE UPDATE OF is_favorite ON ssh_hosts
            WHEN NEW.is_favorite != OLD.is_favorite
            BEGIN
                SELECT RAISE(ABORT, 'forced favorite update failure');
            END;
            """
        )
        manager.setFavorite(id: firstHost.id, isFavorite: !favoriteBeforeFailure)
        precondition(manager.errorMessage != nil)
        precondition(
            manager.host(id: firstHost.id)?.isFavorite == favoriteBeforeFailure,
            "数据库写入失败时不得提前修改 UI 状态"
        )
        manager.clearError()
        precondition(manager.errorMessage == nil)

        manager.deleteGroup(id: coreGroup.id)
        precondition(manager.group(id: coreGroup.id) == nil)
        precondition(manager.hosts.count == 2, "删除分组不得删除主机")
        precondition(manager.hosts.allSatisfy { $0.groupID == nil })
        precondition(branchGroup.id != coreGroup.id)

        try session.saveSSHCredential(
            password: "credential-to-be-cascaded",
            for: secondHost.id
        )
        let hasCredentialBeforeDelete = try session.hasSSHCredential(for: secondHost.id)
        precondition(hasCredentialBeforeDelete)
        manager.deleteHost(id: secondHost.id)
        precondition(manager.host(id: secondHost.id) == nil)
        precondition(manager.hosts.count == 1)
        let deletedHost = try database.loadSSHHost(id: secondHost.id)
        precondition(deletedHost == nil)
        let hasCredentialAfterDelete = try session.hasSSHCredential(for: secondHost.id)
        precondition(hasCredentialAfterDelete == false)

        let refresh = SSHHostManagementModel(
            database: database,
            vaultSession: session
        )
        refresh.load()
        precondition(refresh.loadState == .loaded)
        precondition(refresh.hosts.map(\.id) == [firstHost.id])
        precondition(refresh.groups.map(\.id) == [branchGroup.id])

        let isolatedURL = root.appendingPathComponent("ssh-management-isolation.sqlite3")
        let isolatedDatabase = try Database(fileURL: isolatedURL)
        let bluetoothDevice = try isolatedDatabase.addDevice(
            name: "隔离测试蓝牙设备",
            address: "12:34:56:78:9A:BC",
            groupID: nil
        )
        let isolatedManager = SSHHostManagementModel(
            database: isolatedDatabase,
            vaultSession: VaultSession(database: isolatedDatabase)
        )
        isolatedManager.load()
        var isolatedDraft = SSHHostFormDraft()
        isolatedDraft.name = "加载失败前主机"
        isolatedDraft.host = "isolated.example.com"
        isolatedDraft.username = "ops"
        precondition(isolatedManager.addHost(from: isolatedDraft) != nil)
        try executeRawSQL(
            url: isolatedURL,
            sql: "ALTER TABLE ssh_hosts RENAME TO ssh_hosts_unavailable;"
        )
        isolatedManager.load()
        guard case .failed = isolatedManager.loadState else {
            preconditionFailure("SSH 表不可读时加载状态应失败")
        }
        precondition(isolatedManager.hosts.count == 1, "刷新失败不得清空既有 SSH 状态")
        let bluetoothAfterSSHFailure = try isolatedDatabase.loadDevices()
        precondition(bluetoothAfterSSHFailure.map(\.address) == [bluetoothDevice.address])
    }

    private static func testSidebarSearchAndOrdering() {
        let now = Date()
        let bluetooth = DeviceRecord(
            address: "AA:BB:CC:DD:EE:FF",
            name: "WF610Pro 网关",
            groupID: nil,
            isFavorite: false,
            lastConnectedAt: nil,
            notes: "车间 A 串口",
            sortOrder: 1,
            createdAt: now
        )
        let host = SSHHostRecord(
            id: UUID(),
            name: "Core Gateway",
            host: "192.168.1.20",
            port: 2222,
            username: "NetOps",
            groupID: nil,
            notes: "生产核心入口",
            sortOrder: 0,
            isFavorite: true,
            isEnabled: true,
            createdAt: now,
            updatedAt: now,
            lastConnectedAt: nil
        )

        precondition(SidebarSearch.matches(query: "wf610", device: bluetooth))
        precondition(SidebarSearch.matches(query: "aa:bb:cc", device: bluetooth))
        precondition(SidebarSearch.matches(query: "车间", device: bluetooth))
        precondition(SidebarSearch.matches(query: "core gateway", host: host))
        precondition(SidebarSearch.matches(query: "192.168.1.20", host: host))
        precondition(SidebarSearch.matches(query: "2222", host: host))
        precondition(SidebarSearch.matches(query: "NETOPS", host: host))
        precondition(SidebarSearch.matches(query: "生产 核心", host: host))
        precondition(SidebarSearch.matches(query: "CORE netops", host: host))
        precondition(SidebarSearch.matches(query: "  ", device: bluetooth))
        precondition(!SidebarSearch.matches(query: "missing", host: host))

        let first = UnifiedSidebarItem.bluetooth(bluetooth)
        let second = UnifiedSidebarItem.ssh(host)
        precondition(UnifiedSidebarOrder.sorted([first, second]).map(\.id) == [second.id, first.id])
        precondition(
            UnifiedSidebarOrder.moving(second, in: [second, first], before: first.id).map(\.id)
                == [second.id, first.id]
        )
        precondition(
            UnifiedSidebarOrder.moving(first, in: [second, first], before: nil).map(\.id)
                == [second.id, first.id]
        )
        precondition(
            UnifiedSidebarOrder.moving(first, in: [second, first], before: second.id).map(\.id)
                == [first.id, second.id]
        )

        let suiteName = "PORTIXSmoke.FavoriteActivity.\(UUID().uuidString)"
        let favoriteDefaults = UserDefaults(suiteName: suiteName)!
        defer { favoriteDefaults.removePersistentDomain(forName: suiteName) }
        FavoriteActivityStore.markBluetooth(
            address: bluetooth.address,
            at: Date(timeIntervalSince1970: 100),
            defaults: favoriteDefaults
        )
        FavoriteActivityStore.markSSH(
            id: host.id,
            at: Date(timeIntervalSince1970: 200),
            defaults: favoriteDefaults
        )
        precondition(
            FavoriteActivityStore.sortedFavorites(
                [first, second],
                defaults: favoriteDefaults
            ).map(\.id) == [second.id, first.id],
            "最近收藏的设备应排在常用设备前面"
        )
        FavoriteActivityStore.markBluetooth(
            address: bluetooth.address,
            at: Date(timeIntervalSince1970: 300),
            defaults: favoriteDefaults
        )
        precondition(
            FavoriteActivityStore.sortedFavorites(
                [first, second],
                defaults: favoriteDefaults
            ).map(\.id) == [first.id, second.id]
        )
        FavoriteActivityStore.clearBluetooth(
            address: bluetooth.address,
            defaults: favoriteDefaults
        )
        precondition(
            FavoriteActivityStore.timestamp(
                for: first,
                defaults: favoriteDefaults
            ) == nil
        )
    }

    private static func testSSHHostKeyTrustStore(root: URL) throws {
        let fileURL = root.appendingPathComponent("trusted-host-keys.json")
        let store = SSHHostKeyTrustStore(fileURL: fileURL)
        precondition(store.record(host: "switch.example.com", port: 22) == nil)

        let firstFingerprint = "SHA256:first-fingerprint"
        try store.save(
            host: "Switch.Example.COM",
            port: 22,
            algorithm: "ssh-ed25519",
            fingerprint: firstFingerprint,
            trustedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let firstRecord = try XCTUnwrap(
            store.record(host: "switch.example.com", port: 22)
        )
        precondition(firstRecord.algorithm == "ssh-ed25519")
        precondition(firstRecord.fingerprint == firstFingerprint)
        let reloaded = SSHHostKeyTrustStore(fileURL: fileURL)
        precondition(
            reloaded.record(host: "switch.example.com", port: 22)?.fingerprint
                == firstFingerprint
        )
        precondition(reloaded.record(host: "switch.example.com", port: 2222) == nil)

        try reloaded.save(
            host: "switch.example.com",
            port: 22,
            algorithm: "ssh-rsa",
            fingerprint: "SHA256:changed-fingerprint"
        )
        let changedRecord = try XCTUnwrap(
            reloaded.record(host: "switch.example.com", port: 22)
        )
        precondition(changedRecord.algorithm == "ssh-rsa")
        precondition(changedRecord.fingerprint == "SHA256:changed-fingerprint")

        try Data("not-json".utf8).write(to: fileURL, options: .atomic)
        let corruptStore = SSHHostKeyTrustStore(fileURL: fileURL)
        precondition(
            corruptStore.record(host: "switch.example.com", port: 22) == nil,
            "损坏的信任记录不得被当作已信任"
        )
        try corruptStore.save(
            host: "new.example.com",
            port: 22,
            algorithm: "ssh-ed25519",
            fingerprint: "SHA256:recovered"
        )
        precondition(
            SSHHostKeyTrustStore(fileURL: fileURL)
                .record(host: "new.example.com", port: 22)?.fingerprint
                == "SHA256:recovered"
        )
    }

    private static func testVaultCrypto() throws {
        let fixedVectorSalt = Data(0..<32)
        let fixedVector = try VaultCrypto.deriveKEK(
            masterPassword: "password",
            salt: fixedVectorSalt,
            iterations: VaultCrypto.minimumPBKDF2Iterations
        )
        precondition(
            hex(keyData(fixedVector))
                == "0078f6ddcfd48dd2fbea4e34ecb6622d0960b9c44f1bad5113e2e2a214a63450",
            "PBKDF2-HMAC-SHA256 固定测试向量不匹配"
        )

        let saltA = try VaultCrypto.generateSalt()
        let saltB = try VaultCrypto.generateSalt()
        precondition(saltA.count == 32)
        precondition(saltB.count == 32)
        precondition(saltA != saltB)

        let iterations = VaultCrypto.minimumPBKDF2Iterations
        let kekA = try VaultCrypto.deriveKEK(
            masterPassword: "correct master password",
            salt: saltA,
            iterations: iterations
        )
        let kekAAgain = try VaultCrypto.deriveKEK(
            masterPassword: "correct master password",
            salt: saltA,
            iterations: iterations
        )
        let kekB = try VaultCrypto.deriveKEK(
            masterPassword: "correct master password",
            salt: saltB,
            iterations: iterations
        )
        let wrongKEK = try VaultCrypto.deriveKEK(
            masterPassword: "wrong master password",
            salt: saltA,
            iterations: iterations
        )
        precondition(keyData(kekA) == keyData(kekAAgain))
        precondition(keyData(kekA) != keyData(kekB))

        let dek = try VaultCrypto.generateDEK()
        let secondDEK = try VaultCrypto.generateDEK()
        precondition(VaultCrypto.keysAreEqual(dek, dek))
        precondition(!VaultCrypto.keysAreEqual(dek, secondDEK))
        precondition(keyData(dek).count == 32)
        precondition(keyData(dek) != keyData(secondDEK))

        let wrapContext = VaultKeyWrapContext(
            formatVersion: VaultCrypto.currentFormatVersion,
            kdfAlgorithm: VaultCrypto.pbkdf2HMACSHA256,
            kdfIterations: iterations,
            salt: saltA,
            keyVersion: 1
        )
        var unsupportedFormatContext = wrapContext
        unsupportedFormatContext.formatVersion = VaultCrypto.currentFormatVersion + 1
        do {
            _ = try VaultCrypto.wrapDEK(
                dek,
                usingKEK: kekA,
                context: unsupportedFormatContext
            )
            preconditionFailure("未知密码库格式版本必须被拒绝")
        } catch let error as VaultCryptoError {
            precondition(
                error == .unsupportedFormatVersion(VaultCrypto.currentFormatVersion + 1)
            )
        }

        var unsupportedKDFContext = wrapContext
        unsupportedKDFContext.kdfAlgorithm = "UNSUPPORTED-KDF"
        assertInvalidKDFParameters {
            _ = try VaultCrypto.wrapDEK(
                dek,
                usingKEK: kekA,
                context: unsupportedKDFContext
            )
        }

        let wrapped = try VaultCrypto.wrapDEK(dek, usingKEK: kekA, context: wrapContext)
        precondition(wrapped.nonce.count == 12)
        precondition(wrapped.ciphertext.count == 32)
        precondition(wrapped.tag.count == 16)
        let unwrapped = try VaultCrypto.unwrapDEK(
            from: wrapped,
            usingKEK: kekA,
            context: wrapContext
        )
        precondition(keyData(unwrapped) == keyData(dek))

        do {
            _ = try VaultCrypto.unwrapDEK(
                from: wrapped,
                usingKEK: wrongKEK,
                context: wrapContext
            )
            preconditionFailure("错误主密码不应解包 DEK")
        } catch let error as VaultCryptoError {
            precondition(error == .authenticationFailed)
        }

        var wrappedCiphertextTampered = wrapped
        wrappedCiphertextTampered.ciphertext = flippingFirstByte(wrapped.ciphertext)
        assertVaultDecryptFails {
            _ = try VaultCrypto.unwrapDEK(
                from: wrappedCiphertextTampered,
                usingKEK: kekA,
                context: wrapContext
            )
        }

        var wrappedTagTampered = wrapped
        wrappedTagTampered.tag = flippingFirstByte(wrapped.tag)
        assertVaultDecryptFails {
            _ = try VaultCrypto.unwrapDEK(
                from: wrappedTagTampered,
                usingKEK: kekA,
                context: wrapContext
            )
        }

        let credentialID = UUID()
        let hostID = UUID()
        let credentialContext = SSHCredentialAADContext(
            formatVersion: VaultCrypto.currentFormatVersion,
            credentialID: credentialID,
            sshHostID: hostID,
            keyVersion: 1
        )
        let plaintextPassword = "Stage3.2.2-测试密码-!@#"
        let sealed = try VaultCrypto.encryptSSHPassword(
            plaintextPassword,
            usingDEK: dek,
            context: credentialContext
        )
        precondition(sealed.nonce.count == 12)
        precondition(sealed.tag.count == 16)
        precondition(sealed.ciphertext != Data(plaintextPassword.utf8))
        let decrypted = try VaultCrypto.decryptSSHPassword(
            from: sealed,
            usingDEK: dek,
            context: credentialContext
        )
        precondition(decrypted == plaintextPassword)

        let sealedAgain = try VaultCrypto.encryptSSHPassword(
            plaintextPassword,
            usingDEK: dek,
            context: credentialContext
        )
        precondition(sealedAgain.nonce != sealed.nonce, "每次加密必须生成新 Nonce")
        precondition(sealedAgain.ciphertext != sealed.ciphertext)

        var ciphertextTampered = sealed
        ciphertextTampered.ciphertext = flippingFirstByte(sealed.ciphertext)
        assertVaultDecryptFails {
            _ = try VaultCrypto.decryptSSHPassword(
                from: ciphertextTampered,
                usingDEK: dek,
                context: credentialContext
            )
        }

        var tagTampered = sealed
        tagTampered.tag = flippingFirstByte(sealed.tag)
        assertVaultDecryptFails {
            _ = try VaultCrypto.decryptSSHPassword(
                from: tagTampered,
                usingDEK: dek,
                context: credentialContext
            )
        }

        let mismatchedContext = SSHCredentialAADContext(
            formatVersion: VaultCrypto.currentFormatVersion,
            credentialID: credentialID,
            sshHostID: UUID(),
            keyVersion: 1
        )
        assertVaultDecryptFails {
            _ = try VaultCrypto.decryptSSHPassword(
                from: sealed,
                usingDEK: dek,
                context: mismatchedContext
            )
        }

        let shortSalt = Data(repeating: 0, count: 31)
        assertInvalidKDFParameters {
            _ = try VaultCrypto.deriveKEK(
                masterPassword: "password",
                salt: shortSalt,
                iterations: iterations
            )
        }
        assertInvalidKDFParameters {
            _ = try VaultCrypto.deriveKEK(
                masterPassword: "password",
                salt: saltA,
                iterations: VaultCrypto.minimumPBKDF2Iterations - 1
            )
        }
        assertInvalidKDFParameters {
            _ = try VaultCrypto.deriveKEK(
                masterPassword: "password",
                salt: saltA,
                iterations: VaultCrypto.maximumPBKDF2Iterations + 1
            )
        }

        let benchmarkSalt = try VaultCrypto.generateSalt()
        let benchmarkStart = ProcessInfo.processInfo.systemUptime
        _ = try VaultCrypto.deriveKEK(
            masterPassword: "performance-measurement-only",
            salt: benchmarkSalt,
            iterations: VaultCrypto.defaultPBKDF2Iterations
        )
        let benchmarkDuration = ProcessInfo.processInfo.systemUptime - benchmarkStart
        print(String(
            format: "Vault PBKDF2-HMAC-SHA256 %d iterations: %.3fs",
            VaultCrypto.defaultPBKDF2Iterations,
            benchmarkDuration
        ))
    }

    @MainActor
    private static func testVaultSessionLifecycle(root: URL) async throws {
        let url = root.appendingPathComponent("vault-session.sqlite3")
        let database = try Database(fileURL: url)
        let session = VaultSession(database: database)
        let masterPassword = "Portix-测试-Master-2026!"

        precondition(session.state == .loading)
        precondition(!session.isUnlocked)
        session.prepare()
        precondition(session.state == .setupRequired)
        precondition(session.errorMessage == nil)

        precondition(!session.createVault(
            masterPassword: "short",
            confirmation: "short"
        ))
        precondition(session.state == .setupRequired)
        precondition(session.errorMessage != nil)

        precondition(!session.createVault(
            masterPassword: masterPassword,
            confirmation: masterPassword + "-different"
        ))
        precondition(session.state == .setupRequired)
        precondition(session.errorMessage != nil)
        let noMetadata = try database.loadVaultMetadata()
        precondition(noMetadata == nil, "校验失败不得写入密码库元数据")

        let created = session.createVault(
            masterPassword: masterPassword,
            confirmation: masterPassword
        )
        precondition(created)
        precondition(session.state == .unlocked)
        precondition(session.isUnlocked)
        let metadataAfterCreate = try XCTUnwrap(database.loadVaultMetadata())
        precondition(metadataAfterCreate.formatVersion == VaultCrypto.currentFormatVersion)
        precondition(metadataAfterCreate.kdfAlgorithm == VaultCrypto.pbkdf2HMACSHA256)
        precondition(metadataAfterCreate.kdfIterations == VaultCrypto.defaultPBKDF2Iterations)
        precondition(metadataAfterCreate.salt.count == 32)
        precondition(metadataAfterCreate.wrappedKeyCiphertext.count == 32)

        let databaseBytes = try Data(contentsOf: url)
        precondition(
            databaseBytes.range(of: Data(masterPassword.utf8)) == nil,
            "数据库不得保存主密码明文"
        )

        let host = try database.addSSHHost(
            name: "Vault session test host",
            host: "vault-session.example.com",
            username: "ops"
        )
        let hostID = host.id
        let credentialID = UUID()
        let credentialPassword = "Session-secret-测试-42"
        let credential = try session.encryptSSHCredential(
            password: credentialPassword,
            credentialID: credentialID,
            sshHostID: hostID
        )
        precondition(credential.id == credentialID)
        precondition(credential.sshHostID == hostID)
        let decryptedCredential = try session.decryptSSHCredential(credential)
        precondition(decryptedCredential == credentialPassword)
        try database.saveSSHCredential(credential)

        session.lock()
        precondition(session.state == .locked)
        precondition(!session.isUnlocked)
        assertVaultSessionLocked {
            _ = try session.encryptSSHCredential(
                password: "must-not-encrypt",
                sshHostID: hostID
            )
        }
        assertVaultSessionLocked {
            _ = try session.decryptSSHCredential(credential)
        }
        let metadataAfterLock = try XCTUnwrap(database.loadVaultMetadata())
        precondition(metadataAfterLock == metadataAfterCreate)
        let credentialAfterLock = try XCTUnwrap(
            database.loadSSHCredential(sshHostID: hostID)
        )
        precondition(credentialAfterLock.id == credential.id)
        precondition(credentialAfterLock.sshHostID == credential.sshHostID)
        precondition(credentialAfterLock.nonce == credential.nonce)
        precondition(credentialAfterLock.ciphertext == credential.ciphertext)
        precondition(credentialAfterLock.tag == credential.tag)
        precondition(datesMatch(credentialAfterLock.createdAt, credential.createdAt))

        precondition(!session.createVault(
            masterPassword: "replacement-password",
            confirmation: "replacement-password"
        ))
        precondition(session.state == .locked)
        let metadataAfterRejectedSetup = try XCTUnwrap(database.loadVaultMetadata())
        precondition(metadataAfterRejectedSetup == metadataAfterCreate)

        precondition(!session.unlock(masterPassword: "wrong-master-password"))
        precondition(session.state == .locked)
        precondition(!session.isUnlocked)
        precondition(session.errorMessage != nil)
        let metadataAfterWrongPassword = try XCTUnwrap(database.loadVaultMetadata())
        precondition(metadataAfterWrongPassword == metadataAfterCreate)

        precondition(session.unlock(masterPassword: masterPassword))
        precondition(session.state == .unlocked)
        precondition(session.isUnlocked)
        precondition(session.errorMessage == nil)
        let decryptedAfterUnlock = try session.decryptSSHCredential(credential)
        precondition(decryptedAfterUnlock == credentialPassword)

        let authorizedDecrypt = Task { @MainActor in
            try session.decryptSSHCredential(credential)
        }
        let authorizedPassword = try await authorizedDecrypt.value
        precondition(authorizedPassword == credentialPassword)

        let pendingDecrypt = Task { @MainActor in
            try session.decryptSSHCredential(credential)
        }
        session.lock()
        do {
            _ = try await pendingDecrypt.value
            preconditionFailure("锁定后等待中的解密任务不得继续返回密码")
        } catch let error as VaultSessionError {
            precondition(error == .locked)
        }
        precondition(session.state == .locked)
        precondition(!session.isUnlocked)

        precondition(session.unlock(masterPassword: masterPassword))
        precondition(session.state == .unlocked)
        let decryptedAfterRelock = try session.decryptSSHCredential(credential)
        precondition(decryptedAfterRelock == credentialPassword)

        let nextLaunch = VaultSession(database: database)
        precondition(nextLaunch.state == .loading)
        nextLaunch.prepare()
        precondition(nextLaunch.state == .locked)
        precondition(!nextLaunch.isUnlocked)
        precondition(nextLaunch.unlock(masterPassword: masterPassword))
        precondition(nextLaunch.isUnlocked)

        try await testVaultSessionErrorPaths(root: root)
    }

    @MainActor
    private static func testVaultMasterPasswordChange(root: URL) throws {
        let url = root.appendingPathComponent("vault-password-change.sqlite3")
        let database = try Database(fileURL: url)
        let session = VaultSession(database: database)
        session.prepare()

        let oldPassword = "Portix-old-master-2026!"
        let newPassword = "Portix-new-master-2026!"
        precondition(session.createVault(
            masterPassword: oldPassword,
            confirmation: oldPassword
        ))

        let host = try database.addSSHHost(
            name: "密码轮换测试主机",
            host: "rotation.example.com",
            username: "ops"
        )
        let credentialPassword = "SSH-secret-保持不变-2026"
        try session.saveSSHCredential(
            password: credentialPassword,
            for: host.id
        )
        let credentialBefore = try XCTUnwrap(
            database.loadSSHCredential(sshHostID: host.id)
        )
        let metadataBefore = try XCTUnwrap(database.loadVaultMetadata())

        precondition(!session.changeMasterPassword(
            currentPassword: "wrong-current-password",
            newPassword: newPassword,
            confirmation: newPassword
        ))
        precondition(session.isUnlocked)
        precondition(session.errorMessage?.contains("当前主密码不正确") == true)
        let metadataAfterWrongCurrent = try database.loadVaultMetadata()
        precondition(metadataAfterWrongCurrent == metadataBefore)

        precondition(!session.changeMasterPassword(
            currentPassword: "",
            newPassword: newPassword,
            confirmation: newPassword
        ))
        precondition(session.errorMessage?.contains("当前主密码") == true)

        precondition(!session.changeMasterPassword(
            currentPassword: oldPassword,
            newPassword: "",
            confirmation: ""
        ))
        precondition(session.errorMessage?.contains("新主密码") == true)

        precondition(!session.changeMasterPassword(
            currentPassword: oldPassword,
            newPassword: "short",
            confirmation: "short"
        ))
        precondition(
            session.errorMessage?.contains("\(VaultSession.minimumMasterPasswordLength)")
                == true
        )

        precondition(!session.changeMasterPassword(
            currentPassword: oldPassword,
            newPassword: newPassword,
            confirmation: newPassword + "-different"
        ))
        precondition(session.errorMessage?.contains("不一致") == true)

        precondition(!session.changeMasterPassword(
            currentPassword: oldPassword,
            newPassword: oldPassword,
            confirmation: oldPassword
        ))
        precondition(session.errorMessage?.contains("不能与当前主密码相同") == true)
        let metadataAfterRejectedInputs = try database.loadVaultMetadata()
        precondition(
            metadataAfterRejectedInputs == metadataBefore,
            "校验失败不得改动密码库元数据"
        )
        let credentialAfterRejectedInputs = try session.decryptSSHCredential(
            for: host.id
        )
        precondition(
            credentialAfterRejectedInputs == credentialPassword
        )

        precondition(session.changeMasterPassword(
            currentPassword: oldPassword,
            newPassword: newPassword,
            confirmation: newPassword
        ))
        precondition(session.isUnlocked)
        precondition(session.errorMessage == nil)

        let metadataAfter = try XCTUnwrap(database.loadVaultMetadata())
        precondition(metadataAfter.id == metadataBefore.id)
        precondition(metadataAfter.formatVersion == metadataBefore.formatVersion)
        precondition(metadataAfter.kdfAlgorithm == metadataBefore.kdfAlgorithm)
        precondition(metadataAfter.kdfIterations == metadataBefore.kdfIterations)
        precondition(metadataAfter.keyVersion == metadataBefore.keyVersion)
        precondition(metadataAfter.createdAt == metadataBefore.createdAt)
        precondition(metadataAfter.salt != metadataBefore.salt)
        precondition(metadataAfter.wrappedKeyNonce != metadataBefore.wrappedKeyNonce)
        precondition(
            metadataAfter.wrappedKeyCiphertext != metadataBefore.wrappedKeyCiphertext
        )
        precondition(metadataAfter.wrappedKeyTag != metadataBefore.wrappedKeyTag)
        precondition(metadataAfter.updatedAt >= metadataBefore.updatedAt)

        do {
            try database.replaceVaultKeyWrap(
                metadataAfter,
                expected: metadataBefore
            )
            preconditionFailure("过期的旧密钥包装条件不得覆盖已更新的元数据")
        } catch let error as DatabaseError {
            guard case .validation = error else {
                preconditionFailure("过期包装应由 compare-and-swap 校验拒绝：\(error)")
            }
        }
        let metadataAfterStaleWrite = try XCTUnwrap(
            database.loadVaultMetadata()
        )
        precondition(metadataAfterStaleWrite == metadataAfter)

        let credentialAfter = try XCTUnwrap(
            database.loadSSHCredential(sshHostID: host.id)
        )
        precondition(
            credentialAfter == credentialBefore,
            "重新包装 DEK 不得修改任何 SSH 凭据密文记录"
        )
        let decryptedAfterChange = try session.decryptSSHCredential(for: host.id)
        precondition(
            decryptedAfterChange == credentialPassword,
            "修改主密码后当前会话必须仍能解密原有 SSH 密码"
        )
        let databaseBytes = try Data(contentsOf: url)
        precondition(
            databaseBytes.range(of: Data(newPassword.utf8)) == nil,
            "数据库不得保存新主密码明文"
        )

        session.lock()
        precondition(!session.unlock(masterPassword: oldPassword))
        precondition(!session.isUnlocked)
        precondition(session.unlock(masterPassword: newPassword))
        let decryptedWithNewPassword = try session.decryptSSHCredential(
            for: host.id
        )
        precondition(
            decryptedWithNewPassword == credentialPassword,
            "新主密码必须能够解锁并解密原有 SSH 凭据"
        )

        let nextLaunch = VaultSession(database: database)
        nextLaunch.prepare()
        precondition(!nextLaunch.unlock(masterPassword: oldPassword))
        precondition(nextLaunch.unlock(masterPassword: newPassword))
        let decryptedAfterRelaunch = try nextLaunch.decryptSSHCredential(
            for: host.id
        )
        precondition(
            decryptedAfterRelaunch == credentialPassword
        )

        let atomicURL = root.appendingPathComponent("vault-password-rotation-atomic.sqlite3")
        let atomicDatabase = try Database(fileURL: atomicURL)
        let atomicSession = VaultSession(database: atomicDatabase)
        atomicSession.prepare()
        let originalPassword = "Atomic-original-master-2026!"
        let rejectedPassword = "Atomic-rejected-master-2026!"
        precondition(atomicSession.createVault(
            masterPassword: originalPassword,
            confirmation: originalPassword
        ))
        let atomicHost = try atomicDatabase.addSSHHost(
            name: "原子性测试主机",
            host: "atomic.example.com",
            username: "ops"
        )
        try atomicSession.saveSSHCredential(
            password: "atomic-credential-secret",
            for: atomicHost.id
        )
        let atomicMetadataBefore = try XCTUnwrap(
            atomicDatabase.loadVaultMetadata()
        )
        try executeRawSQL(
            url: atomicURL,
            sql: """
            CREATE TRIGGER reject_vault_key_rewrap
            BEFORE UPDATE ON app_vault_metadata
            BEGIN
                SELECT RAISE(ABORT, 'forced key wrap failure');
            END;
            """
        )

        precondition(!atomicSession.changeMasterPassword(
            currentPassword: originalPassword,
            newPassword: rejectedPassword,
            confirmation: rejectedPassword
        ))
        precondition(atomicSession.isUnlocked)
        precondition(atomicSession.errorMessage?.contains("保持原状") == true)
        let atomicMetadataAfterFailure = try atomicDatabase.loadVaultMetadata()
        precondition(
            atomicMetadataAfterFailure == atomicMetadataBefore,
            "数据库更新失败后必须回滚到原始密钥包装"
        )
        let decryptedAfterAtomicFailure = try atomicSession.decryptSSHCredential(
            for: atomicHost.id
        )
        precondition(
            decryptedAfterAtomicFailure == "atomic-credential-secret"
        )

        let atomicNextLaunch = VaultSession(database: atomicDatabase)
        atomicNextLaunch.prepare()
        precondition(!atomicNextLaunch.unlock(masterPassword: rejectedPassword))
        precondition(atomicNextLaunch.unlock(masterPassword: originalPassword))
        let decryptedAfterAtomicRelaunch = try atomicNextLaunch.decryptSSHCredential(
            for: atomicHost.id
        )
        precondition(
            decryptedAfterAtomicRelaunch == "atomic-credential-secret"
        )
    }

    @MainActor
    private static func testVaultSessionErrorPaths(root: URL) async throws {
        let corruptedURL = root.appendingPathComponent("vault-session-corrupted.sqlite3")
        let corruptedDatabase = try Database(fileURL: corruptedURL)
        let corruptedSession = VaultSession(database: corruptedDatabase)
        corruptedSession.prepare()
        let masterPassword = "Corruption-test-master!"
        precondition(corruptedSession.createVault(
            masterPassword: masterPassword,
            confirmation: masterPassword
        ))
        let originalMetadata = try XCTUnwrap(corruptedDatabase.loadVaultMetadata())
        try executeRawSQL(
            url: corruptedURL,
            sql: """
            UPDATE app_vault_metadata
            SET wrapped_key_tag = x'00000000000000000000000000000000'
            WHERE id = 1;
            """
        )
        let corruptedMetadata = try XCTUnwrap(corruptedDatabase.loadVaultMetadata())
        precondition(corruptedMetadata.wrappedKeyTag != originalMetadata.wrappedKeyTag)

        let corruptedNextLaunch = VaultSession(database: corruptedDatabase)
        corruptedNextLaunch.prepare()
        precondition(
            corruptedNextLaunch.state == .locked,
            "已有但损坏的元数据不得进入首次设置流程"
        )
        precondition(!corruptedNextLaunch.unlock(masterPassword: masterPassword))
        precondition(corruptedNextLaunch.state == .locked)
        precondition(!corruptedNextLaunch.isUnlocked)
        let metadataAfterFailedUnlock = try XCTUnwrap(
            corruptedDatabase.loadVaultMetadata()
        )
        precondition(metadataAfterFailedUnlock == corruptedMetadata)

        let readFailureURL = root.appendingPathComponent("vault-session-read-failure.sqlite3")
        let readFailureDatabase = try Database(fileURL: readFailureURL)
        try executeRawSQL(
            url: readFailureURL,
            sql: "DROP TABLE app_vault_metadata;"
        )
        let readFailureSession = VaultSession(database: readFailureDatabase)
        readFailureSession.prepare()
        precondition(readFailureSession.state == .error)
        precondition(!readFailureSession.isUnlocked)

        let writeFailureURL = root.appendingPathComponent("vault-session-write-failure.sqlite3")
        let writeFailureDatabase = try Database(fileURL: writeFailureURL)
        try executeRawSQL(
            url: writeFailureURL,
            sql: """
            CREATE TRIGGER reject_vault_insert
            BEFORE INSERT ON app_vault_metadata
            BEGIN
                SELECT RAISE(ABORT, 'forced vault write failure');
            END;
            """
        )
        let writeFailureSession = VaultSession(database: writeFailureDatabase)
        writeFailureSession.prepare()
        precondition(writeFailureSession.state == .setupRequired)
        precondition(!writeFailureSession.createVault(
            masterPassword: "Write-failure-master!",
            confirmation: "Write-failure-master!"
        ))
        precondition(writeFailureSession.state == .setupRequired)
        precondition(!writeFailureSession.isUnlocked)
        let metadataAfterWriteFailure = try writeFailureDatabase.loadVaultMetadata()
        precondition(metadataAfterWriteFailure == nil)
    }

    @MainActor
    private static func assertVaultSessionLocked(
        _ operation: () throws -> Void
    ) {
        do {
            try operation()
            preconditionFailure("锁定会话不得执行凭据操作")
        } catch let error as VaultSessionError {
            precondition(error == .locked)
        } catch {
            preconditionFailure("应返回 VaultSessionError.locked，实际为：\(error)")
        }
    }

    @MainActor
    private static func testVaultCredentialManagement(root: URL) throws {
        let url = root.appendingPathComponent("vault-credential-management.sqlite3")
        let database = try Database(fileURL: url)
        let host = try database.addSSHHost(
            name: "凭据管理主机",
            host: "credential.example.com",
            username: "ops"
        )
        let cascadeHost = try database.addSSHHost(
            name: "级联删除主机",
            host: "cascade.example.com",
            username: "ops"
        )

        let session = VaultSession(database: database)
        session.prepare()
        let masterPassword = "Credential-management-master!"
        precondition(session.createVault(
            masterPassword: masterPassword,
            confirmation: masterPassword
        ))
        precondition(session.isUnlocked)
        session.lock()

        assertVaultSessionLocked {
            _ = try session.hasSSHCredential(for: host.id)
        }
        assertVaultSessionLocked {
            try session.saveSSHCredential(password: "locked-password", for: host.id)
        }
        assertVaultSessionLocked {
            try session.deleteSSHCredential(for: host.id)
        }
        let credentialWhileLocked = try database.loadSSHCredential(sshHostID: host.id)
        precondition(credentialWhileLocked == nil)

        precondition(session.unlock(masterPassword: masterPassword))
        precondition(session.isUnlocked)

        do {
            try session.saveSSHCredential(password: "", for: host.id)
            preconditionFailure("空 SSH 密码必须被拒绝")
        } catch let error as VaultSessionError {
            precondition(error == .emptySSHPassword)
        }
        let afterEmptyPassword = try database.loadSSHCredential(sshHostID: host.id)
        precondition(afterEmptyPassword == nil)

        let missingHostID = UUID()
        do {
            try session.saveSSHCredential(
                password: "must-not-be-saved",
                for: missingHostID
            )
            preconditionFailure("不存在的 SSH 主机不能保存凭据")
        } catch let error as VaultSessionError {
            precondition(error == .sshHostNotFound)
        }
        let missingCredential = try database.loadSSHCredential(
            sshHostID: missingHostID
        )
        precondition(missingCredential == nil)

        let firstPassword = "  Vault-session-秘钥-2026  "
        try session.saveSSHCredential(password: firstPassword, for: host.id)
        let hasInitialCredential = try session.hasSSHCredential(for: host.id)
        precondition(hasInitialCredential)
        let firstCredential = try XCTUnwrap(
            database.loadSSHCredential(sshHostID: host.id)
        )
        let firstCredentialID = firstCredential.id
        let firstNonce = firstCredential.nonce
        let firstCiphertext = firstCredential.ciphertext
        let firstDecrypted = try session.decryptSSHCredential(firstCredential)
        precondition(firstDecrypted == firstPassword, "保存密码不得自动 trim")

        let updatedPassword = "Updated-Vault-凭据-2026!"
        try session.saveSSHCredential(password: updatedPassword, for: host.id)
        let updatedCredential = try XCTUnwrap(
            database.loadSSHCredential(sshHostID: host.id)
        )
        precondition(updatedCredential.id == firstCredentialID)
        precondition(updatedCredential.nonce != firstNonce)
        precondition(updatedCredential.nonce.count == 12)
        precondition(updatedCredential.ciphertext != firstCiphertext)
        precondition(updatedCredential.tag.count == 16)
        let updatedDecrypted = try session.decryptSSHCredential(updatedCredential)
        precondition(updatedDecrypted == updatedPassword)

        let credentialCount = try rawScalarInt(
            url: url,
            sql: """
            SELECT COUNT(*) FROM ssh_credentials
            WHERE ssh_host_id = '\(host.id.uuidString)';
            """
        )
        precondition(credentialCount == 1, "更新密码不得产生重复凭据")
        let hasUpdatedCredential = try session.hasSSHCredential(for: host.id)
        precondition(hasUpdatedCredential)

        let databaseBytes = try Data(contentsOf: url)
        precondition(databaseBytes.range(of: Data(firstPassword.utf8)) == nil)
        precondition(databaseBytes.range(of: Data(updatedPassword.utf8)) == nil)
        precondition(databaseBytes.range(of: Data("locked-password".utf8)) == nil)
        precondition(databaseBytes.range(of: Data("must-not-be-saved".utf8)) == nil)

        try session.deleteSSHCredential(for: host.id)
        let hasDeletedCredential = try session.hasSSHCredential(for: host.id)
        precondition(hasDeletedCredential == false)
        let credentialAfterDelete = try database.loadSSHCredential(sshHostID: host.id)
        precondition(credentialAfterDelete == nil)
        let hostAfterCredentialDelete = try database.loadSSHHost(id: host.id)
        precondition(hostAfterCredentialDelete != nil, "删除凭据不得删除 SSH 主机")

        // Deleting a missing credential is intentionally idempotent.
        try session.deleteSSHCredential(for: host.id)
        try session.deleteSSHCredential(for: UUID())

        try session.saveSSHCredential(password: "cascade-secret", for: cascadeHost.id)
        let cascadeCredentialExists = try session.hasSSHCredential(for: cascadeHost.id)
        precondition(cascadeCredentialExists)
        try database.deleteSSHHost(id: cascadeHost.id)
        let credentialAfterHostDelete = try database.loadSSHCredential(
            sshHostID: cascadeHost.id
        )
        precondition(credentialAfterHostDelete == nil, "删除主机会级联删除凭据")

        session.lock()
        assertVaultSessionLocked {
            _ = try session.hasSSHCredential(for: host.id)
        }
        assertVaultSessionLocked {
            try session.saveSSHCredential(password: "locked-again", for: host.id)
        }
        assertVaultSessionLocked {
            try session.deleteSSHCredential(for: cascadeHost.id)
        }
        let databaseBytesAfterOperations = try Data(contentsOf: url)
        precondition(
            databaseBytesAfterOperations.range(of: Data("cascade-secret".utf8)) == nil
        )
    }

    private static func testVaultPersistence(root: URL) throws {
        let url = root.appendingPathComponent("vault.sqlite3")
        let database = try Database(fileURL: url)
        let version = try database.schemaVersion()
        precondition(version == 4)
        let initialMetadata = try database.loadVaultMetadata()
        precondition(initialMetadata == nil)

        let host = try database.addSSHHost(
            name: "密码库测试主机",
            host: "vault.example.com",
            username: "ops"
        )
        let secondHost = try database.addSSHHost(
            name: "删除凭据测试主机",
            host: "delete.example.com",
            username: "ops"
        )

        let iterations = VaultCrypto.minimumPBKDF2Iterations
        let salt = try VaultCrypto.generateSalt()
        let kek = try VaultCrypto.deriveKEK(
            masterPassword: "temporary test master password",
            salt: salt,
            iterations: iterations
        )
        let dek = try VaultCrypto.generateDEK()
        let wrapContext = VaultKeyWrapContext(
            formatVersion: VaultCrypto.currentFormatVersion,
            kdfAlgorithm: VaultCrypto.pbkdf2HMACSHA256,
            kdfIterations: iterations,
            salt: salt,
            keyVersion: 1
        )
        let wrapped = try VaultCrypto.wrapDEK(dek, usingKEK: kek, context: wrapContext)
        let metadataCreatedAt = Date()
        var metadata = VaultMetadataRecord(
            formatVersion: VaultCrypto.currentFormatVersion,
            kdfAlgorithm: VaultCrypto.pbkdf2HMACSHA256,
            kdfIterations: iterations,
            salt: salt,
            keyVersion: 1,
            wrappedKeyNonce: wrapped.nonce,
            wrappedKeyCiphertext: wrapped.ciphertext,
            wrappedKeyTag: wrapped.tag,
            createdAt: metadataCreatedAt,
            updatedAt: metadataCreatedAt
        )
        try database.createVaultMetadata(metadata)
        let createdMetadata = try XCTUnwrap(database.loadVaultMetadata())
        precondition(createdMetadata.formatVersion == metadata.formatVersion)
        precondition(createdMetadata.kdfAlgorithm == metadata.kdfAlgorithm)
        precondition(createdMetadata.kdfIterations == metadata.kdfIterations)
        precondition(createdMetadata.salt == metadata.salt)
        precondition(createdMetadata.keyVersion == 1)
        precondition(createdMetadata.wrappedKeyNonce == wrapped.nonce)
        precondition(createdMetadata.wrappedKeyCiphertext == wrapped.ciphertext)
        precondition(createdMetadata.wrappedKeyTag == wrapped.tag)
        precondition(datesMatch(createdMetadata.createdAt, metadataCreatedAt))

        let newSalt = try VaultCrypto.generateSalt()
        let newKEK = try VaultCrypto.deriveKEK(
            masterPassword: "rotated temporary master password",
            salt: newSalt,
            iterations: iterations + 1
        )
        let updatedWrapContext = VaultKeyWrapContext(
            formatVersion: VaultCrypto.currentFormatVersion,
            kdfAlgorithm: VaultCrypto.pbkdf2HMACSHA256,
            kdfIterations: iterations + 1,
            salt: newSalt,
            keyVersion: 2
        )
        let rewrapped = try VaultCrypto.wrapDEK(
            dek,
            usingKEK: newKEK,
            context: updatedWrapContext
        )
        metadata.kdfIterations = iterations + 1
        metadata.salt = newSalt
        metadata.keyVersion = 2
        metadata.wrappedKeyNonce = rewrapped.nonce
        metadata.wrappedKeyCiphertext = rewrapped.ciphertext
        metadata.wrappedKeyTag = rewrapped.tag
        try database.updateVaultMetadata(metadata)
        let updatedMetadata = try XCTUnwrap(database.loadVaultMetadata())
        precondition(updatedMetadata.kdfIterations == iterations + 1)
        precondition(updatedMetadata.salt == newSalt)
        precondition(updatedMetadata.keyVersion == 2)
        precondition(updatedMetadata.wrappedKeyCiphertext == rewrapped.ciphertext)
        precondition(
            updatedMetadata.updatedAt.timeIntervalSince(createdMetadata.updatedAt) >= 0
        )
        let unwrappedAfterUpdate = try VaultCrypto.unwrapDEK(
            from: VaultSealedBox(
                nonce: updatedMetadata.wrappedKeyNonce,
                ciphertext: updatedMetadata.wrappedKeyCiphertext,
                tag: updatedMetadata.wrappedKeyTag
            ),
            usingKEK: newKEK,
            context: updatedWrapContext
        )
        precondition(keyData(unwrappedAfterUpdate) == keyData(dek))

        let plaintextPassword = "Stage3.2.2-SQLite-Plaintext-Never-Stored-测试"
        let credentialID = UUID()
        let credentialContext = SSHCredentialAADContext(
            formatVersion: VaultCrypto.currentFormatVersion,
            credentialID: credentialID,
            sshHostID: host.id,
            keyVersion: 2
        )
        let sealed = try VaultCrypto.encryptSSHPassword(
            plaintextPassword,
            usingDEK: dek,
            context: credentialContext
        )
        var credential = SSHCredentialRecord(
            id: credentialID,
            sshHostID: host.id,
            formatVersion: VaultCrypto.currentFormatVersion,
            keyVersion: 2,
            nonce: sealed.nonce,
            ciphertext: sealed.ciphertext,
            tag: sealed.tag
        )
        try database.saveSSHCredential(credential)
        let storedCredential = try XCTUnwrap(
            database.loadSSHCredential(sshHostID: host.id)
        )
        precondition(storedCredential.id == credentialID)
        precondition(storedCredential.nonce == sealed.nonce)
        precondition(storedCredential.ciphertext == sealed.ciphertext)
        precondition(storedCredential.tag == sealed.tag)

        let replacementID = UUID()
        let replacementContext = SSHCredentialAADContext(
            formatVersion: VaultCrypto.currentFormatVersion,
            credentialID: replacementID,
            sshHostID: host.id,
            keyVersion: 2
        )
        let replacement = try VaultCrypto.encryptSSHPassword(
            "replacement-secret",
            usingDEK: dek,
            context: replacementContext
        )
        credential = SSHCredentialRecord(
            id: replacementID,
            sshHostID: host.id,
            formatVersion: VaultCrypto.currentFormatVersion,
            keyVersion: 2,
            nonce: replacement.nonce,
            ciphertext: replacement.ciphertext,
            tag: replacement.tag
        )
        try database.saveSSHCredential(credential)
        let credentialCount = try rawScalarInt(
            url: url,
            sql: "SELECT COUNT(*) FROM ssh_credentials WHERE ssh_host_id = '\(host.id.uuidString)';"
        )
        precondition(credentialCount == 1, "同一 SSH 主机只能存在一条凭据")
        let replacedCredential = try XCTUnwrap(
            database.loadSSHCredential(sshHostID: host.id)
        )
        precondition(replacedCredential.id == replacementID)
        precondition(replacedCredential.ciphertext == replacement.ciphertext)

        let databaseBytes = try Data(contentsOf: url)
        precondition(
            databaseBytes.range(of: Data(plaintextPassword.utf8)) == nil,
            "SQLite 文件中不得出现 SSH 明文密码"
        )
        precondition(
            databaseBytes.range(of: Data("replacement-secret".utf8)) == nil,
            "替换后的 SQLite 文件中不得出现 SSH 明文密码"
        )

        try assertRawSQLiteRejected(
            url: url,
            sql: """
            INSERT INTO ssh_credentials(
                id, ssh_host_id, format_version, key_version, nonce,
                ciphertext, tag, created_at, updated_at
            ) VALUES(
                '88888888-8888-8888-8888-888888888888',
                '\(host.id.uuidString)', 1, 2,
                x'000102030405060708090A0B',
                x'00',
                x'000102030405060708090A0B0C0D0E0F',
                0, 0
            );
            """
        )

        let secondCredentialID = UUID()
        let secondSealed = try VaultCrypto.encryptSSHPassword(
            "delete-me-secret",
            usingDEK: dek,
            context: SSHCredentialAADContext(
                formatVersion: VaultCrypto.currentFormatVersion,
                credentialID: secondCredentialID,
                sshHostID: secondHost.id,
                keyVersion: 2
            )
        )
        try database.saveSSHCredential(SSHCredentialRecord(
            id: secondCredentialID,
            sshHostID: secondHost.id,
            formatVersion: VaultCrypto.currentFormatVersion,
            keyVersion: 2,
            nonce: secondSealed.nonce,
            ciphertext: secondSealed.ciphertext,
            tag: secondSealed.tag
        ))
        try database.deleteSSHCredential(sshHostID: secondHost.id)
        let deletedCredential = try database.loadSSHCredential(
            sshHostID: secondHost.id
        )
        precondition(deletedCredential == nil)

        try database.deleteSSHHost(id: host.id)
        let cascadedCredential = try database.loadSSHCredential(
            sshHostID: host.id
        )
        precondition(cascadedCredential == nil, "删除 SSH 主机应级联删除加密凭据")
        let remainingCredentials = try rawScalarInt(
            url: url,
            sql: "SELECT COUNT(*) FROM ssh_credentials;"
        )
        precondition(remainingCredentials == 0)
    }

    private static func assertVaultDecryptFails(
        _ operation: () throws -> Void
    ) {
        do {
            try operation()
            preconditionFailure("认证失败场景不应成功解密")
        } catch let error as VaultCryptoError {
            precondition(error == .authenticationFailed)
        } catch {
            preconditionFailure("应返回 authenticationFailed，实际为：\(error)")
        }
    }

    private static func assertInvalidKDFParameters(
        _ operation: () throws -> Void
    ) {
        do {
            try operation()
            preconditionFailure("非法 KDF 参数不应被接受")
        } catch let error as VaultCryptoError {
            guard case .invalidParameters = error else {
                preconditionFailure("应返回 invalidParameters，实际为：\(error)")
            }
        } catch {
            preconditionFailure("应返回 VaultCryptoError，实际为：\(error)")
        }
    }

    private static func keyData(_ key: SymmetricKey) -> Data {
        key.withUnsafeBytes { Data($0) }
    }

    private static func flippingFirstByte(_ data: Data) -> Data {
        var bytes = [UInt8](data)
        precondition(!bytes.isEmpty)
        bytes[0] ^= 0x01
        return Data(bytes)
    }

    private static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    private static func datesMatch(_ lhs: Date, _ rhs: Date) -> Bool {
        abs(lhs.timeIntervalSince(rhs)) < 0.000_001
    }

    private static let legacyV1SchemaSQL = """
    CREATE TABLE device_groups (
        id TEXT PRIMARY KEY NOT NULL,
        name TEXT NOT NULL UNIQUE,
        sort_order INTEGER NOT NULL DEFAULT 0,
        is_expanded INTEGER NOT NULL DEFAULT 1
    );
    CREATE TABLE devices (
        address TEXT PRIMARY KEY NOT NULL,
        name TEXT NOT NULL,
        group_id TEXT REFERENCES device_groups(id) ON DELETE SET NULL,
        is_favorite INTEGER NOT NULL DEFAULT 0,
        last_connected_at REAL,
        notes TEXT NOT NULL DEFAULT '',
        sort_order INTEGER NOT NULL DEFAULT 0,
        created_at REAL NOT NULL
    );
    CREATE TABLE log_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        path TEXT NOT NULL UNIQUE,
        device_address TEXT NOT NULL,
        device_name TEXT NOT NULL,
        started_at REAL NOT NULL
    );
    CREATE INDEX idx_devices_group_sort
        ON devices(group_id, sort_order);
    """

    private static let legacyV1SchemaWithDataSQL = legacyV1SchemaSQL + """

    INSERT INTO device_groups(id, name, sort_order, is_expanded) VALUES
        ('11111111-1111-1111-1111-111111111111', '核心交换机', 0, 1),
        ('22222222-2222-2222-2222-222222222222', '接入交换机', 1, 1),
        ('33333333-3333-3333-3333-333333333333', '防火墙', 2, 1),
        ('44444444-4444-4444-4444-444444444444', '无线设备', 3, 1),
        ('55555555-5555-5555-5555-555555555555', '其他设备', 4, 1);
    INSERT INTO devices(
        address, name, group_id, is_favorite, last_connected_at,
        notes, sort_order, created_at
    ) VALUES(
        'AA:BB:CC:DD:EE:FF', '旧蓝牙设备',
        '11111111-1111-1111-1111-111111111111', 1, 1700000000.25,
        '旧备注', 7, 1690000000.5
    );
    INSERT INTO log_history(path, device_address, device_name, started_at)
    VALUES('/tmp/legacy.log', 'AA:BB:CC:DD:EE:FF', '旧蓝牙设备', 1700000001.75);
    """

    private static let legacyV2SchemaWithDataSQL = legacyV1SchemaWithDataSQL + """

    CREATE TABLE ssh_host_groups (
        id TEXT PRIMARY KEY NOT NULL,
        name TEXT NOT NULL UNIQUE,
        sort_order INTEGER NOT NULL DEFAULT 0,
        is_expanded INTEGER NOT NULL DEFAULT 1,
        created_at REAL NOT NULL,
        updated_at REAL NOT NULL
    );
    CREATE TABLE ssh_hosts (
        id TEXT PRIMARY KEY NOT NULL,
        name TEXT NOT NULL,
        host TEXT NOT NULL,
        port INTEGER NOT NULL DEFAULT 22 CHECK (port BETWEEN 1 AND 65535),
        username TEXT NOT NULL,
        group_id TEXT REFERENCES ssh_host_groups(id) ON DELETE SET NULL,
        notes TEXT NOT NULL DEFAULT '',
        sort_order INTEGER NOT NULL DEFAULT 0,
        is_enabled INTEGER NOT NULL DEFAULT 1 CHECK (is_enabled IN (0, 1)),
        created_at REAL NOT NULL,
        updated_at REAL NOT NULL,
        last_connected_at REAL
    );
    CREATE INDEX idx_ssh_hosts_group_sort
        ON ssh_hosts(group_id, sort_order);
    INSERT INTO ssh_host_groups(
        id, name, sort_order, is_expanded, created_at, updated_at
    ) VALUES(
        '66666666-6666-6666-6666-666666666666', '旧 SSH 分组', 0, 1,
        1700000000, 1700000000
    );
    INSERT INTO ssh_hosts(
        id, name, host, port, username, group_id, notes, sort_order,
        is_enabled, created_at, updated_at, last_connected_at
    ) VALUES(
        '77777777-7777-7777-7777-777777777777', '旧 SSH 主机',
        'legacy.example.com', 22, 'ops',
        '66666666-6666-6666-6666-666666666666', '', 0, 1,
        1700000000, 1700000000, NULL
    );
    PRAGMA user_version = 2;
    """

    private static let legacyV3SchemaWithDataSQL = legacyV2SchemaWithDataSQL + """

    CREATE TABLE app_vault_metadata (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        format_version INTEGER NOT NULL CHECK (format_version > 0),
        kdf_algorithm TEXT NOT NULL CHECK (length(kdf_algorithm) > 0),
        kdf_iterations INTEGER NOT NULL CHECK (kdf_iterations > 0),
        salt BLOB NOT NULL CHECK (length(salt) = 32),
        key_version INTEGER NOT NULL CHECK (key_version > 0),
        wrapped_key_nonce BLOB NOT NULL CHECK (length(wrapped_key_nonce) = 12),
        wrapped_key_ciphertext BLOB NOT NULL CHECK (length(wrapped_key_ciphertext) = 32),
        wrapped_key_tag BLOB NOT NULL CHECK (length(wrapped_key_tag) = 16),
        created_at REAL NOT NULL,
        updated_at REAL NOT NULL
    );
    CREATE TABLE ssh_credentials (
        id TEXT PRIMARY KEY NOT NULL,
        ssh_host_id TEXT NOT NULL UNIQUE
            REFERENCES ssh_hosts(id) ON DELETE CASCADE,
        format_version INTEGER NOT NULL CHECK (format_version > 0),
        key_version INTEGER NOT NULL CHECK (key_version > 0),
        nonce BLOB NOT NULL CHECK (length(nonce) = 12),
        ciphertext BLOB NOT NULL,
        tag BLOB NOT NULL CHECK (length(tag) = 16),
        created_at REAL NOT NULL,
        updated_at REAL NOT NULL
    );
    INSERT INTO app_vault_metadata(
        id, format_version, kdf_algorithm, kdf_iterations, salt,
        key_version, wrapped_key_nonce, wrapped_key_ciphertext,
        wrapped_key_tag, created_at, updated_at
    ) VALUES(
        1, 1, 'PBKDF2-HMAC-SHA256', 100000, zeroblob(32),
        1, zeroblob(12), zeroblob(32), zeroblob(16),
        1700000000, 1700000000
    );
    INSERT INTO ssh_credentials(
        id, ssh_host_id, format_version, key_version, nonce,
        ciphertext, tag, created_at, updated_at
    ) VALUES(
        '99999999-9999-9999-9999-999999999999',
        '77777777-7777-7777-7777-777777777777',
        1, 1, zeroblob(12), x'5A5A5A5A5A5A', zeroblob(16),
        1700000000, 1700000000
    );
    PRAGMA user_version = 3;
    """

    private static func openRawDatabase(
        url: URL,
        flags: Int32 = SQLITE_OPEN_READWRITE
    ) throws -> OpaquePointer {
        var handle: OpaquePointer?
        let code = sqlite3_open_v2(url.path, &handle, flags, nil)
        guard code == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "错误码 \(code)"
            if handle != nil {
                sqlite3_close(handle)
            }
            throw RawSQLiteError(message)
        }
        return handle
    }

    private static func createRawDatabase(url: URL, sql: String) throws {
        let handle = try openRawDatabase(
            url: url,
            flags: SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE
        )
        defer { sqlite3_close(handle) }
        try executeRawSQL(sql, on: handle)
    }

    private static func executeRawSQL(url: URL, sql: String) throws {
        let handle = try openRawDatabase(url: url, flags: SQLITE_OPEN_READWRITE)
        defer { sqlite3_close(handle) }
        try executeRawSQL(sql, on: handle)
    }

    private static func executeRawSQL(_ sql: String, on handle: OpaquePointer) throws {
        var errorMessage: UnsafeMutablePointer<CChar>?
        let code = sqlite3_exec(handle, sql, nil, nil, &errorMessage)
        guard code == SQLITE_OK else {
            let message = errorMessage.map { String(cString: $0) }
                ?? String(cString: sqlite3_errmsg(handle))
            if let errorMessage {
                sqlite3_free(errorMessage)
            }
            throw RawSQLiteError(message)
        }
    }

    private static func assertRawSQLiteRejected(url: URL, sql: String) throws {
        let handle = try openRawDatabase(url: url, flags: SQLITE_OPEN_READWRITE)
        defer { sqlite3_close(handle) }
        var errorMessage: UnsafeMutablePointer<CChar>?
        let code = sqlite3_exec(handle, sql, nil, nil, &errorMessage)
        if let errorMessage {
            sqlite3_free(errorMessage)
        }
        precondition(code == SQLITE_CONSTRAINT, "SQLite CHECK 约束应拒绝该写入")
    }

    private static func rawScalarInt(url: URL, sql: String) throws -> Int {
        let handle = try openRawDatabase(url: url, flags: SQLITE_OPEN_READONLY)
        defer { sqlite3_close(handle) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw RawSQLiteError(String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw RawSQLiteError(String(cString: sqlite3_errmsg(handle)))
        }
        return Int(sqlite3_column_int64(statement, 0))
    }

    private static func rawSchemaSnapshot(url: URL) throws -> [String] {
        let handle = try openRawDatabase(url: url, flags: SQLITE_OPEN_READONLY)
        defer { sqlite3_close(handle) }
        var statement: OpaquePointer?
        let sql = """
        SELECT type, name, rootpage, COALESCE(sql, '')
        FROM sqlite_master
        WHERE name NOT LIKE 'sqlite_%'
        ORDER BY type, name;
        """
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw RawSQLiteError(String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }
        var result: [String] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW {
                let type = String(cString: sqlite3_column_text(statement, 0))
                let name = String(cString: sqlite3_column_text(statement, 1))
                let rootPage = sqlite3_column_int64(statement, 2)
                let sqlText = String(cString: sqlite3_column_text(statement, 3))
                result.append("\(type)|\(name)|\(rootPage)|\(sqlText)")
                continue
            }
            guard code == SQLITE_DONE else {
                throw RawSQLiteError(String(cString: sqlite3_errmsg(handle)))
            }
            break
        }
        return result
    }

    private struct RawSQLiteError: LocalizedError {
        let message: String

        init(_ message: String) {
            self.message = message
        }

        var errorDescription: String? { message }
    }

    private static func testLogFolderStore(root: URL) throws {
        let suiteName = "PORTIXSmoke.LogFolderStore.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let defaultFolder = root.appendingPathComponent("Downloads", isDirectory: true)
        let customFolder = root.appendingPathComponent("CustomLogs", isDirectory: true)
        try FileManager.default.createDirectory(at: defaultFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: customFolder, withIntermediateDirectories: true)

        let store = LogFolderStore(defaults: defaults)
        precondition(
            store.load(defaultURL: defaultFolder).standardizedFileURL.path
                == defaultFolder.standardizedFileURL.path
        )

        try store.save(customFolder)
        let restored = store.load(defaultURL: defaultFolder)
        precondition(
            restored.resolvingSymlinksInPath().path
                == customFolder.resolvingSymlinksInPath().path
        )

        store.clear()
        precondition(
            store.load(defaultURL: defaultFolder).standardizedFileURL.path
                == defaultFolder.standardizedFileURL.path
        )
    }

    @MainActor
    private static func testLogger(root: URL) async throws {
        let logs = root.appendingPathComponent("Logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let logger = SessionLogger()
        let fileURL = try XCTUnwrap(logger.start(
            deviceName: "WF610Pro",
            deviceAddress: "AA:BB:CC:DD:EE:FF",
            folder: logs
        ))
        precondition(fileURL.pathExtension == "log")
        let generatedName = fileURL.deletingPathExtension().lastPathComponent
        precondition(generatedName.hasPrefix("WF610Pro_"))
        let generatedTimestamp = String(generatedName.dropFirst("WF610Pro_".count))
        let timestampCharacters = Array(generatedTimestamp)
        precondition(timestampCharacters.count == 15)
        precondition(timestampCharacters[8] == "_")
        let initialContent = try readLog(fileURL)
        precondition(initialContent.isEmpty)

        logger.recordOutput(
            Data("\u{1B}[32m[Server-Switch]\u{1B}[0m".utf8),
            timestamp: Date()
        )
        try await waitForLog(fileURL, toEqual: "[Server-Switch]")

        logger.recordInput(Data("display vers".utf8), timestamp: Date())
        logger.recordOutput(Data("display vers".utf8), timestamp: Date())
        logger.recordInput(Data([0x7F]), timestamp: Date())
        logger.recordOutput(Data("\u{08} \u{08}sion".utf8), timestamp: Date())
        let editedCommand = "[Server-Switch]display version"
        try await waitForLog(fileURL, toEqual: editedCommand)

        logger.recordInput(Data("\r\n".utf8), timestamp: Date())
        logger.recordOutput(Data("\r\n".utf8), timestamp: Date())
        let pagerSpaces = String(repeating: " ", count: 42)
        logger.recordOutput(Data(
            (
                "vlan 23\r\n" +
                " description XSKY\r\n" +
                " ---- More ----\u{1B}[42D" +
                pagerSpaces +
                "\u{1B}[42Dname MZ\r\n"
            ).utf8
        ), timestamp: Date())
        let afterPager = editedCommand + "\n" +
            "vlan 23\n" +
            " description XSKY\n" +
            "name MZ\n"
        try await waitForLog(fileURL, toEqual: afterPager)

        logger.recordInput(Data("Secret123\r\n".utf8), timestamp: Date())
        logger.recordOutput(Data("Secret123\r\n".utf8), timestamp: Date())
        logger.recordOutput(Data("Login successful\r\n".utf8), timestamp: Date())
        let beforePause = afterPager + "Secret123\nLogin successful\n"
        try await waitForLog(fileURL, toEqual: beforePause)

        logger.pause()
        logger.recordInput(Data("ignored\r\n".utf8), timestamp: Date())
        logger.recordOutput(Data("ignored\r\n".utf8), timestamp: Date())
        try await Task.sleep(for: .milliseconds(100))
        let pausedContent = try readLog(fileURL)
        precondition(pausedContent == beforePause)

        logger.resume()
        logger.recordOutput(Data("after-pause\r\n".utf8), timestamp: Date())
        let expected = beforePause + "after-pause\n"
        try await waitForLog(fileURL, toEqual: expected)
        logger.stop()
        try await Task.sleep(for: .milliseconds(80))

        let content = try readLog(fileURL)
        precondition(content == expected)
        precondition(!content.contains("HEX"))
        precondition(!content.contains("TX"))
        precondition(!content.contains("RX"))
        precondition(!content.contains("PORTIX Session Log"))
        precondition(!content.contains("\\r\\n"))
        precondition(!content.contains("\u{1B}"))
        precondition(!content.contains("<interactive input redacted>"))
        precondition(!content.contains("Transport:"))
        precondition(logger.recordCount >= 8)
        precondition(logger.lastError == nil)

        let alternateFolder = root.appendingPathComponent("AlternateLogs", isDirectory: true)
        try FileManager.default.createDirectory(
            at: alternateFolder,
            withIntermediateDirectories: true
        )
        let alternateURL = try XCTUnwrap(logger.start(
            deviceName: "WF610Pro",
            deviceAddress: "AA:BB:CC:DD:EE:FF",
            folder: alternateFolder
        ))
        precondition(alternateURL.deletingLastPathComponent().standardizedFileURL
            == alternateFolder.standardizedFileURL)
        logger.recordOutput(Data("alternate-folder\r\n".utf8), timestamp: Date())
        try await waitForLog(alternateURL, toEqual: "alternate-folder\n")
        logger.stop()
        try await Task.sleep(for: .milliseconds(80))
        let alternateContent = try readLog(alternateURL)
        precondition(alternateContent == "alternate-folder\n")
    }

    @MainActor
    private static func testTerminal() async {
        let terminal = TerminalEmulator()
        terminal.feed(Data("\u{1B}[31mERR\u{1B}[0m\r\nOK".utf8))
        try? await Task.sleep(for: .milliseconds(80))
        precondition(terminal.display.string.contains("ERR"))
        precondition(terminal.display.string.contains("OK"))
        precondition(terminal.cursorSnapshot == TerminalCursorSnapshot(
            lineIndex: 1,
            column: 2,
            utf16Offset: 6
        ))

        terminal.feed(Data("HEX-BYTES".utf8))
        try? await Task.sleep(for: .milliseconds(80))
        precondition(terminal.display.string == "ERR\nOKHEX-BYTES")
        precondition(!terminal.display.string.contains("48 45 58 2D 42 59 54 45 53"))
        precondition(terminal.cursorSnapshot.lineIndex == 1)
        precondition(terminal.cursorSnapshot.column == 11)
        precondition(terminal.cursorSnapshot.utf16Offset == 15)

        terminal.feed(Data("\u{1B}[?1h\u{1B}[?25l".utf8))
        try? await Task.sleep(for: .milliseconds(80))
        precondition(terminal.applicationCursorKeys)
        precondition(!terminal.isCursorVisible)
        terminal.feed(Data("\u{1B}[?1l\u{1B}[?25h".utf8))
        try? await Task.sleep(for: .milliseconds(80))
        precondition(!terminal.applicationCursorKeys)
        precondition(terminal.isCursorVisible)

        let found = terminal.findNext(query: "ERR")
        precondition(found)
        precondition(terminal.selectedRange.length == 3)

        terminal.clear()
        precondition(terminal.display.length == 0)
        precondition(terminal.cursorSnapshot.utf16Offset == 0)
        precondition(terminal.findNext(query: "ERR") == false)

        let editor = TerminalEmulator()
        editor.feed(Data("abc\rXY\u{08}Z".utf8))
        try? await Task.sleep(for: .milliseconds(80))
        precondition(editor.display.string == "XZc")
        precondition(editor.cursorSnapshot.column == 2)
        precondition(editor.cursorSnapshot.utf16Offset == 2)

        let repeatedCR = TerminalEmulator()
        repeatedCR.feed(Data("prompt\r\r\nprompt".utf8))
        try? await Task.sleep(for: .milliseconds(80))
        precondition(repeatedCR.screenText == "prompt\nprompt")
        precondition(repeatedCR.display.string == "prompt\nprompt")
        precondition(repeatedCR.cursorSnapshot == TerminalCursorSnapshot(
            lineIndex: 1,
            column: 6,
            utf16Offset: 13
        ))
    }

    private static func testTerminalInput() {
        let configuration = TerminalInputConfiguration.console
        precondition(
            TerminalInputEncoder.bytes(for: .returnKey, configuration: configuration)
                == Data([0x0D, 0x0A])
        )
        precondition(TerminalInputEncoder.bytes(for: .tab) == Data([0x09]))
        precondition(
            TerminalInputEncoder.bytes(for: .backspace, configuration: configuration)
                == Data([0x7F])
        )
        precondition(TerminalInputEncoder.bytes(for: .escape) == Data([0x1B]))
        precondition(TerminalInputEncoder.controlByte(for: "c") == 0x03)
        precondition(TerminalInputEncoder.controlByte(for: "D") == 0x04)
        precondition(TerminalInputEncoder.controlByte(for: "z") == 0x1A)
        precondition(
            TerminalInputEncoder.bytes(for: .arrow(.up)) == Data([0x1B, 0x5B, 0x41])
        )
        precondition(
            TerminalInputEncoder.bytes(for: .arrow(.down)) == Data([0x1B, 0x5B, 0x42])
        )
        precondition(
            TerminalInputEncoder.bytes(for: .arrow(.right)) == Data([0x1B, 0x5B, 0x43])
        )
        precondition(
            TerminalInputEncoder.bytes(for: .arrow(.left)) == Data([0x1B, 0x5B, 0x44])
        )
        precondition(
            TerminalInputEncoder.bytes(
                for: .arrow(.up),
                applicationCursorKeys: true
            ) == Data([0x1B, 0x4F, 0x41])
        )
        precondition(
            TerminalInputEncoder.pastedBytes(from: "one\r\ntwo\rthree\n", configuration: configuration)
                == Data("one\r\ntwo\r\nthree\r\n".utf8)
        )
    }

    @MainActor
    private static func testTerminalCanvasInputAndClipboard() {
        let textView = TerminalCanvasTextView()
        var clipboard = ""
        textView.readClipboardString = { clipboard }
        textView.writeClipboardString = { clipboard = $0 }
        textView.isEditable = false
        textView.isSelectable = true

        var sent: [Data] = []
        textView.configure(
            cursor: .origin,
            applicationCursorKeys: false,
            remoteCursorVisible: true,
            inputEnabled: true,
            inputConfiguration: .ssh
        ) { data in
            sent.append(data)
        }

        func keyEvent(
            characters: String,
            keyCode: UInt16,
            modifiers: NSEvent.ModifierFlags = []
        ) -> NSEvent {
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: modifiers,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                characters: characters,
                charactersIgnoringModifiers: characters,
                isARepeat: false,
                keyCode: keyCode
            )!
        }

        textView.keyDown(with: keyEvent(characters: "\r", keyCode: 36))
        precondition(
            sent.last == Data([0x0D]),
            "SSH 终端回车必须只发送单个 CR"
        )
        textView.keyDown(with: keyEvent(characters: "\r", keyCode: 76))
        precondition(sent.count == 2)
        precondition(
            sent.last == Data([0x0D]),
            "Keypad Enter 必须与主键盘 Return 使用相同的会话回车映射"
        )

        clipboard = "one\r\ntwo"
        let pasteEvent = keyEvent(
            characters: "v",
            keyCode: 9,
            modifiers: .command
        )
        precondition(pasteEvent.type == .keyDown)
        precondition(pasteEvent.charactersIgnoringModifiers == "v")
        precondition(textView.performKeyEquivalent(with: pasteEvent))
        precondition(
            sent.last == Data("one\rtwo".utf8),
            "SSH 终端粘贴必须沿用会话输入配置"
        )

        textView.textStorage?.setAttributedString(
            NSAttributedString(string: "copy-me")
        )
        textView.setSelectedRange(NSRange(location: 0, length: 7))
        let copyEvent = keyEvent(
            characters: "c",
            keyCode: 8,
            modifiers: .command
        )
        precondition(textView.performKeyEquivalent(with: copyEvent))
        precondition(clipboard == "copy-me")

        let copyItem = NSMenuItem(
            title: "Copy",
            action: #selector(NSText.copy(_:)),
            keyEquivalent: ""
        )
        let pasteItem = NSMenuItem(
            title: "Paste",
            action: #selector(NSText.paste(_:)),
            keyEquivalent: ""
        )
        precondition(textView.validateUserInterfaceItem(copyItem))
        precondition(textView.validateUserInterfaceItem(pasteItem))

        textView.configure(
            cursor: .origin,
            applicationCursorKeys: false,
            remoteCursorVisible: true,
            inputEnabled: false,
            inputConfiguration: .ssh
        ) { _ in }
        precondition(!textView.validateUserInterfaceItem(pasteItem))
        precondition(!textView.performKeyEquivalent(with: pasteEvent))
    }

    private static func testRemoteConnectionDraft() {
        var draft = RemoteConnectionDraft()
        precondition(draft.selectedProtocol == .ssh)
        precondition(draft.portText == "22")
        precondition(draft.parsedPort == 22)
        precondition(!draft.canConnect, "空主机地址不能连接")

        draft.portText = "2222"
        draft.selectProtocol(.telnet)
        precondition(draft.portText == "23")
        precondition(draft.parsedPort == 23)

        draft.portText = "2323"
        draft.selectProtocol(.telnet)
        precondition(draft.portText == "2323", "重复选择同一协议不应覆盖手动端口")

        draft.selectProtocol(.ssh)
        precondition(draft.portText == "22")

        draft.portText = "0"
        precondition(!draft.isPortValid)
        draft.portText = "65536"
        precondition(!draft.isPortValid)
        draft.portText = "65535"
        precondition(draft.isPortValid)
        draft.host = "  switch.example.com  "
        precondition(draft.trimmedHost == "switch.example.com")
        precondition(draft.canConnect)
    }

    @MainActor
    private static func testTerminalTransportModels() {
        let bluetoothCapabilities = TerminalTransportCapabilities.bluetooth
        precondition(bluetoothCapabilities.kind == .bluetooth)
        precondition(!bluetoothCapabilities.supportsResize)
        precondition(bluetoothCapabilities.inputConfiguration == .console)

        let sshCapabilities = TerminalTransportCapabilities.ssh
        precondition(sshCapabilities.kind == .ssh)
        precondition(sshCapabilities.supportsResize)
        precondition(sshCapabilities.inputConfiguration == .ssh)
        precondition(
            TerminalInputEncoder.bytes(for: .returnKey, configuration: .ssh)
                == Data([0x0D])
        )
        precondition(
            TerminalInputEncoder.pastedBytes(from: "one\r\ntwo", configuration: .ssh)
                == Data("one\rtwo".utf8)
        )

        let request = TerminalConnectionRequest.bluetoothSPP(
            address: "AA:BB:CC:DD:EE:FF",
            name: "WF610Pro"
        )
        let resolving = BluetoothTerminalTransportAdapter.map(.resolvingSDP, request: request)
        guard case .connecting(.discoveringServices(let resolvingDetail)) = resolving else {
            preconditionFailure("resolvingSDP 应映射为服务发现阶段")
        }
        precondition(resolvingDetail.title.contains("SPP"))

        let fallback = BluetoothTerminalTransportAdapter.map(
            .openingRFCOMM(channelID: 1, compatibilityFallback: true),
            request: request
        )
        guard case .connecting(.openingChannel(let openingDetail)) = fallback else {
            preconditionFailure("openingRFCOMM 应映射为打开通道阶段")
        }
        precondition(openingDetail.channelIdentifier == 1)
        precondition(openingDetail.usesCompatibilityFallback)
        precondition(openingDetail.badge == "SDP 回退")

        let connected = BluetoothTerminalTransportAdapter.map(
            .connected(channelID: 3, mtu: 512, compatibilityFallback: false),
            request: request
        )
        guard case .connected(let info) = connected else {
            preconditionFailure("connected 应保留连接摘要")
        }
        precondition(info.kind == .bluetooth)
        precondition(info.endpoint == "AA:BB:CC:DD:EE:FF")
        precondition(info.channelIdentifier == 3)
        precondition(info.mtu == 512)
        precondition(info.title == "RFCOMM 已连接")

        let failed = BluetoothTerminalTransportAdapter.map(
            .failed("RFCOMM 打开失败"),
            request: request
        )
        guard case .failed(let failure) = failed else {
            preconditionFailure("failed 应保留蓝牙错误信息")
        }
        precondition(failure.category == .connection)
        precondition(failure.message == "RFCOMM 打开失败")

        let disconnected = BluetoothTerminalTransportAdapter.map(.disconnected, request: request)
        precondition(disconnected == .disconnected)

        let adapter = BluetoothTerminalTransportAdapter()
        precondition(!adapter.canReconnect)
        precondition(!adapter.send(Data([0x41])), "未连接时蓝牙发送应返回 false")
        adapter.resize(columns: 100, rows: 30)
        adapter.reconnect()
        adapter.disconnect()
    }

    @MainActor
    private static func testTerminalTheme() {
        let aqua = NSAppearance(named: .aqua)!
        let dark = NSAppearance(named: .darkAqua)!
        let lightBackground = resolved(TerminalTheme.background, in: aqua)
        let darkBackground = resolved(TerminalTheme.background, in: dark)
        let lightForeground = resolved(TerminalTheme.foreground, in: aqua)
        let darkForeground = resolved(TerminalTheme.foreground, in: dark)
        let lightWorkspace = resolved(TerminalTheme.workspaceBackground, in: aqua)
        let darkWorkspace = resolved(TerminalTheme.workspaceBackground, in: dark)
        let lightAnsiGreen = resolved(TerminalTheme.ansi(.brightGreen), in: aqua)
        let darkAnsiGreen = resolved(TerminalTheme.ansi(.brightGreen), in: dark)

        precondition(rgbHex(lightBackground) == 0xFCFDFB)
        precondition(rgbHex(darkBackground) == 0x070908)
        precondition(rgbHex(lightForeground) == 0x1B221E)
        precondition(rgbHex(darkForeground) == 0xD7DDD9)
        precondition(rgbHex(lightWorkspace) == 0xEEF0EC)
        precondition(rgbHex(darkWorkspace) == 0x0B0D0C)
        precondition(rgbHex(lightAnsiGreen) == 0x347300)
        precondition(rgbHex(darkAnsiGreen) == 0xA3E635)
        precondition(PortixThemeMode.system.preferredColorScheme == nil)
        precondition(PortixThemeMode.system.appearance == nil)
        precondition(PortixThemeMode.light.preferredColorScheme == .light)
        precondition(PortixThemeMode.dark.preferredColorScheme == .dark)
        precondition(
            rgbHex(PortixPalette.lightHighContrast.nsColor(.background)) == 0xE2E6DF
        )
        precondition(
            rgbHex(PortixPalette.darkHighContrast.nsColor(.background)) == 0x050706
        )
    }

    private static func rgbHex(_ color: NSColor) -> UInt32 {
        let resolved = color.usingColorSpace(.sRGB)!
        let red = UInt32(round(resolved.redComponent * 255))
        let green = UInt32(round(resolved.greenComponent * 255))
        let blue = UInt32(round(resolved.blueComponent * 255))
        return (red << 16) | (green << 8) | blue
    }

    @MainActor
    private static func testTerminalColorAttributes() async {
        let terminal = TerminalEmulator()
        let output = [
            "\u{1B}[0mDEFAULT ",
            "\u{1B}[31mRED ",
            "\u{1B}[32mGREEN ",
            "\u{1B}[33mYELLOW ",
            "\u{1B}[34mBLUE ",
            "\u{1B}[35mMAGENTA ",
            "\u{1B}[36mCYAN ",
            "\u{1B}[37mWHITE ",
            "\u{1B}[30mBLACK ",
            "\u{1B}[1;91mBOLD ",
            "\u{1B}[44;93mBG ",
            "\u{1B}[0;38;5;196mINDEX196 ",
            "\u{1B}[38;5;46mINDEX46 ",
            "\u{1B}[48;5;21mINDEXBG ",
            "\u{1B}[38;2;12;34;56mRGB ",
            "\u{1B}[48;2;78;90;123mRGBBG ",
            "\u{1B}[0mRESET\r\n",
            "\u{1B}[31m中文\u{1B}[32m123\u{1B}[0m"
        ].joined()
        terminal.feed(Data(output.utf8))
        try? await Task.sleep(for: .milliseconds(80))

        let display = terminal.display
        let aqua = NSAppearance(named: .aqua)!
        let dark = NSAppearance(named: .darkAqua)!

        func range(of token: String) -> NSRange {
            let found = (display.string as NSString).range(of: token)
            precondition(found.location != NSNotFound, "缺少颜色测试文本：\(token)")
            return found
        }

        func foreground(_ token: String, in appearance: NSAppearance) -> UInt32 {
            let color = display.attribute(
                .foregroundColor,
                at: range(of: token).location,
                effectiveRange: nil
            ) as! NSColor
            return rgbHex(resolved(color, in: appearance))
        }

        func background(_ token: String, in appearance: NSAppearance) -> UInt32? {
            guard let color = display.attribute(
                .backgroundColor,
                at: range(of: token).location,
                effectiveRange: nil
            ) as? NSColor else {
                return nil
            }
            return rgbHex(resolved(color, in: appearance))
        }

        func expected(_ color: TerminalColor, in appearance: NSAppearance) -> UInt32 {
            rgbHex(resolved(TerminalTheme.ansi(color), in: appearance))
        }

        let defaultLight = rgbHex(resolved(TerminalTheme.foreground, in: aqua))
        let defaultDark = rgbHex(resolved(TerminalTheme.foreground, in: dark))
        precondition(defaultLight == 0x1B221E)
        precondition(defaultDark == 0xD7DDD9)
        precondition(foreground("DEFAULT", in: aqua) == defaultLight)
        precondition(foreground("DEFAULT", in: dark) == defaultDark)

        let namedColors: [(String, TerminalColor)] = [
            ("RED", .red),
            ("GREEN", .green),
            ("YELLOW", .yellow),
            ("BLUE", .blue),
            ("MAGENTA", .magenta),
            ("CYAN", .cyan),
            ("WHITE", .white),
            ("BLACK", .black),
            ("BOLD", .brightRed),
            ("BG", .brightYellow),
            ("中文", .red),
            ("123", .green)
        ]
        for (token, color) in namedColors {
            precondition(
                foreground(token, in: aqua) == expected(color, in: aqua),
                "浅色主题 \(token) ANSI 前景色不匹配"
            )
            precondition(
                foreground(token, in: dark) == expected(color, in: dark),
                "深色主题 \(token) ANSI 前景色不匹配"
            )
        }

        let boldFont = display.attribute(
            .font,
            at: range(of: "BOLD").location,
            effectiveRange: nil
        ) as? NSFont
        precondition(boldFont == TerminalTheme.boldFont)

        precondition(background("BG", in: aqua) == expected(.blue, in: aqua))
        precondition(background("BG", in: dark) == expected(.blue, in: dark))
        precondition(background("DEFAULT", in: aqua) == nil)

        for appearance in [aqua, dark] {
            precondition(foreground("INDEX196", in: appearance) == 0xFF0000)
            precondition(foreground("INDEX46", in: appearance) == 0x00FF00)
            precondition(foreground("RGB", in: appearance) == 0x0C2238)
            precondition(foreground("RGBBG", in: appearance) == 0x0C2238)
            precondition(background("INDEXBG", in: appearance) == 0x0000FF)
            precondition(background("RGBBG", in: appearance) == 0x4E5A7B)
            precondition(background("RESET", in: appearance) == nil)
            precondition(foreground("RESET", in: appearance) == (
                appearance === aqua ? defaultLight : defaultDark
            ))
        }

        terminal.feed(Data("\r\nNEW \u{1B}[35mTAIL".utf8))
        try? await Task.sleep(for: .milliseconds(80))
        let appended = terminal.display
        func appendedForeground(_ token: String, in appearance: NSAppearance) -> UInt32 {
            let found = (appended.string as NSString).range(of: token)
            precondition(found.location != NSNotFound)
            let color = appended.attribute(
                .foregroundColor,
                at: found.location,
                effectiveRange: nil
            ) as! NSColor
            return rgbHex(resolved(color, in: appearance))
        }
        precondition(appendedForeground("NEW", in: aqua) == defaultLight)
        precondition(appendedForeground("NEW", in: dark) == defaultDark)
        precondition(appendedForeground("TAIL", in: aqua) == expected(.magenta, in: aqua))
        precondition(appendedForeground("TAIL", in: dark) == expected(.magenta, in: dark))
    }

    @MainActor
    private static func resolved(_ color: NSColor, in appearance: NSAppearance) -> NSColor {
        var resolvedColor: NSColor?
        appearance.performAsCurrentDrawingAppearance {
            resolvedColor = color.usingColorSpace(.sRGB)
        }
        return resolvedColor!
    }

    @MainActor
    private static func testScrollCoordinator() async {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 220))
        scrollView.hasVerticalScroller = true
        scrollView.contentView.postsBoundsChangedNotifications = true

        let textView = TerminalCanvasTextView()
        textView.frame = NSRect(x: 0, y: 0, width: 420, height: 220)
        textView.isEditable = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.string = (0..<600)
            .map { "line \($0) — PORTIX scroll coordinator" }
            .joined(separator: "\n")

        if let container = textView.textContainer,
           let layoutManager = textView.layoutManager {
            layoutManager.ensureLayout(for: container)
            let used = layoutManager.usedRect(for: container)
            textView.setFrameSize(NSSize(
                width: max(420, used.width + 32),
                height: max(220, used.height + 28)
            ))
        }
        scrollView.documentView = textView
        scrollView.layoutSubtreeIfNeeded()

        var scrollState = TerminalScrollState.following
        let binding = Binding(
            get: { scrollState },
            set: { scrollState = $0 }
        )
        let coordinator = TerminalTextView.Coordinator()
        coordinator.attach(
            scrollView: scrollView,
            textView: textView,
            scrollState: binding
        )

        coordinator.scrollToBottom(scrollView)
        await Task.yield()
        precondition(scrollView.contentView.bounds.origin.y > 0)

        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        await Task.yield()
        precondition(scrollState == .detached, "手动向上滚动后应暂停自动跟随")

        coordinator.scrollToBottom(scrollView)
        await Task.yield()
        precondition(scrollState == .following, "回到底部后应恢复自动跟随")

        scrollState = .paused
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        await Task.yield()
        precondition(scrollState == .paused, "显式暂停不应被滚动手势解除")
        coordinator.scrollToBottom(scrollView)
        await Task.yield()
        precondition(scrollState == .paused, "暂停状态下到达底部仍应等待恢复显示")
        withExtendedLifetime(coordinator) {}
    }

    private enum SmokeError: Error {
        case missing(String)
    }

    private static func readLog(_ url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    private static func waitForLog(
        _ url: URL,
        toEqual expected: String
    ) async throws {
        for _ in 0..<30 {
            if try readLog(url) == expected {
                return
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        let actual = try readLog(url)
        precondition(
            actual == expected,
            "日志内容不匹配\nexpected: \(expected.debugDescription)\nactual: \(actual.debugDescription)"
        )
    }

    private static func XCTUnwrap<T>(_ value: T?) throws -> T {
        guard let value else { throw SmokeError.missing("测试值不存在") }
        return value
    }
}
