import Foundation
import SQLite3

/// One document per run. Preview bytes are read only when a project is selected.
final class JournalDB {
    private var base: OpaquePointer?
    private enum Failure: Error { case database }

    init(file: URL?) throws {
        if let file {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        guard sqlite3_open(file?.path ?? ":memory:", &base) == SQLITE_OK else { throw Failure.database }
        if let file { try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
        sqlite3_busy_timeout(base, 200)
        try execute("PRAGMA secure_delete=ON")
        try execute("PRAGMA foreign_keys=ON")
        try execute("CREATE TABLE IF NOT EXISTS runs (id TEXT PRIMARY KEY, record BLOB NOT NULL)")
        try execute("CREATE TABLE IF NOT EXISTS previews (id TEXT PRIMARY KEY REFERENCES runs(id) ON DELETE CASCADE, picture BLOB NOT NULL)")
        try execute("CREATE TABLE IF NOT EXISTS exclusions (id TEXT PRIMARY KEY)")
    }
    deinit { sqlite3_close(base) }

    private func query(_ sql: String, key: String? = nil, data: Data? = nil, row: (OpaquePointer) throws -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(base, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw Failure.database }
        defer { sqlite3_finalize(statement) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        if let key, sqlite3_bind_text(statement, 1, key, -1, copy) != SQLITE_OK { throw Failure.database }
        if let data, data.withUnsafeBytes({ sqlite3_bind_blob(statement, 2, $0.baseAddress, Int32($0.count), copy) }) != SQLITE_OK {
            throw Failure.database
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try row(statement)
            case SQLITE_DONE: return
            default: throw Failure.database
            }
        }
    }

    func execute(_ sql: String, key: String? = nil, data: Data? = nil) throws {
        try query(sql, key: key, data: data) { _ in }
    }
    func transaction(_ changes: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do { try changes(); try execute("COMMIT") }
        catch { try? execute("ROLLBACK"); throw error }
    }
    func save(_ run: ProjectRun) throws {
        try execute("INSERT INTO runs VALUES (?, ?) ON CONFLICT(id) DO UPDATE SET record=excluded.record",
                    key: run.id.uuidString, data: JSONEncoder().encode(run))
    }
    func remove(_ run: ProjectRun) throws { try execute("DELETE FROM runs WHERE id=?", key: run.id.uuidString) }
    private func blob(_ stmt: OpaquePointer) -> Data {
        Data(bytes: sqlite3_column_blob(stmt, 0), count: Int(sqlite3_column_bytes(stmt, 0)))
    }
    func load() throws -> [ProjectRun] {
        var rows: [ProjectRun] = []
        try query("SELECT record FROM runs") { rows.append(try JSONDecoder().decode(ProjectRun.self, from: blob($0))) }
        return rows
    }
    func excluded() throws -> Set<String> {
        var keys: Set<String> = []
        try query("SELECT id FROM exclusions") { keys.insert(String(cString: sqlite3_column_text($0, 0))) }
        return keys
    }
    func image(_ id: UUID) throws -> Data? {
        var result: Data?
        try query("SELECT picture FROM previews WHERE id=?", key: id.uuidString) { result = blob($0) }
        return result
    }
}
