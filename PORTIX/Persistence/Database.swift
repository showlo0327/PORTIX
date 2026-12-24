import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

enum DatabaseError: LocalizedError {
    case open(String)
    case prepare(String)
    case execute(String)
    case encode(String)
    case notFound(String)
    case validation(String)
    case invalidSchema(String)
    case unsupportedSchemaVersion(current: Int, supported: Int)
    case migration(
        fromVersion: Int,
        toVersion: Int,
        reason: String,
        rollbackFailure: String?
    )

    var errorDescription: String? {
        switch self {
        case .open(let message): return "无法打开数据库：\(message)"
        case .prepare(let message): return "无法准备数据库语句：\(message)"
        case .execute(let message): return "数据库执行失败：\(message)"
        case .encode(let message): return "无法编码数据：\(message)"
        case .notFound(let message): return message
        case .validation(let message): return "数据校验失败：\(message)"
        case .invalidSchema(let message):
            return "数据库结构无法识别：\(message)"
        case .unsupportedSchemaVersion(let current, let supported):
            return "数据库版本 \(current) 高于当前支持的版本 \(supported)，请升级应用后再打开。"
        case .migration(let fromVersion, let toVersion, let reason, let rollbackFailure):
            let rollbackText: String
            if let rollbackFailure {
                rollbackText = "；回滚失败：\(rollbackFailure)"
            } else {
                rollbackText = "；事务已回滚"
            }
            return "数据库迁移 v\(fromVersion) → v\(toVersion) 失败：\(reason)\(rollbackText)"
        }
    }
}

struct DatabaseTransactionFailure: Error {
    let originalDescription: String
    let rollbackDescription: String
}

final class Database {
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    let fileURL: URL

    init(fileURL: URL, migrations: [DatabaseMigration]? = nil) throws {
        self.fileURL = fileURL
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        if sqlite3_open_v2(
            fileURL.path,
            &db,
            SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX,
            nil
        ) != SQLITE_OK {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "未知错误"
            sqlite3_close(db)
            db = nil
            throw DatabaseError.open(message)
        }

        try execute("PRAGMA foreign_keys = ON;")
        do {
            let resolvedMigrations = migrations ?? DatabaseMigrator.registeredMigrations
            try DatabaseMigrator(
                database: self,
                migrations: resolvedMigrations
            ).migrate()
        } catch {
            sqlite3_close(db)
            db = nil
            throw error
        }
    }

    deinit {
        if db != nil {
            sqlite3_close(db)
        }
    }

