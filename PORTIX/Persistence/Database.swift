import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

enum DatabaseError: LocalizedError {
    case open(String)
    case prepare(String)
    case execute(String)
    case encode(String)
    case notFound(String)

    var errorDescription: String? {
        switch self {
        case .open(let message): return "无法打开数据库：\(message)"
        case .prepare(let message): return "无法准备数据库语句：\(message)"
        case .execute(let message): return "数据库执行失败：\(message)"
        case .encode(let message): return "无法编码数据：\(message)"
        case .notFound(let message): return message
        }
    }
}

final class Database {
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    let fileURL: URL

    init(fileURL: URL) throws {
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
        try createSchema()
        try seedDefaultGroups()
    }

    deinit {
        sqlite3_close(db)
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

    private func execute(_ sql: String) throws {
        try withLock {
            try check(sqlite3_exec(db, sql, nil, nil, nil), operation: sql)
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

    private func createSchema() throws {
        try execute(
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
            """
        )
    }

    private func seedDefaultGroups() throws {
        let existing = try withLock {
            let statement = try prepare("SELECT COUNT(*) FROM device_groups;")
            defer { sqlite3_finalize(statement) }
            try check(sqlite3_step(statement), operation: "统计默认分组")
            return Int(sqlite3_column_int64(statement, 0))
        }
        guard existing == 0 else { return }

        let names = ["核心交换机", "接入交换机", "防火墙", "无线设备", "其他设备"]
        for (index, name) in names.enumerated() {
            _ = try addGroup(name: name, sortOrder: index)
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
                bind(fallbackID, to: 1, in: moveStatement)
                bind(id.uuidString, to: 2, in: moveStatement)
                try check(sqlite3_step(moveStatement), operation: "迁移分组设备")
                sqlite3_finalize(moveStatement)

                let deleteStatement = try prepare("DELETE FROM device_groups WHERE id = ?;")
                bind(id.uuidString, to: 1, in: deleteStatement)
                try check(sqlite3_step(deleteStatement), operation: "删除分组")
                sqlite3_finalize(deleteStatement)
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
            bind(groupID?.uuidString, to: 1, in: orderStatement)
            try check(sqlite3_step(orderStatement), operation: "计算设备顺序")
            let order = Int(sqlite3_column_int64(orderStatement, 0))
            sqlite3_finalize(orderStatement)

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
}
