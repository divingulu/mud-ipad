import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum SQLiteValue {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
    case blob(Data)
}

public struct SQLiteRow {
    private let values: [SQLiteValue]

    init(values: [SQLiteValue]) {
        self.values = values
    }

    public func isNull(_ index: Int) -> Bool {
        guard index >= 0 && index < values.count else { return true }
        if case .null = values[index] { return true }
        return false
    }

    public func int(_ index: Int, default defaultValue: Int = 0) -> Int {
        Int(int64(index, default: Int64(defaultValue)))
    }

    public func int64(_ index: Int, default defaultValue: Int64 = 0) -> Int64 {
        guard index >= 0 && index < values.count else { return defaultValue }
        switch values[index] {
        case .int(let v): return v
        case .double(let v): return Int64(v)
        case .text(let s): return Int64(s) ?? defaultValue
        default: return defaultValue
        }
    }

    public func optionalInt(_ index: Int) -> Int? {
        guard !isNull(index) else { return nil }
        return int(index)
    }

    public func double(_ index: Int, default defaultValue: Double = 0) -> Double {
        guard index >= 0 && index < values.count else { return defaultValue }
        switch values[index] {
        case .double(let v): return v
        case .int(let v): return Double(v)
        case .text(let s): return Double(s) ?? defaultValue
        default: return defaultValue
        }
    }

    public func optionalDouble(_ index: Int) -> Double? {
        guard !isNull(index) else { return nil }
        return double(index)
    }

    public func string(_ index: Int, default defaultValue: String = "") -> String {
        guard index >= 0 && index < values.count else { return defaultValue }
        switch values[index] {
        case .text(let s): return s
        case .int(let v): return String(v)
        case .double(let v): return String(v)
        default: return defaultValue
        }
    }

    public func optionalString(_ index: Int) -> String? {
        guard !isNull(index) else { return nil }
        return string(index)
    }

    public func data(_ index: Int) -> Data? {
        guard index >= 0 && index < values.count else { return nil }
        if case .blob(let d) = values[index] { return d }
        return nil
    }
}

public enum SQLiteError: LocalizedError {
    case openFailed(String)
    case prepareFailed(String)
    case stepFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "SQLite 打开失败: \(msg)"
        case .prepareFailed(let msg): return "SQLite 编译 SQL 失败: \(msg)"
        case .stepFailed(let msg): return "SQLite 执行失败: \(msg)"
        }
    }
}

/// 线程安全的轻量 SQLite3 封装，支持 WAL、事务、参数绑定与外部数据库热替换。
public final class SQLiteConnection {
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    public let url: URL

    public init(url: URL) throws {
        self.url = url
        try open()
    }

    deinit {
        close()
    }

    public func open() throws {
        lock.lock()
        defer { lock.unlock() }
        if db != nil { return }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(url.path, &handle, flags, nil)
        guard rc == SQLITE_OK, let opened = handle else {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "code \(rc)"
            if let handle { sqlite3_close(handle) }
            throw SQLiteError.openFailed(msg)
        }
        db = opened
        sqlite3_busy_timeout(opened, 5000)
        _ = try? execute("PRAGMA journal_mode = WAL;")
        _ = try? execute("PRAGMA synchronous = NORMAL;")
        _ = try? execute("PRAGMA foreign_keys = OFF;")
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        if let handle = db {
            sqlite3_close_v2(handle)
            db = nil
        }
    }

    public func checkpointTruncate() {
        lock.lock()
        defer { lock.unlock() }
        guard let handle = db else { return }
        sqlite3_wal_checkpoint_v2(handle, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil)
    }

    @discardableResult
    public func execute(_ sql: String, params: [SQLiteValue] = []) throws -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        let handle = try requireOpen()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let compiled = stmt else {
            throw SQLiteError.prepareFailed(lastError(handle) + " | SQL: \(sql)")
        }
        defer { sqlite3_finalize(compiled) }
        try bind(params, to: compiled, handle: handle)
        let rc = sqlite3_step(compiled)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
            throw SQLiteError.stepFailed(lastError(handle) + " | SQL: \(sql)")
        }
        return sqlite3_last_insert_rowid(handle)
    }

    public func query(_ sql: String, params: [SQLiteValue] = []) throws -> [SQLiteRow] {
        lock.lock()
        defer { lock.unlock() }
        let handle = try requireOpen()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let compiled = stmt else {
            throw SQLiteError.prepareFailed(lastError(handle) + " | SQL: \(sql)")
        }
        defer { sqlite3_finalize(compiled) }
        try bind(params, to: compiled, handle: handle)

        let colCount = Int(sqlite3_column_count(compiled))
        var rows: [SQLiteRow] = []
        while true {
            let rc = sqlite3_step(compiled)
            if rc == SQLITE_ROW {
                var vals: [SQLiteValue] = []
                vals.reserveCapacity(colCount)
                for i in 0..<colCount {
                    let idx = Int32(i)
                    switch sqlite3_column_type(compiled, idx) {
                    case SQLITE_NULL:
                        vals.append(.null)
                    case SQLITE_INTEGER:
                        vals.append(.int(sqlite3_column_int64(compiled, idx)))
                    case SQLITE_FLOAT:
                        vals.append(.double(sqlite3_column_double(compiled, idx)))
                    case SQLITE_TEXT:
                        if let ptr = sqlite3_column_text(compiled, idx) {
                            vals.append(.text(String(cString: ptr)))
                        } else {
                            vals.append(.text(""))
                        }
                    case SQLITE_BLOB:
                        let bytes = Int(sqlite3_column_bytes(compiled, idx))
                        if bytes > 0, let ptr = sqlite3_column_blob(compiled, idx) {
                            vals.append(.blob(Data(bytes: ptr, count: bytes)))
                        } else {
                            vals.append(.blob(Data()))
                        }
                    default:
                        vals.append(.null)
                    }
                }
                rows.append(SQLiteRow(values: vals))
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw SQLiteError.stepFailed(lastError(handle) + " | SQL: \(sql)")
            }
        }
        return rows
    }

    public func transaction<T>(_ block: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        try execute("BEGIN IMMEDIATE TRANSACTION")
        do {
            let result = try block()
            try execute("COMMIT")
            return result
        } catch {
            _ = try? execute("ROLLBACK")
            throw error
        }
    }

    private func requireOpen() throws -> OpaquePointer {
        if db == nil { try open() }
        guard let handle = db else {
            throw SQLiteError.openFailed("数据库连接不可用")
        }
        return handle
    }

    private func bind(_ params: [SQLiteValue], to stmt: OpaquePointer, handle: OpaquePointer) throws {
        for (i, val) in params.enumerated() {
            let idx = Int32(i + 1)
            let rc: Int32
            switch val {
            case .null:
                rc = sqlite3_bind_null(stmt, idx)
            case .int(let v):
                rc = sqlite3_bind_int64(stmt, idx, v)
            case .double(let v):
                rc = sqlite3_bind_double(stmt, idx, v)
            case .text(let s):
                rc = sqlite3_bind_text(stmt, idx, s, -1, sqliteTransient)
            case .blob(let data):
                rc = data.withUnsafeBytes { rawBuf in
                    sqlite3_bind_blob(stmt, idx, rawBuf.baseAddress, Int32(data.count), sqliteTransient)
                }
            }
            guard rc == SQLITE_OK else {
                throw SQLiteError.prepareFailed("参数 #\(i + 1) 绑定失败: \(lastError(handle))")
            }
        }
    }

    private func lastError(_ handle: OpaquePointer) -> String {
        String(cString: sqlite3_errmsg(handle))
    }
}
