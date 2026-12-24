import Foundation
import SQLite3

struct DatabaseMigration {
    let name: String
    let fromVersion: Int
    let toVersion: Int
    let apply: (OpaquePointer) throws -> Void

    init(
        name: String,
        fromVersion: Int,
        toVersion: Int,
        apply: @escaping (OpaquePointer) throws -> Void
    ) {
        precondition(fromVersion >= 0 && toVersion > fromVersion)
        self.name = name
        self.fromVersion = fromVersion
        self.toVersion = toVersion
        self.apply = apply
    }
}

struct DatabaseMigrator {
    static let latestVersion = 4

    static let registeredMigrations: [DatabaseMigration] = [
        DatabaseMigration(
            name: "v2_add_ssh_hosts",
            fromVersion: 1,
            toVersion: 2
        ) { handle in
            try Database.createSSHSchema(on: handle)
        },
        DatabaseMigration(
            name: "v3_add_vault_and_ssh_credentials",
            fromVersion: 2,
            toVersion: 3
        ) { handle in
            try Database.createVaultSchema(on: handle)
        },
        DatabaseMigration(
            name: "v4_add_ssh_host_favorite",
            fromVersion: 3,
            toVersion: 4
        ) { handle in
            try Database.addSSHHostFavoriteColumn(on: handle)
        }
    ]

    private let database: Database
    private let migrations: [DatabaseMigration]

    init(
        database: Database,
        migrations: [DatabaseMigration] = DatabaseMigrator.registeredMigrations
    ) {
        self.database = database
        self.migrations = migrations.sorted {
            if $0.fromVersion != $1.fromVersion {
                return $0.fromVersion < $1.fromVersion
            }
            return $0.toVersion < $1.toVersion
        }
    }

    func migrate() throws {
        let initialVersion = try schemaVersion()
        guard initialVersion >= 0 else {
            throw DatabaseError.invalidSchema("数据库版本不能为负数")
        }
        guard initialVersion <= Self.latestVersion else {
            throw DatabaseError.unsupportedSchemaVersion(
                current: initialVersion,
                supported: Self.latestVersion
            )
        }

        let userTables = try database.withSQLiteConnection { handle in
            try Self.userTableNames(on: handle)
        }

        if initialVersion == 0 {
            if userTables.isEmpty {
                try perform(Self.freshBaselineMigration(database: database))
            } else {
                try validateVersionOneSchema()
                try perform(Self.legacyBaselineRegistrationMigration())
            }
        } else if initialVersion == 1 {
            try validateVersionOneSchema()
        }

        var currentVersion = try schemaVersion()
        for migration in migrations where migration.toVersion > currentVersion {
            guard migration.fromVersion == currentVersion else {
                throw DatabaseError.invalidSchema(
                    "迁移顺序无效：当前 v\(currentVersion)，迁移 \(migration.name) 从 v\(migration.fromVersion) 开始"
                )
            }
            guard migration.toVersion <= Self.latestVersion else {
                throw DatabaseError.unsupportedSchemaVersion(
                    current: migration.toVersion,
                    supported: Self.latestVersion
                )
            }
            try perform(migration)
            currentVersion = migration.toVersion
        }

        let finalVersion = try schemaVersion()
        guard finalVersion == Self.latestVersion else {
            throw DatabaseError.invalidSchema(
                "数据库迁移未达到预期版本：当前 v\(finalVersion)，预期 v\(Self.latestVersion)"
            )
        }
    }

    /// Applies one explicit migration. Used by future production migrations
    /// through `migrate()` and by rollback tests for an intentional failure.
    func apply(_ migration: DatabaseMigration) throws {
        let currentVersion = try schemaVersion()
        guard migration.fromVersion == currentVersion else {
            throw DatabaseError.invalidSchema(
                "无法执行迁移 \(migration.name)：当前 v\(currentVersion)，迁移起点 v\(migration.fromVersion)"
            )
        }
        try perform(migration)
    }

    private func schemaVersion() throws -> Int {
        try database.withSQLiteConnection { handle in
            try Self.readUserVersion(on: handle)
        }
    }

