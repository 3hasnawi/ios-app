import Foundation
import SQLite3
#if canImport(Darwin)
import Darwin
#endif

/// Allocated SQLite pages, including overflow pages and each table's own indexes.
nonisolated struct StorageTableUsage: Sendable {
    var payroll: Int64 = 0
    var deductions: Int64 = 0
    var staff: Int64 = 0
    var accounts: Int64 = 0
    var total: Int64 { payroll + deductions + staff + accounts }

    private mutating func add(_ bytes: Int64, table: String) {
        switch table {
        case "ZEMPLOYEE", "ZPAYROLLMONTH": payroll += bytes
        case "ZDEDUCTION": deductions += bytes
        case "ZSTAFFMEMBER": staff += bytes
        case "ZEXECUTIONACCOUNT": accounts += bytes
        default: break
        }
    }

    private static let tables = ["ZEMPLOYEE", "ZPAYROLLMONTH", "ZDEDUCTION", "ZSTAFFMEMBER", "ZEXECUTIONACCOUNT"]

    static func read(_ url: URL, useDBStat: Bool = true) throws -> Self {
        let source = try StorageConnection(url, flags: SQLITE_OPEN_READONLY)
        let before = try source.number("PRAGMA data_version")
        try source.execute("BEGIN")
        let names = try source.tableNames()
        // Only classify a recognized SwiftData schema.
        guard Set(tables).isSubset(of: names) else { throw CocoaError(.fileReadUnknown) }
        if useDBStat, let usage = try source.pageStatistics() {
            try source.execute("COMMIT")
            guard try source.number("PRAGMA data_version") == before else { throw CocoaError(.fileReadUnknown) }
            return usage
        }

        // Some Apple SQLite builds omit dbstat. Use an APFS clone and let SQLite
        // count the pages freed by each table on the disposable database.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let copy = folder.appendingPathComponent("measurement.sqlite")
        #if canImport(Darwin)
        for suffix in ["-wal", ""] {
            if clonefile(url.path + suffix, copy.path + suffix, 0) != 0 {
                if suffix == "-wal" && errno == ENOENT { continue }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        #else
        for suffix in ["-wal", ""] {
            let file = URL(fileURLWithPath: url.path + suffix)
            if suffix.isEmpty || FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.copyItem(at: file, to: URL(fileURLWithPath: copy.path + suffix))
            }
        }
        #endif
        try source.execute("COMMIT")
        guard try source.number("PRAGMA data_version") == before else { throw CocoaError(.fileReadUnknown) }

        let scratch = try StorageConnection(copy, flags: SQLITE_OPEN_READWRITE)
        try scratch.execute("PRAGMA journal_mode=OFF; PRAGMA secure_delete=OFF; PRAGMA foreign_keys=OFF; BEGIN")
        let pageSize = try scratch.number("PRAGMA page_size")
        var free = try scratch.number("PRAGMA freelist_count")
        var result = Self()
        for name in tables {
            try Task.checkCancellation()
            try scratch.execute("DROP TABLE " + name)
            let next = try scratch.number("PRAGMA freelist_count")
            guard next >= free else { throw CocoaError(.fileReadUnknown) }
            result.add((next - free) * pageSize, table: name)
            free = next
        }
        return result
    }

    private nonisolated final class StorageConnection {
        let handle: OpaquePointer

        init(_ url: URL, flags: Int32) throws {
            var db: OpaquePointer?
            guard sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK, let db else {
                sqlite3_close(db)
                throw CocoaError(.fileReadUnknown)
            }
            handle = db
            sqlite3_busy_timeout(db, 600)
            sqlite3_progress_handler(db, 4096, { _ in Task.isCancelled ? 1 : 0 }, nil)
        }
        deinit { sqlite3_close(handle) }

        func execute(_ sql: String) throws {
            guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileReadUnknown) }
        }

        func rows(_ sql: String, _ visit: (OpaquePointer) -> Void) throws {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
                throw CocoaError(.fileReadUnknown)
            }
            defer { sqlite3_finalize(statement) }
            var status = sqlite3_step(statement)
            while status == SQLITE_ROW {
                try Task.checkCancellation()
                visit(statement)
                status = sqlite3_step(statement)
            }
            guard status == SQLITE_DONE else { throw CocoaError(.fileReadUnknown) }
        }

        func number(_ sql: String) throws -> Int64 {
            var value: Int64?
            try rows(sql) { value = sqlite3_column_int64($0, 0) }
            guard let value else { throw CocoaError(.fileReadUnknown) }
            return value
        }

        func tableNames() throws -> Set<String> {
            var names = Set<String>()
            try rows("SELECT upper(name) FROM sqlite_schema WHERE type='table'") {
                names.insert(String(cString: sqlite3_column_text($0, 0)))
            }
            return names
        }

        func pageStatistics() throws -> StorageTableUsage? {
            guard try number("SELECT count(*) FROM pragma_module_list WHERE name='dbstat'") > 0 else { return nil }
            var result = StorageTableUsage()
            try rows("""
                SELECT upper(s.tbl_name), d.pgsize FROM dbstat('main',1) d
                JOIN sqlite_schema s ON s.name=d.name WHERE s.type IN ('table','index')
                """) {
                result.add(sqlite3_column_int64($0, 1), table: String(cString: sqlite3_column_text($0, 0)))
            }
            return result
        }
    }
}