    private func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private func check(_ code: Int32, operation: String) throws {
        guard code == SQLITE_OK || code == SQLITE_DONE || code == SQLITE_ROW else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "错误码 \(code)"
            throw DatabaseError.execute("\(operation)：\(message)")
        }
    }

    private func check(_ code: Int32, on handle: OpaquePointer, operation: String) throws {
        guard code == SQLITE_OK || code == SQLITE_DONE || code == SQLITE_ROW else {
            let message = String(cString: sqlite3_errmsg(handle))
            throw DatabaseError.execute("\(operation)：\(message)")
        }
    }

    func executeSQL(_ sql: String, on handle: OpaquePointer) throws {
        let code = sqlite3_exec(handle, sql, nil, nil, nil)
        try check(code, on: handle, operation: sql)
    }

    private func execute(_ sql: String) throws {
        try withLock {
            guard let db else {
                throw DatabaseError.open("数据库连接已关闭")
            }
            try executeSQL(sql, on: db)
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        let code = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard code == SQLITE_OK, let statement else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "错误码 \(code)"
            throw DatabaseError.prepare(message)
        }
        return statement
    }

    func prepareSQL(_ sql: String, on handle: OpaquePointer) throws -> OpaquePointer {
        var statement: OpaquePointer?
        let code = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard code == SQLITE_OK, let statement else {
            let message = String(cString: sqlite3_errmsg(handle))
            throw DatabaseError.prepare(message)
        }
        return statement
    }

    func withSQLiteConnection<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
        try withLock {
            guard let db else {
                throw DatabaseError.open("数据库连接已关闭")
            }
            return try body(db)
        }
    }

    /// Runs all statements and the migration version update in one
    /// BEGIN IMMEDIATE transaction on the owning connection.
    func withExclusiveTransaction<T>(
        operation: String,
        _ body: (OpaquePointer) throws -> T
    ) throws -> T {
        try withSQLiteConnection { handle in
            try executeSQL("BEGIN IMMEDIATE;", on: handle)

            let value: T
            do {
                value = try body(handle)
            } catch {
                try rollbackTransaction(after: error, on: handle)
                throw error
            }

            do {
                try executeSQL("COMMIT;", on: handle)
            } catch {
                try rollbackTransaction(after: error, on: handle)
                throw error
            }
            return value
        }
    }

    private func rollbackTransaction(
        after originalError: Error,
        on handle: OpaquePointer
    ) throws {
        do {
            try executeSQL("ROLLBACK;", on: handle)
        } catch let rollbackError {
            throw DatabaseTransactionFailure(
                originalDescription: Self.describe(originalError),
                rollbackDescription: Self.describe(rollbackError)
            )
        }
    }

    static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription {
            return description
        }
        return String(describing: error)
    }

    private func bind(_ value: String, to index: Int32, in statement: OpaquePointer) {
        sqlite3_bind_text(statement, index, value, -1, sqliteTransient)
    }

    private func bind(_ value: String?, to index: Int32, in statement: OpaquePointer) {
        if let value {
            bind(value, to: index, in: statement)
        } else {
            sqlite3_bind_null(statement, index)
        }
    }

    private func columnString(_ statement: OpaquePointer, _ index: Int32) -> String {
        guard let pointer = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: pointer)
    }

    private func columnOptionalString(_ statement: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else { return nil }
        return String(cString: sqlite3_column_text(statement, index))
    }

    func createSchema(on handle: OpaquePointer) throws {
        try executeSQL(
            """
            CREATE TABLE IF NOT EXISTS device_groups (
                id TEXT PRIMARY KEY NOT NULL,
                name TEXT NOT NULL UNIQUE,
                sort_order INTEGER NOT NULL DEFAULT 0,
                is_expanded INTEGER NOT NULL DEFAULT 1
            );
            CREATE TABLE IF NOT EXISTS devices (
                address TEXT PRIMARY KEY NOT NULL,
                name TEXT NOT NULL,
                group_id TEXT REFERENCES device_groups(id) ON DELETE SET NULL,
                is_favorite INTEGER NOT NULL DEFAULT 0,
                last_connected_at REAL,
                notes TEXT NOT NULL DEFAULT '',
                sort_order INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS log_history (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                path TEXT NOT NULL UNIQUE,
                device_address TEXT NOT NULL,
                device_name TEXT NOT NULL,
                started_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_devices_group_sort
                ON devices(group_id, sort_order);
            """,
            on: handle
        )
    }

    static func createSSHSchema(on handle: OpaquePointer) throws {
        let code = sqlite3_exec(
            handle,
            """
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
            """,
            nil,
            nil,
            nil
        )
        guard code == SQLITE_OK else {
            throw DatabaseError.execute(
                "创建 SSH 数据库结构：\(String(cString: sqlite3_errmsg(handle)))"
            )
        }
    }

    static func addSSHHostFavoriteColumn(on handle: OpaquePointer) throws {
        let code = sqlite3_exec(
            handle,
            """
            ALTER TABLE ssh_hosts
            ADD COLUMN is_favorite INTEGER NOT NULL DEFAULT 0
            CHECK (is_favorite IN (0, 1));
            """,
            nil,
            nil,
            nil
        )
        guard code == SQLITE_OK else {
            throw DatabaseError.execute(
                "添加 SSH 主机收藏字段失败：\(String(cString: sqlite3_errmsg(handle)))"
            )
        }
    }

    static func createVaultSchema(on handle: OpaquePointer) throws {
        let code = sqlite3_exec(
            handle,
            """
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
            """,
            nil,
            nil,
            nil
        )
        guard code == SQLITE_OK else {
            throw DatabaseError.execute(
                "创建密码库数据库结构：\(String(cString: sqlite3_errmsg(handle)))"
            )
        }
    }

    func seedDefaultGroups(on handle: OpaquePointer) throws {
        let countStatement = try prepareSQL(
            "SELECT COUNT(*) FROM device_groups;",
            on: handle
        )
        defer { sqlite3_finalize(countStatement) }
        try check(
            sqlite3_step(countStatement),
            on: handle,
            operation: "统计默认分组"
        )
        let existing = Int(sqlite3_column_int64(countStatement, 0))
        guard existing == 0 else { return }

        let insertStatement = try prepareSQL(
            "INSERT INTO device_groups(id, name, sort_order, is_expanded) VALUES(?, ?, ?, ?);",
            on: handle
        )
        defer { sqlite3_finalize(insertStatement) }

        let names = ["核心交换机", "接入交换机", "防火墙", "无线设备", "其他设备"]
        for (index, name) in names.enumerated() {
            sqlite3_reset(insertStatement)
            sqlite3_clear_bindings(insertStatement)
            bind(UUID().uuidString, to: 1, in: insertStatement)
            bind(name, to: 2, in: insertStatement)
            sqlite3_bind_int64(insertStatement, 3, Int64(index))
            sqlite3_bind_int(insertStatement, 4, 1)
            try check(
                sqlite3_step(insertStatement),
                on: handle,
                operation: "创建默认分组 \(name)"
            )
        }
    }

    func schemaVersion() throws -> Int {
        try withSQLiteConnection { handle in
            try DatabaseMigrator.readUserVersion(on: handle)
        }
    }

    func loadGroups() throws -> [DeviceGroup] {
        try withLock {
            let statement = try prepare(
                "SELECT id, name, sort_order, is_expanded FROM device_groups ORDER BY sort_order, name;"
            )
            defer { sqlite3_finalize(statement) }
            var groups: [DeviceGroup] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                guard
                    let id = UUID(uuidString: columnString(statement, 0))
                else { continue }
                groups.append(
                    DeviceGroup(
                        id: id,
                        name: columnString(statement, 1),
                        sortOrder: Int(sqlite3_column_int64(statement, 2)),
                        isExpanded: sqlite3_column_int64(statement, 3) != 0
                    )
                )
            }
            return groups
        }
    }

    func addGroup(name: String, sortOrder: Int? = nil) throws -> DeviceGroup {
        try withLock {
            let order: Int
            if let sortOrder {
                order = sortOrder
            } else {
                let statement = try prepare(
                    "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM device_groups;"
                )
                defer { sqlite3_finalize(statement) }
                try check(sqlite3_step(statement), operation: "计算分组顺序")
                order = Int(sqlite3_column_int64(statement, 0))
            }

            let group = DeviceGroup(
                id: UUID(),
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                sortOrder: order,
                isExpanded: true
            )
            let statement = try prepare(
                "INSERT INTO device_groups(id, name, sort_order, is_expanded) VALUES(?, ?, ?, ?);"
            )
            defer { sqlite3_finalize(statement) }
            bind(group.id.uuidString, to: 1, in: statement)
            bind(group.name, to: 2, in: statement)
            sqlite3_bind_int64(statement, 3, Int64(group.sortOrder))
            sqlite3_bind_int(statement, 4, group.isExpanded ? 1 : 0)
            try check(sqlite3_step(statement), operation: "新增分组")
            return group
        }
    }

    func renameGroup(id: UUID, name: String) throws {
        try withLock {
            let statement = try prepare("UPDATE device_groups SET name = ? WHERE id = ?;")
            defer { sqlite3_finalize(statement) }
            bind(name.trimmingCharacters(in: .whitespacesAndNewlines), to: 1, in: statement)
            bind(id.uuidString, to: 2, in: statement)
            try check(sqlite3_step(statement), operation: "重命名分组")
            guard sqlite3_changes(db) > 0 else { throw DatabaseError.notFound("分组不存在") }
        }
    }

    func setGroupExpanded(id: UUID, isExpanded: Bool) throws {
        try withLock {
            let statement = try prepare("UPDATE device_groups SET is_expanded = ? WHERE id = ?;")
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int(statement, 1, isExpanded ? 1 : 0)
            bind(id.uuidString, to: 2, in: statement)
            try check(sqlite3_step(statement), operation: "更新分组展开状态")
        }
    }

    func updateGroupSortOrder(id: UUID, sortOrder: Int) throws {
        try withLock {
            let statement = try prepare(
                "UPDATE device_groups SET sort_order = ? WHERE id = ?;"
            )
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int64(statement, 1, Int64(sortOrder))
            bind(id.uuidString, to: 2, in: statement)
            try check(sqlite3_step(statement), operation: "更新分组排序")
            guard sqlite3_changes(db) > 0 else {
                throw DatabaseError.notFound("分组不存在")
            }
        }
    }

    func deleteGroup(id: UUID) throws {
        try withLock {
            try execute("BEGIN IMMEDIATE TRANSACTION;")
            do {
                let fallbackStatement = try prepare(
                    "SELECT id FROM device_groups WHERE name = '其他设备' AND id != ? LIMIT 1;"
                )
                bind(id.uuidString, to: 1, in: fallbackStatement)
                var fallbackID: String?
                if sqlite3_step(fallbackStatement) == SQLITE_ROW {
                    fallbackID = columnString(fallbackStatement, 0)
                }
                sqlite3_finalize(fallbackStatement)

                let moveStatement = try prepare(
                    "UPDATE devices SET group_id = ? WHERE group_id = ?;"
                )
                defer { sqlite3_finalize(moveStatement) }
                bind(fallbackID, to: 1, in: moveStatement)
                bind(id.uuidString, to: 2, in: moveStatement)
                try check(sqlite3_step(moveStatement), operation: "迁移分组设备")

                let deleteStatement = try prepare("DELETE FROM device_groups WHERE id = ?;")
                defer { sqlite3_finalize(deleteStatement) }
                bind(id.uuidString, to: 1, in: deleteStatement)
                try check(sqlite3_step(deleteStatement), operation: "删除分组")
                try execute("COMMIT;")
            } catch {
                try? execute("ROLLBACK;")
                throw error
            }
        }
    }

    func loadDevices() throws -> [DeviceRecord] {
        try withLock {
            let statement = try prepare(
                """
                SELECT address, name, group_id, is_favorite, last_connected_at,
                       notes, sort_order, created_at
                FROM devices
                ORDER BY group_id, sort_order, name;
                """
            )
            defer { sqlite3_finalize(statement) }
            var devices: [DeviceRecord] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                let lastConnected: Date?
                if sqlite3_column_type(statement, 4) == SQLITE_NULL {
                    lastConnected = nil
                } else {
                    lastConnected = Date(timeIntervalSince1970: sqlite3_column_double(statement, 4))
                }
                devices.append(
                    DeviceRecord(
                        address: columnString(statement, 0),
                        name: columnString(statement, 1),
                        groupID: columnOptionalString(statement, 2).flatMap(UUID.init(uuidString:)),
                        isFavorite: sqlite3_column_int64(statement, 3) != 0,
                        lastConnectedAt: lastConnected,
                        notes: columnString(statement, 5),
                        sortOrder: Int(sqlite3_column_int64(statement, 6)),
                        createdAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 7))
                    )
                )
            }
            return devices
        }
    }

    func saveDevice(_ device: DeviceRecord) throws {
        try withLock {
            let statement = try prepare(
                """
                INSERT INTO devices(
                    address, name, group_id, is_favorite, last_connected_at,
                    notes, sort_order, created_at
                ) VALUES(?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(address) DO UPDATE SET
                    name = excluded.name,
                    group_id = excluded.group_id,
                    is_favorite = excluded.is_favorite,
                    last_connected_at = excluded.last_connected_at,
                    notes = excluded.notes,
                    sort_order = excluded.sort_order;
                """
            )
            defer { sqlite3_finalize(statement) }
            bind(device.address, to: 1, in: statement)
            bind(device.name, to: 2, in: statement)
            bind(device.groupID?.uuidString, to: 3, in: statement)
            sqlite3_bind_int(statement, 4, device.isFavorite ? 1 : 0)
            if let last = device.lastConnectedAt {
                sqlite3_bind_double(statement, 5, last.timeIntervalSince1970)
            } else {
                sqlite3_bind_null(statement, 5)
            }
            bind(device.notes, to: 6, in: statement)
            sqlite3_bind_int64(statement, 7, Int64(device.sortOrder))
            sqlite3_bind_double(statement, 8, device.createdAt.timeIntervalSince1970)
            try check(sqlite3_step(statement), operation: "保存设备")
        }
    }

    func addDevice(name: String, address: String, groupID: UUID?) throws -> DeviceRecord {
        try withLock {
            guard let normalizedAddress = BluetoothAddress.normalize(address) else {
                throw DatabaseError.encode("蓝牙地址格式应为 AA:BB:CC:DD:EE:FF")
            }
            let orderStatement = try prepare(
                "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM devices WHERE group_id IS ?;"
            )
            defer { sqlite3_finalize(orderStatement) }
            bind(groupID?.uuidString, to: 1, in: orderStatement)
            try check(sqlite3_step(orderStatement), operation: "计算设备顺序")
            let order = Int(sqlite3_column_int64(orderStatement, 0))

            let device = DeviceRecord(
                address: normalizedAddress,
                name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? normalizedAddress
                    : name.trimmingCharacters(in: .whitespacesAndNewlines),
                groupID: groupID,
                isFavorite: false,
                lastConnectedAt: nil,
                notes: "",
                sortOrder: order,
                createdAt: Date()
            )
            try saveDevice(device)
            return device
        }
    }

    func deleteDevice(address: String) throws {
        try withLock {
            let statement = try prepare("DELETE FROM devices WHERE address = ?;")
            defer { sqlite3_finalize(statement) }
            bind(address, to: 1, in: statement)
            try check(sqlite3_step(statement), operation: "删除设备")
        }
    }

    func moveDevice(address: String, toGroup groupID: UUID?, before targetAddress: String?) throws {
        try withLock {
            try execute("BEGIN IMMEDIATE TRANSACTION;")
            do {
                var devices = try loadDevices()
                guard let moved = devices.first(where: { $0.address == address }) else {
                    throw DatabaseError.notFound("设备不存在")
                }
                devices.removeAll { $0.address == address }

                var destination = devices.filter { $0.groupID == groupID }
                if let targetAddress, let index = destination.firstIndex(where: { $0.address == targetAddress }) {
                    var updated = moved
                    updated.groupID = groupID
                    destination.insert(updated, at: index)
                } else {
                    var updated = moved
                    updated.groupID = groupID
                    destination.append(updated)
                }

                for (index, device) in destination.enumerated() {
                    var ordered = device
                    ordered.sortOrder = index
                    try saveDevice(ordered)
                }
                try execute("COMMIT;")
            } catch {
                try? execute("ROLLBACK;")
                throw error
            }
        }
    }

    func setFavorite(address: String, isFavorite: Bool) throws {
        try withLock {
            let statement = try prepare("UPDATE devices SET is_favorite = ? WHERE address = ?;")
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int(statement, 1, isFavorite ? 1 : 0)
            bind(address, to: 2, in: statement)
            try check(sqlite3_step(statement), operation: "更新收藏状态")
        }
    }

    func updateLastConnected(address: String, date: Date) throws {
        try withLock {
            let statement = try prepare(
                "UPDATE devices SET last_connected_at = ? WHERE address = ?;"
            )
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_double(statement, 1, date.timeIntervalSince1970)
            bind(address, to: 2, in: statement)
            try check(sqlite3_step(statement), operation: "更新最近连接时间")
        }
    }

    func insertLogHistory(
        path: String,
        deviceAddress: String,
        deviceName: String,
        startedAt: Date
    ) throws {
        try withLock {
            let statement = try prepare(
                """
                INSERT INTO log_history(path, device_address, device_name, started_at)
                VALUES(?, ?, ?, ?)
                ON CONFLICT(path) DO UPDATE SET
                    device_address = excluded.device_address,
                    device_name = excluded.device_name,
                    started_at = excluded.started_at;
                """
            )
            defer { sqlite3_finalize(statement) }
            bind(path, to: 1, in: statement)
            bind(deviceAddress, to: 2, in: statement)
            bind(deviceName, to: 3, in: statement)
            sqlite3_bind_double(statement, 4, startedAt.timeIntervalSince1970)
            try check(sqlite3_step(statement), operation: "记录日志历史")
        }
    }

    func loadLogHistory() throws -> [LogHistoryEntry] {
        try withLock {
            let statement = try prepare(
                """
                SELECT id, path, device_address, device_name, started_at
                FROM log_history ORDER BY started_at DESC;
                """
            )
            defer { sqlite3_finalize(statement) }
            var entries: [LogHistoryEntry] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                entries.append(
                    LogHistoryEntry(
                        id: sqlite3_column_int64(statement, 0),
                        path: columnString(statement, 1),
                        deviceAddress: columnString(statement, 2),
                        deviceName: columnString(statement, 3),
                        startedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 4))
                    )
                )
            }
            return entries
        }
    }

    // MARK: - SSH host groups

    func addSSHHostGroup(
        name: String,
        sortOrder: Int = 0,
        isExpanded: Bool = true
    ) throws -> SSHHostGroupRecord {
        try validateSSHHostGroupName(name)
        return try withLock {
            let now = Date()
            let group = SSHHostGroupRecord(
                id: UUID(),
                name: name,
                sortOrder: sortOrder,
                isExpanded: isExpanded,
                createdAt: now,
                updatedAt: now
            )
            let statement = try prepare(
                """
                INSERT INTO ssh_host_groups(
                    id, name, sort_order, is_expanded, created_at, updated_at
                ) VALUES(?, ?, ?, ?, ?, ?);
                """
            )
            defer { sqlite3_finalize(statement) }
            bind(group.id.uuidString, to: 1, in: statement)
            bind(group.name, to: 2, in: statement)
            sqlite3_bind_int64(statement, 3, Int64(group.sortOrder))
            sqlite3_bind_int(statement, 4, group.isExpanded ? 1 : 0)
            sqlite3_bind_double(statement, 5, group.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(statement, 6, group.updatedAt.timeIntervalSince1970)
            try check(sqlite3_step(statement), operation: "新增 SSH 分组")
            return group
        }
    }

    func loadSSHHostGroups() throws -> [SSHHostGroupRecord] {
        try withLock {
            let statement = try prepare(
                """
                SELECT id, name, sort_order, is_expanded, created_at, updated_at
                FROM ssh_host_groups ORDER BY sort_order, name;
                """
            )
            defer { sqlite3_finalize(statement) }
            var groups: [SSHHostGroupRecord] = []
            while true {
                let code = sqlite3_step(statement)
                if code == SQLITE_ROW {
                    guard let id = UUID(uuidString: columnString(statement, 0)) else {
                        continue
                    }
                    groups.append(
                        SSHHostGroupRecord(
                            id: id,
                            name: columnString(statement, 1),
                            sortOrder: Int(sqlite3_column_int64(statement, 2)),
                            isExpanded: sqlite3_column_int64(statement, 3) != 0,
                            createdAt: Date(
                                timeIntervalSince1970: sqlite3_column_double(statement, 4)
                            ),
                            updatedAt: Date(
                                timeIntervalSince1970: sqlite3_column_double(statement, 5)
                            )
                        )
                    )
                    continue
                }
                guard code == SQLITE_DONE else {
                    try check(code, operation: "查询 SSH 分组")
                    break
                }
                break
            }
            return groups
        }
    }

    func renameSSHHostGroup(id: UUID, name: String) throws {
        try validateSSHHostGroupName(name)
        try withLock {
            let statement = try prepare(
                "UPDATE ssh_host_groups SET name = ?, updated_at = ? WHERE id = ?;"
            )
            defer { sqlite3_finalize(statement) }
            bind(name, to: 1, in: statement)
            sqlite3_bind_double(statement, 2, Date().timeIntervalSince1970)
            bind(id.uuidString, to: 3, in: statement)
            try check(sqlite3_step(statement), operation: "重命名 SSH 分组")
            guard sqlite3_changes(db) > 0 else {
                throw DatabaseError.notFound("SSH 分组不存在")
            }
        }
    }

    func updateSSHHostGroupSortOrder(id: UUID, sortOrder: Int) throws {
        try withLock {
            let statement = try prepare(
                "UPDATE ssh_host_groups SET sort_order = ?, updated_at = ? WHERE id = ?;"
            )
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int64(statement, 1, Int64(sortOrder))
            sqlite3_bind_double(statement, 2, Date().timeIntervalSince1970)
            bind(id.uuidString, to: 3, in: statement)
            try check(sqlite3_step(statement), operation: "更新 SSH 分组排序")
            guard sqlite3_changes(db) > 0 else {
                throw DatabaseError.notFound("SSH 分组不存在")
            }
        }
    }

    func setSSHHostGroupExpanded(id: UUID, isExpanded: Bool) throws {
        try withLock {
            let statement = try prepare(
                "UPDATE ssh_host_groups SET is_expanded = ?, updated_at = ? WHERE id = ?;"
            )
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int(statement, 1, isExpanded ? 1 : 0)
            sqlite3_bind_double(statement, 2, Date().timeIntervalSince1970)
            bind(id.uuidString, to: 3, in: statement)
            try check(sqlite3_step(statement), operation: "更新 SSH 分组展开状态")
            guard sqlite3_changes(db) > 0 else {
                throw DatabaseError.notFound("SSH 分组不存在")
            }
        }
    }

    func deleteSSHHostGroup(id: UUID) throws {
        try withLock {
            let statement = try prepare("DELETE FROM ssh_host_groups WHERE id = ?;")
            defer { sqlite3_finalize(statement) }
            bind(id.uuidString, to: 1, in: statement)
            try check(sqlite3_step(statement), operation: "删除 SSH 分组")
            guard sqlite3_changes(db) > 0 else {
                throw DatabaseError.notFound("SSH 分组不存在")
            }
        }
    }

    // MARK: - SSH hosts

    func addSSHHost(
        name: String,
        host: String,
        port: Int = 22,
        username: String,
        groupID: UUID? = nil,
        notes: String = "",
        sortOrder: Int = 0,
        isFavorite: Bool = false,
        isEnabled: Bool = true
    ) throws -> SSHHostRecord {
        try validateSSHHost(
            name: name,
            host: host,
            port: port,
            username: username
        )
        return try withLock {
            let now = Date()
            let record = SSHHostRecord(
                id: UUID(),
                name: name,
                host: host,
                port: port,
                username: username,
                groupID: groupID,
                notes: notes,
                sortOrder: sortOrder,
                isFavorite: isFavorite,
                isEnabled: isEnabled,
                createdAt: now,
                updatedAt: now,
                lastConnectedAt: nil
            )
            let statement = try prepare(
                """
                INSERT INTO ssh_hosts(
                    id, name, host, port, username, group_id, notes,
                    sort_order, is_favorite, is_enabled,
                    created_at, updated_at, last_connected_at
                ) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """
            )
            defer { sqlite3_finalize(statement) }
            bind(record.id.uuidString, to: 1, in: statement)
            bind(record.name, to: 2, in: statement)
            bind(record.host, to: 3, in: statement)
            sqlite3_bind_int64(statement, 4, Int64(record.port))
            bind(record.username, to: 5, in: statement)
            bind(record.groupID?.uuidString, to: 6, in: statement)
            bind(record.notes, to: 7, in: statement)
            sqlite3_bind_int64(statement, 8, Int64(record.sortOrder))
            sqlite3_bind_int(statement, 9, record.isFavorite ? 1 : 0)
            sqlite3_bind_int(statement, 10, record.isEnabled ? 1 : 0)
            sqlite3_bind_double(statement, 11, record.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(statement, 12, record.updatedAt.timeIntervalSince1970)
            sqlite3_bind_null(statement, 13)
            try check(sqlite3_step(statement), operation: "新增 SSH 主机")
            return record
        }
    }

    func loadSSHHosts() throws -> [SSHHostRecord] {
        try withLock {
            let statement = try prepare(
                """
                SELECT id, name, host, port, username, group_id, notes,
                       sort_order, is_favorite, is_enabled,
                       created_at, updated_at, last_connected_at
                FROM ssh_hosts ORDER BY group_id, sort_order, name;
                """
            )
            defer { sqlite3_finalize(statement) }
            var hosts: [SSHHostRecord] = []
            while true {
                let code = sqlite3_step(statement)
                if code == SQLITE_ROW {
                    if let record = readSSHHost(from: statement) {
                        hosts.append(record)
                    }
                    continue
                }
                guard code == SQLITE_DONE else {
                    try check(code, operation: "查询 SSH 主机")
                    break
                }
                break
            }
            return hosts
        }
    }

    func loadSSHHost(id: UUID) throws -> SSHHostRecord? {
        try withLock {
            let statement = try prepare(
                """
                SELECT id, name, host, port, username, group_id, notes,
                       sort_order, is_favorite, is_enabled,
                       created_at, updated_at, last_connected_at
                FROM ssh_hosts WHERE id = ? LIMIT 1;
                """
            )
            defer { sqlite3_finalize(statement) }
            bind(id.uuidString, to: 1, in: statement)
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW {
                return readSSHHost(from: statement)
            }
            guard code == SQLITE_DONE else {
                try check(code, operation: "按 ID 查询 SSH 主机")
                return nil
            }
            return nil
        }
    }

    func updateSSHHost(_ record: SSHHostRecord) throws {
        try validateSSHHost(
            name: record.name,
            host: record.host,
            port: record.port,
            username: record.username
        )
        try withLock {
            let statement = try prepare(
                """
                UPDATE ssh_hosts SET
                    name = ?, host = ?, port = ?, username = ?, group_id = ?,
                    notes = ?, sort_order = ?, is_favorite = ?, is_enabled = ?,
                    updated_at = ?, last_connected_at = ?
                WHERE id = ?;
                """
            )
            defer { sqlite3_finalize(statement) }
            bind(record.name, to: 1, in: statement)
            bind(record.host, to: 2, in: statement)
            sqlite3_bind_int64(statement, 3, Int64(record.port))
            bind(record.username, to: 4, in: statement)
            bind(record.groupID?.uuidString, to: 5, in: statement)
            bind(record.notes, to: 6, in: statement)
            sqlite3_bind_int64(statement, 7, Int64(record.sortOrder))
            sqlite3_bind_int(statement, 8, record.isFavorite ? 1 : 0)
            sqlite3_bind_int(statement, 9, record.isEnabled ? 1 : 0)
            sqlite3_bind_double(statement, 10, Date().timeIntervalSince1970)
            if let lastConnectedAt = record.lastConnectedAt {
                sqlite3_bind_double(
                    statement,
                    11,
                    lastConnectedAt.timeIntervalSince1970
                )
            } else {
                sqlite3_bind_null(statement, 11)
            }
            bind(record.id.uuidString, to: 12, in: statement)
            try check(sqlite3_step(statement), operation: "修改 SSH 主机")
            guard sqlite3_changes(db) > 0 else {
                throw DatabaseError.notFound("SSH 主机不存在")
            }
        }
    }

    func deleteSSHHost(id: UUID) throws {
        try withLock {
            let statement = try prepare("DELETE FROM ssh_hosts WHERE id = ?;")
            defer { sqlite3_finalize(statement) }
            bind(id.uuidString, to: 1, in: statement)
            try check(sqlite3_step(statement), operation: "删除 SSH 主机")
            guard sqlite3_changes(db) > 0 else {
                throw DatabaseError.notFound("SSH 主机不存在")
            }
        }
    }

    func updateSSHHostGroup(id: UUID, groupID: UUID?) throws {
        try updateSSHHostField(
            id: id,
            sql: "UPDATE ssh_hosts SET group_id = ?, updated_at = ? WHERE id = ?;",
            operation: "更新 SSH 主机分组"
        ) { statement in
            self.bind(groupID?.uuidString, to: 1, in: statement)
        }
    }

    func updateSSHHostSortOrder(id: UUID, sortOrder: Int) throws {
        try updateSSHHostField(
            id: id,
            sql: "UPDATE ssh_hosts SET sort_order = ?, updated_at = ? WHERE id = ?;",
            operation: "更新 SSH 主机排序"
        ) { statement in
            sqlite3_bind_int64(statement, 1, Int64(sortOrder))
        }
    }

    func setSSHHostEnabled(id: UUID, isEnabled: Bool) throws {
        try updateSSHHostField(
            id: id,
            sql: "UPDATE ssh_hosts SET is_enabled = ?, updated_at = ? WHERE id = ?;",
            operation: "更新 SSH 主机启用状态"
        ) { statement in
            sqlite3_bind_int(statement, 1, isEnabled ? 1 : 0)
        }
    }

    func setSSHHostFavorite(id: UUID, isFavorite: Bool) throws {
        try updateSSHHostField(
            id: id,
            sql: "UPDATE ssh_hosts SET is_favorite = ?, updated_at = ? WHERE id = ?;",
            operation: "更新 SSH 主机收藏状态"
        ) { statement in
            sqlite3_bind_int(statement, 1, isFavorite ? 1 : 0)
        }
    }

    func updateSSHHostLastConnected(id: UUID, date: Date?) throws {
        try withLock {
            let statement = try prepare(
                "UPDATE ssh_hosts SET last_connected_at = ?, updated_at = ? WHERE id = ?;"
            )
            defer { sqlite3_finalize(statement) }
            if let date {
                sqlite3_bind_double(statement, 1, date.timeIntervalSince1970)
            } else {
                sqlite3_bind_null(statement, 1)
            }
            sqlite3_bind_double(statement, 2, Date().timeIntervalSince1970)
            bind(id.uuidString, to: 3, in: statement)
            try check(sqlite3_step(statement), operation: "更新 SSH 主机最近连接时间")
            guard sqlite3_changes(db) > 0 else {
                throw DatabaseError.notFound("SSH 主机不存在")
            }
        }
    }

    private func readSSHHost(from statement: OpaquePointer) -> SSHHostRecord? {
        guard let id = UUID(uuidString: columnString(statement, 0)) else {
            return nil
        }
        let lastConnectedAt: Date?
        if sqlite3_column_type(statement, 12) == SQLITE_NULL {
            lastConnectedAt = nil
        } else {
            lastConnectedAt = Date(
                timeIntervalSince1970: sqlite3_column_double(statement, 12)
            )
        }
        return SSHHostRecord(
            id: id,
            name: columnString(statement, 1),
            host: columnString(statement, 2),
            port: Int(sqlite3_column_int64(statement, 3)),
            username: columnString(statement, 4),
            groupID: columnOptionalString(statement, 5).flatMap(UUID.init(uuidString:)),
            notes: columnString(statement, 6),
            sortOrder: Int(sqlite3_column_int64(statement, 7)),
            isFavorite: sqlite3_column_int64(statement, 8) != 0,
            isEnabled: sqlite3_column_int64(statement, 9) != 0,
            createdAt: Date(
                timeIntervalSince1970: sqlite3_column_double(statement, 10)
            ),
            updatedAt: Date(
                timeIntervalSince1970: sqlite3_column_double(statement, 11)
            ),
            lastConnectedAt: lastConnectedAt
        )
    }

    private func updateSSHHostField(
        id: UUID,
        sql: String,
        operation: String,
        bindValue: (OpaquePointer) -> Void
    ) throws {
        try withLock {
            let statement = try prepare(sql)
            defer { sqlite3_finalize(statement) }
            bindValue(statement)
            sqlite3_bind_double(statement, 2, Date().timeIntervalSince1970)
            bind(id.uuidString, to: 3, in: statement)
            try check(sqlite3_step(statement), operation: operation)
            guard sqlite3_changes(db) > 0 else {
                throw DatabaseError.notFound("SSH 主机不存在")
            }
        }
    }

    private func validateSSHHostGroupName(_ name: String) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DatabaseError.validation("SSH 分组名称不能为空")
        }
    }

    private func validateSSHHost(
        name: String,
        host: String,
        port: Int,
        username: String
    ) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DatabaseError.validation("SSH 主机名称不能为空")
        }
        guard !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DatabaseError.validation("SSH 主机地址不能为空")
        }
        guard (1...65_535).contains(port) else {
            throw DatabaseError.validation("SSH 端口必须在 1 至 65535 之间")
        }
        guard !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DatabaseError.validation("SSH 用户名不能为空")
        }
    }

    // MARK: - Password vault metadata and encrypted SSH credentials

    func loadVaultMetadata() throws -> VaultMetadataRecord? {
        try withLock {
            let statement = try prepare(
                """
                SELECT id, format_version, kdf_algorithm, kdf_iterations, salt,
                       key_version, wrapped_key_nonce, wrapped_key_ciphertext,
                       wrapped_key_tag, created_at, updated_at
                FROM app_vault_metadata WHERE id = 1 LIMIT 1;
                """
            )
            defer { sqlite3_finalize(statement) }
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW {
                return VaultMetadataRecord(
                    id: sqlite3_column_int64(statement, 0),
                    formatVersion: Int(sqlite3_column_int64(statement, 1)),
                    kdfAlgorithm: columnString(statement, 2),
                    kdfIterations: Int(sqlite3_column_int64(statement, 3)),
                    salt: columnData(statement, 4),
                    keyVersion: Int(sqlite3_column_int64(statement, 5)),
                    wrappedKeyNonce: columnData(statement, 6),
                    wrappedKeyCiphertext: columnData(statement, 7),
                    wrappedKeyTag: columnData(statement, 8),
                    createdAt: Date(
                        timeIntervalSince1970: sqlite3_column_double(statement, 9)
                    ),
                    updatedAt: Date(
                        timeIntervalSince1970: sqlite3_column_double(statement, 10)
                    )
                )
            }
            guard code == SQLITE_DONE else {
                try check(code, operation: "读取密码库元数据")
                return nil
            }
            return nil
        }
    }

    func createVaultMetadata(_ metadata: VaultMetadataRecord) throws {
        try validateVaultMetadata(metadata)
        try withLock {
            let statement = try prepare(
                """
                INSERT INTO app_vault_metadata(
                    id, format_version, kdf_algorithm, kdf_iterations, salt,
                    key_version, wrapped_key_nonce, wrapped_key_ciphertext,
                    wrapped_key_tag, created_at, updated_at
                ) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """
            )
            defer { sqlite3_finalize(statement) }
            bindVaultMetadata(metadata, to: statement)
            try check(sqlite3_step(statement), operation: "创建密码库元数据")
        }
    }

    func updateVaultMetadata(_ metadata: VaultMetadataRecord) throws {
        try validateVaultMetadata(metadata)
        try withLock {
            let statement = try prepare(
                """
                UPDATE app_vault_metadata SET
                    format_version = ?, kdf_algorithm = ?, kdf_iterations = ?,
                    salt = ?, key_version = ?, wrapped_key_nonce = ?,
                    wrapped_key_ciphertext = ?, wrapped_key_tag = ?, updated_at = ?
                WHERE id = ?;
                """
            )
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int64(statement, 1, Int64(metadata.formatVersion))
            bind(metadata.kdfAlgorithm, to: 2, in: statement)
            sqlite3_bind_int64(statement, 3, Int64(metadata.kdfIterations))
            bind(metadata.salt, to: 4, in: statement)
            sqlite3_bind_int64(statement, 5, Int64(metadata.keyVersion))
            bind(metadata.wrappedKeyNonce, to: 6, in: statement)
            bind(metadata.wrappedKeyCiphertext, to: 7, in: statement)
            bind(metadata.wrappedKeyTag, to: 8, in: statement)
            sqlite3_bind_double(statement, 9, Date().timeIntervalSince1970)
            sqlite3_bind_int64(statement, 10, metadata.id)
            try check(sqlite3_step(statement), operation: "更新密码库元数据")
            guard sqlite3_changes(db) > 0 else {
                throw DatabaseError.notFound("密码库元数据不存在")
            }
        }
    }

    /// Replaces only the password-derived wrapping of the existing DEK.
    /// The compare-and-swap predicate and update execute in one immediate
    /// transaction, so a failed or stale write leaves the previous wrapping
    /// and all SSH credential ciphertext untouched.
    func replaceVaultKeyWrap(
        _ replacement: VaultMetadataRecord,
        expected: VaultMetadataRecord
    ) throws {
        try validateVaultMetadata(replacement)
        try validateVaultMetadata(expected)
        guard replacement.id == expected.id,
              replacement.formatVersion == expected.formatVersion,
              replacement.kdfAlgorithm == expected.kdfAlgorithm,
              replacement.kdfIterations == expected.kdfIterations,
              replacement.keyVersion == expected.keyVersion,
              replacement.createdAt == expected.createdAt else {
            throw DatabaseError.validation("密码库密钥更新参数不一致")
        }

        try withExclusiveTransaction(operation: "更新密码库主密钥包装") { handle in
            let statement = try prepareSQL(
                """
                UPDATE app_vault_metadata SET
                    format_version = ?, kdf_algorithm = ?, kdf_iterations = ?,
                    salt = ?, key_version = ?, wrapped_key_nonce = ?,
                    wrapped_key_ciphertext = ?, wrapped_key_tag = ?, updated_at = ?
                WHERE id = ?
                  AND format_version = ? AND kdf_algorithm = ?
                  AND kdf_iterations = ? AND salt = ? AND key_version = ?
                  AND wrapped_key_nonce = ? AND wrapped_key_ciphertext = ?
                  AND wrapped_key_tag = ?;
                """,
                on: handle
            )
            defer { sqlite3_finalize(statement) }

            sqlite3_bind_int64(statement, 1, Int64(replacement.formatVersion))
            bind(replacement.kdfAlgorithm, to: 2, in: statement)
            sqlite3_bind_int64(statement, 3, Int64(replacement.kdfIterations))
            bind(replacement.salt, to: 4, in: statement)
            sqlite3_bind_int64(statement, 5, Int64(replacement.keyVersion))
            bind(replacement.wrappedKeyNonce, to: 6, in: statement)
            bind(replacement.wrappedKeyCiphertext, to: 7, in: statement)
            bind(replacement.wrappedKeyTag, to: 8, in: statement)
            sqlite3_bind_double(
                statement,
                9,
                replacement.updatedAt.timeIntervalSince1970
            )
            sqlite3_bind_int64(statement, 10, Int64(expected.id))
            sqlite3_bind_int64(statement, 11, Int64(expected.formatVersion))
            bind(expected.kdfAlgorithm, to: 12, in: statement)
            sqlite3_bind_int64(statement, 13, Int64(expected.kdfIterations))
            bind(expected.salt, to: 14, in: statement)
            sqlite3_bind_int64(statement, 15, Int64(expected.keyVersion))
            bind(expected.wrappedKeyNonce, to: 16, in: statement)
            bind(expected.wrappedKeyCiphertext, to: 17, in: statement)
            bind(expected.wrappedKeyTag, to: 18, in: statement)

            try check(
                sqlite3_step(statement),
                on: handle,
                operation: "更新密码库主密钥包装"
            )
            guard sqlite3_changes(handle) == 1 else {
                throw DatabaseError.validation(
                    "密码库密钥信息已发生变化，请重新尝试。"
                )
            }
        }
    }

    func saveSSHCredential(_ credential: SSHCredentialRecord) throws {
        try validateSSHCredential(credential)
        try withLock {
            let statement = try prepare(
                """
                INSERT INTO ssh_credentials(
                    id, ssh_host_id, format_version, key_version, nonce,
                    ciphertext, tag, created_at, updated_at
                ) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(ssh_host_id) DO UPDATE SET
                    id = excluded.id,
                    format_version = excluded.format_version,
                    key_version = excluded.key_version,
                    nonce = excluded.nonce,
                    ciphertext = excluded.ciphertext,
                    tag = excluded.tag,
                    updated_at = excluded.updated_at;
                """
            )
            defer { sqlite3_finalize(statement) }
            bind(credential.id.uuidString, to: 1, in: statement)
            bind(credential.sshHostID.uuidString, to: 2, in: statement)
            sqlite3_bind_int64(statement, 3, Int64(credential.formatVersion))
            sqlite3_bind_int64(statement, 4, Int64(credential.keyVersion))
            bind(credential.nonce, to: 5, in: statement)
            bind(credential.ciphertext, to: 6, in: statement)
            bind(credential.tag, to: 7, in: statement)
            sqlite3_bind_double(statement, 8, credential.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(statement, 9, credential.updatedAt.timeIntervalSince1970)
            try check(sqlite3_step(statement), operation: "保存 SSH 加密凭据")
        }
    }

    func loadSSHCredential(sshHostID: UUID) throws -> SSHCredentialRecord? {
        try withLock {
            let statement = try prepare(
                """
                SELECT id, ssh_host_id, format_version, key_version, nonce,
                       ciphertext, tag, created_at, updated_at
                FROM ssh_credentials WHERE ssh_host_id = ? LIMIT 1;
                """
            )
            defer { sqlite3_finalize(statement) }
            bind(sshHostID.uuidString, to: 1, in: statement)
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW {
                guard let id = UUID(uuidString: columnString(statement, 0)),
                      let hostID = UUID(uuidString: columnString(statement, 1)) else {
                    throw DatabaseError.invalidSchema("SSH 加密凭据包含无效 UUID")
                }
                return SSHCredentialRecord(
                    id: id,
                    sshHostID: hostID,
                    formatVersion: Int(sqlite3_column_int64(statement, 2)),
                    keyVersion: Int(sqlite3_column_int64(statement, 3)),
                    nonce: columnData(statement, 4),
                    ciphertext: columnData(statement, 5),
                    tag: columnData(statement, 6),
                    createdAt: Date(
                        timeIntervalSince1970: sqlite3_column_double(statement, 7)
                    ),
                    updatedAt: Date(
                        timeIntervalSince1970: sqlite3_column_double(statement, 8)
                    )
                )
            }
            guard code == SQLITE_DONE else {
                try check(code, operation: "读取 SSH 加密凭据")
                return nil
            }
            return nil
        }
    }

    func deleteSSHCredential(sshHostID: UUID) throws {
        try withLock {
            let statement = try prepare(
                "DELETE FROM ssh_credentials WHERE ssh_host_id = ?;"
            )
            defer { sqlite3_finalize(statement) }
            bind(sshHostID.uuidString, to: 1, in: statement)
            try check(sqlite3_step(statement), operation: "删除 SSH 加密凭据")
            guard sqlite3_changes(db) > 0 else {
                throw DatabaseError.notFound("SSH 加密凭据不存在")
            }
        }
    }

    private func bind(_ value: Data, to index: Int32, in statement: OpaquePointer) {
        value.withUnsafeBytes { bytes in
            _ = sqlite3_bind_blob(
                statement,
                index,
                bytes.baseAddress,
                Int32(value.count),
                sqliteTransient
            )
        }
    }

    private func columnData(_ statement: OpaquePointer, _ index: Int32) -> Data {
        let count = Int(sqlite3_column_bytes(statement, index))
        guard count > 0, let bytes = sqlite3_column_blob(statement, index) else {
            return Data()
        }
        return Data(bytes: bytes, count: count)
    }

    private func bindVaultMetadata(
        _ metadata: VaultMetadataRecord,
        to statement: OpaquePointer
    ) {
        sqlite3_bind_int64(statement, 1, metadata.id)
        sqlite3_bind_int64(statement, 2, Int64(metadata.formatVersion))
        bind(metadata.kdfAlgorithm, to: 3, in: statement)
        sqlite3_bind_int64(statement, 4, Int64(metadata.kdfIterations))
        bind(metadata.salt, to: 5, in: statement)
        sqlite3_bind_int64(statement, 6, Int64(metadata.keyVersion))
        bind(metadata.wrappedKeyNonce, to: 7, in: statement)
        bind(metadata.wrappedKeyCiphertext, to: 8, in: statement)
        bind(metadata.wrappedKeyTag, to: 9, in: statement)
        sqlite3_bind_double(statement, 10, metadata.createdAt.timeIntervalSince1970)
        sqlite3_bind_double(statement, 11, metadata.updatedAt.timeIntervalSince1970)
    }

    private func validateVaultMetadata(_ metadata: VaultMetadataRecord) throws {
        guard metadata.id == 1 else {
            throw DatabaseError.validation("密码库元数据 ID 必须为 1")
        }
        guard metadata.formatVersion > 0, metadata.keyVersion > 0,
              metadata.kdfIterations > 0 else {
            throw DatabaseError.validation("密码库元数据版本或迭代次数无效")
        }
        guard !metadata.kdfAlgorithm.isEmpty,
              metadata.salt.count == 32,
              metadata.wrappedKeyNonce.count == 12,
              metadata.wrappedKeyCiphertext.count == 32,
              metadata.wrappedKeyTag.count == 16 else {
            throw DatabaseError.validation("密码库元数据密文字段格式无效")
        }
    }

    private func validateSSHCredential(_ credential: SSHCredentialRecord) throws {
        guard credential.formatVersion > 0, credential.keyVersion > 0 else {
            throw DatabaseError.validation("SSH 加密凭据版本无效")
        }
        guard credential.nonce.count == 12, credential.tag.count == 16 else {
            throw DatabaseError.validation("SSH 加密凭据密文字段格式无效")
        }
    }
}