    private func perform(_ migration: DatabaseMigration) throws {
        do {
            try database.withExclusiveTransaction(operation: migration.name) { handle in
                try migration.apply(handle)
                try database.executeSQL(
                    "PRAGMA user_version = \(migration.toVersion);",
                    on: handle
                )
                let persistedVersion = try Self.readUserVersion(on: handle)
                guard persistedVersion == migration.toVersion else {
                    throw DatabaseError.invalidSchema(
                        "迁移 \(migration.name) 写入版本失败：预期 v\(migration.toVersion)，实际 v\(persistedVersion)"
                    )
                }
            }
        } catch let failure as DatabaseTransactionFailure {
            throw DatabaseError.migration(
                fromVersion: migration.fromVersion,
                toVersion: migration.toVersion,
                reason: failure.originalDescription,
                rollbackFailure: failure.rollbackDescription
            )
        } catch {
            throw DatabaseError.migration(
                fromVersion: migration.fromVersion,
                toVersion: migration.toVersion,
                reason: Database.describe(error),
                rollbackFailure: nil
            )
        }
    }

    private static func freshBaselineMigration(database: Database) -> DatabaseMigration {
        DatabaseMigration(
            name: "v1_fresh_baseline",
            fromVersion: 0,
            toVersion: 1
        ) { handle in
            try database.createSchema(on: handle)
            try database.seedDefaultGroups(on: handle)
        }
    }

    private static func legacyBaselineRegistrationMigration() -> DatabaseMigration {
        DatabaseMigration(
            name: "v1_register_existing_schema",
            fromVersion: 0,
            toVersion: 1
        ) { _ in
            // Structure was validated before BEGIN IMMEDIATE. Adoption only
            // records the version and intentionally leaves all rows untouched.
        }
    }

    static func readUserVersion(on handle: OpaquePointer) throws -> Int {
        let statement = try prepare(
            "PRAGMA user_version;",
            on: handle
        )
        defer { sqlite3_finalize(statement) }
        let code = sqlite3_step(statement)
        guard code == SQLITE_ROW else {
            let message = String(cString: sqlite3_errmsg(handle))
            throw DatabaseError.execute("读取数据库版本失败：\(message)")
        }
        return Int(sqlite3_column_int64(statement, 0))
    }

    private static func userTableNames(on handle: OpaquePointer) throws -> [String] {
        let statement = try prepare(
            """
            SELECT name FROM sqlite_master
            WHERE type = 'table' AND name NOT LIKE 'sqlite_%'
            ORDER BY name;
            """,
            on: handle
        )
        defer { sqlite3_finalize(statement) }
        var names: [String] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW {
                if let text = sqlite3_column_text(statement, 0) {
                    names.append(String(cString: text))
                }
                continue
            }
            guard code == SQLITE_DONE else {
                let message = String(cString: sqlite3_errmsg(handle))
                throw DatabaseError.execute("读取数据库表列表失败：\(message)")
            }
            break
        }
        return names
    }

    private func validateVersionOneSchema() throws {
        try database.withSQLiteConnection { handle in
            try Self.validateVersionOneSchema(on: handle)
        }
    }

    private static func validateVersionOneSchema(on handle: OpaquePointer) throws {
        try validateTable(
            "device_groups",
            columns: [
                .init(name: "id", type: "TEXT", notNull: true, defaultValue: nil, primaryKey: 1),
                .init(name: "name", type: "TEXT", notNull: true, defaultValue: nil, primaryKey: 0),
                .init(name: "sort_order", type: "INTEGER", notNull: true, defaultValue: "0", primaryKey: 0),
                .init(name: "is_expanded", type: "INTEGER", notNull: true, defaultValue: "1", primaryKey: 0)
            ],
            on: handle
        )
        try validateTable(
            "devices",
            columns: [
                .init(name: "address", type: "TEXT", notNull: true, defaultValue: nil, primaryKey: 1),
                .init(name: "name", type: "TEXT", notNull: true, defaultValue: nil, primaryKey: 0),
                .init(name: "group_id", type: "TEXT", notNull: false, defaultValue: nil, primaryKey: 0),
                .init(name: "is_favorite", type: "INTEGER", notNull: true, defaultValue: "0", primaryKey: 0),
                .init(name: "last_connected_at", type: "REAL", notNull: false, defaultValue: nil, primaryKey: 0),
                .init(name: "notes", type: "TEXT", notNull: true, defaultValue: "''", primaryKey: 0),
                .init(name: "sort_order", type: "INTEGER", notNull: true, defaultValue: "0", primaryKey: 0),
                .init(name: "created_at", type: "REAL", notNull: true, defaultValue: nil, primaryKey: 0)
            ],
            on: handle
        )
        try validateTable(
            "log_history",
            columns: [
                .init(name: "id", type: "INTEGER", notNull: false, defaultValue: nil, primaryKey: 1),
                .init(name: "path", type: "TEXT", notNull: true, defaultValue: nil, primaryKey: 0),
                .init(name: "device_address", type: "TEXT", notNull: true, defaultValue: nil, primaryKey: 0),
                .init(name: "device_name", type: "TEXT", notNull: true, defaultValue: nil, primaryKey: 0),
                .init(name: "started_at", type: "REAL", notNull: true, defaultValue: nil, primaryKey: 0)
            ],
            on: handle
        )

        try requireUniqueIndex(
            table: "device_groups",
            columns: ["name"],
            on: handle
        )
        try requireUniqueIndex(
            table: "log_history",
            columns: ["path"],
            on: handle
        )
        try validateDevicesForeignKey(on: handle)
        try validateDevicesGroupSortIndex(on: handle)
    }

    private struct ColumnSpec {
        let name: String
        let type: String
        let notNull: Bool
        let defaultValue: String?
        let primaryKey: Int
    }

    private struct ActualColumn {
        let name: String
        let type: String
        let notNull: Bool
        let defaultValue: String?
        let primaryKey: Int
    }

    private static func validateTable(
        _ table: String,
        columns expected: [ColumnSpec],
        on handle: OpaquePointer
    ) throws {
        let statement = try prepare("PRAGMA table_info(\(table));", on: handle)
        defer { sqlite3_finalize(statement) }

        var actual: [ActualColumn] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW {
                guard let nameText = sqlite3_column_text(statement, 1),
                      let typeText = sqlite3_column_text(statement, 2) else {
                    throw DatabaseError.invalidSchema("表 \(table) 的字段信息不完整")
                }
                let defaultValue: String?
                if sqlite3_column_type(statement, 4) == SQLITE_NULL {
                    defaultValue = nil
                } else if let text = sqlite3_column_text(statement, 4) {
                    defaultValue = normalizeDefault(String(cString: text))
                } else {
                    defaultValue = nil
                }
                actual.append(ActualColumn(
                    name: String(cString: nameText),
                    type: String(cString: typeText).uppercased(),
                    notNull: sqlite3_column_int(statement, 3) != 0,
                    defaultValue: defaultValue,
                    primaryKey: Int(sqlite3_column_int(statement, 5))
                ))
                continue
            }
            guard code == SQLITE_DONE else {
                let message = String(cString: sqlite3_errmsg(handle))
                throw DatabaseError.invalidSchema("读取表 \(table) 字段失败：\(message)")
            }
            break
        }

        guard actual.count == expected.count else {
            throw DatabaseError.invalidSchema(
                "表 \(table) 字段数量不匹配：实际 \(actual.count)，预期 \(expected.count)"
            )
        }

        for (index, expectedColumn) in expected.enumerated() {
            let actualColumn = actual[index]
            guard actualColumn.name == expectedColumn.name else {
                throw DatabaseError.invalidSchema(
                    "表 \(table) 第 \(index + 1) 个字段为 \(actualColumn.name)，预期 \(expectedColumn.name)"
                )
            }
            guard actualColumn.type == expectedColumn.type else {
                throw DatabaseError.invalidSchema(
                    "表 \(table).\(actualColumn.name) 类型为 \(actualColumn.type)，预期 \(expectedColumn.type)"
                )
            }
            guard actualColumn.notNull == expectedColumn.notNull else {
                throw DatabaseError.invalidSchema(
                    "表 \(table).\(actualColumn.name) NOT NULL 约束不匹配"
                )
            }
            guard actualColumn.defaultValue == normalizeDefault(expectedColumn.defaultValue) else {
                throw DatabaseError.invalidSchema(
                    "表 \(table).\(actualColumn.name) 默认值不匹配"
                )
            }
            guard actualColumn.primaryKey == expectedColumn.primaryKey else {
                throw DatabaseError.invalidSchema(
                    "表 \(table).\(actualColumn.name) 主键约束不匹配"
                )
            }
        }
    }

    private static func normalizeDefault(_ value: String?) -> String? {
        guard var value else { return nil }
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasPrefix("("), value.hasSuffix(")") {
            value = String(value.dropFirst().dropLast())
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if value.uppercased() == "NULL" {
            return nil
        }
        return value
    }

    private static func requireUniqueIndex(
        table: String,
        columns expectedColumns: [String],
        on handle: OpaquePointer
    ) throws {
        let indexes = try indexDescriptions(table: table, on: handle)
        for index in indexes where index.isUnique {
            if try indexColumnNames(index.name, on: handle) == expectedColumns {
                return
            }
        }
        throw DatabaseError.invalidSchema(
            "表 \(table) 缺少唯一约束 \(expectedColumns.joined(separator: ", "))"
        )
    }

    private struct IndexDescription {
        let name: String
        let isUnique: Bool
        let isPartial: Bool
    }

    private static func indexDescriptions(
        table: String,
        on handle: OpaquePointer
    ) throws -> [IndexDescription] {
        let statement = try prepare("PRAGMA index_list(\(table));", on: handle)
        defer { sqlite3_finalize(statement) }
        var result: [IndexDescription] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW {
                guard let nameText = sqlite3_column_text(statement, 1) else { continue }
                result.append(IndexDescription(
                    name: String(cString: nameText),
                    isUnique: sqlite3_column_int(statement, 2) != 0,
                    isPartial: sqlite3_column_int(statement, 4) != 0
                ))
                continue
            }
            guard code == SQLITE_DONE else {
                let message = String(cString: sqlite3_errmsg(handle))
                throw DatabaseError.invalidSchema("读取表 \(table) 索引失败：\(message)")
            }
            break
        }
        return result
    }

    private static func indexColumnNames(
        _ indexName: String,
        on handle: OpaquePointer
    ) throws -> [String] {
        let escapedName = indexName.replacingOccurrences(of: "\"", with: "\"\"")
        let statement = try prepare("PRAGMA index_info(\"\(escapedName)\");", on: handle)
        defer { sqlite3_finalize(statement) }
        var columns: [String] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW {
                if let nameText = sqlite3_column_text(statement, 2) {
                    columns.append(String(cString: nameText))
                }
                continue
            }
            guard code == SQLITE_DONE else {
                let message = String(cString: sqlite3_errmsg(handle))
                throw DatabaseError.invalidSchema("读取索引 \(indexName) 字段失败：\(message)")
            }
            break
        }
        return columns
    }

    private static func validateDevicesForeignKey(on handle: OpaquePointer) throws {
        let statement = try prepare("PRAGMA foreign_key_list(devices);", on: handle)
        defer { sqlite3_finalize(statement) }
        var foundExpectedKey = false
        var foreignKeyCount = 0
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW {
                foreignKeyCount += 1
                let table = sqlite3_column_text(statement, 2).map { String(cString: $0) }
                let from = sqlite3_column_text(statement, 3).map { String(cString: $0) }
                let to = sqlite3_column_text(statement, 4).map { String(cString: $0) }
                let onDelete = sqlite3_column_text(statement, 6).map { String(cString: $0) }
                if table == "device_groups",
                   from == "group_id",
                   to == "id",
                   onDelete?.uppercased() == "SET NULL" {
                    foundExpectedKey = true
                }
                continue
            }
            guard code == SQLITE_DONE else {
                let message = String(cString: sqlite3_errmsg(handle))
                throw DatabaseError.invalidSchema("读取 devices 外键失败：\(message)")
            }
            break
        }
        guard foreignKeyCount == 1, foundExpectedKey else {
            throw DatabaseError.invalidSchema(
                "devices.group_id 必须且只能外键引用 device_groups(id) ON DELETE SET NULL"
            )
        }
    }

    private static func validateDevicesGroupSortIndex(on handle: OpaquePointer) throws {
        let indexes = try indexDescriptions(table: "devices", on: handle)
        guard let index = indexes.first(where: { $0.name == "idx_devices_group_sort" }) else {
            throw DatabaseError.invalidSchema("缺少索引 idx_devices_group_sort")
        }
        guard !index.isUnique, !index.isPartial else {
            throw DatabaseError.invalidSchema("索引 idx_devices_group_sort 属性不匹配")
        }
        let columns = try indexColumnNames(index.name, on: handle)
        guard columns == ["group_id", "sort_order"] else {
            throw DatabaseError.invalidSchema(
                "索引 idx_devices_group_sort 字段不匹配：\(columns.joined(separator: ", "))"
            )
        }
    }

    private static func prepare(
        _ sql: String,
        on handle: OpaquePointer
    ) throws -> OpaquePointer {
        var statement: OpaquePointer?
        let code = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard code == SQLITE_OK, let statement else {
            let message = String(cString: sqlite3_errmsg(handle))
            throw DatabaseError.prepare(message)
        }
        return statement
    }
}
