import Foundation
import SQLite3

// One record per logical play. No titles, paths, device IDs or player objects.
struct Listen {
    enum Source: Int { case selected, queue, lucky, repeated, recommended, resumed }
    enum End: Int { case finished, skipped, failed, stopped, quit }
    let recording: UUID?
    let started: Double
    let duration: Double
    let source: Source
    var heard = 0.0
    var seeks = 0
    var pauses = 0
    var end = End.stopped

    var engaged: Bool {
        end != .failed && source != .repeated && duration > 0 && heard >= min(30, duration / 2)
    }
}

// Main-thread arithmetic only. Each engine restart rebases the cursor. In
// particular, jumping to the last second cannot manufacture a full listen.
struct ListeningRun {
    var value: Listen
    private var cursor: Double
    private var clock = DispatchTime.now().uptimeNanoseconds

    init(_ id: UUID?, duration: Double, source: Listen.Source, from: Double) {
        value = Listen(recording: id, started: Date().timeIntervalSince1970, duration: duration, source: source)
        cursor = from
    }

    mutating func reopen(at position: Double) {
        cursor = position
        clock = DispatchTime.now().uptimeNanoseconds
    }

    mutating func observe(_ position: Double) {
        clock = DispatchTime.now().uptimeNanoseconds
        guard position.isFinite, position > cursor, cursor < value.duration else { return }
        let rendered = min(position, value.duration)
        value.heard += rendered - cursor
        cursor = rendered
    }

    mutating func join() {
        let delta = Double(DispatchTime.now().uptimeNanoseconds &- clock) / 1e9
        observe(min(value.duration, cursor + delta + 0.15))
    }
}

// Accessed exclusively by ListeningJournal.worker. Writes use one prepared
// statement per batch. The rowid doubles as a retention index, with no OFFSET
// scan, secondary index, or VACUUM during ordinary playback.
final class ListeningDatabase {
    enum Failure: Error { case unavailable }
    private var db: OpaquePointer?
    private let url: URL
    private let capacity: Int
    init(_ url: URL, capacity: Int = 32_768) {
        self.url = url
        self.capacity = max(1, capacity)
    }
    deinit { sqlite3_close(db) }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure.unavailable }
    }

    private func open() throws {
        if db != nil { return }
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOFOLLOW
        // macOS may alias /var to /private/var. Canonicalize the parent
        // only, keeping the database itself protected by SQLITE_OPEN_NOFOLLOW.
        guard let parent = realpath(url.deletingLastPathComponent().path, nil) else { throw Failure.unavailable }
        defer { free(parent) }
        let path = String(cString: parent) + "/" + url.lastPathComponent
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK else {
            sqlite3_close(db); db = nil
            throw Failure.unavailable
        }
        do {
            try execute("""
                PRAGMA cache_size=-256;
                PRAGMA trusted_schema=OFF;
                CREATE TABLE IF NOT EXISTS listens (
                    id INTEGER PRIMARY KEY, recording TEXT, started REAL, duration REAL, source INTEGER,
                    heard REAL, seeks INTEGER, pauses INTEGER, ending INTEGER
                );
                """)
        } catch {
            sqlite3_close(db); db = nil
            throw error
        }
    }

    func append(_ batch: [Listen]) throws {
        guard !batch.isEmpty else { return }
        try open()
        var statement: OpaquePointer?
        try execute("BEGIN IMMEDIATE")
        defer { sqlite3_finalize(statement) }
        do {
            let sql = "INSERT INTO listens VALUES (NULL,?,?,?,?,?,?,?,?)"
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw Failure.unavailable }
            for row in batch {
                sqlite3_reset(statement)
                if let id = row.recording {
                    sqlite3_bind_text(statement, 1, id.uuidString, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                } else { sqlite3_bind_null(statement, 1) }
                sqlite3_bind_double(statement, 2, row.started)
                sqlite3_bind_double(statement, 3, row.duration)
                sqlite3_bind_int(statement, 4, Int32(row.source.rawValue))
                sqlite3_bind_double(statement, 5, row.heard)
                sqlite3_bind_int(statement, 6, Int32(clamping: row.seeks))
                sqlite3_bind_int(statement, 7, Int32(clamping: row.pauses))
                sqlite3_bind_int(statement, 8, Int32(row.end.rawValue))
                guard sqlite3_step(statement) == SQLITE_DONE else { throw Failure.unavailable }
            }
            let cutoff = sqlite3_last_insert_rowid(db) - Int64(capacity)
            if cutoff > 0 { try execute("DELETE FROM listens WHERE id <= \(cutoff)") }
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func recent(_ count: Int) throws -> [Listen] {
        if db == nil && !FileManager.default.fileExists(atPath: url.path) { return [] }
        try open()
        var statement: OpaquePointer?
        let sql = "SELECT * FROM listens ORDER BY id DESC LIMIT ?"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw Failure.unavailable }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int(statement, 1, Int32(min(1024, max(0, count))))
        var rows = [Listen]()
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return rows }
            guard code == SQLITE_ROW else { throw Failure.unavailable }
            let id = sqlite3_column_text(statement, 1).flatMap { UUID(uuidString: String(cString: $0)) }
            guard let source = Listen.Source(rawValue: Int(sqlite3_column_int(statement, 4))),
                  let end = Listen.End(rawValue: Int(sqlite3_column_int(statement, 8))) else { continue }
            rows.append(Listen(recording: id, started: sqlite3_column_double(statement, 2),
                duration: sqlite3_column_double(statement, 3), source: source, heard: sqlite3_column_double(statement, 5),
                seeks: Int(sqlite3_column_int(statement, 6)), pauses: Int(sqlite3_column_int(statement, 7)), end: end))
        }
    }

    func clear() throws {
        sqlite3_close(db); db = nil
        for suffix in ["-journal", "-wal", "-shm", ""] {
            let path = url.path + suffix
            if FileManager.default.fileExists(atPath: path) { try FileManager.default.removeItem(atPath: path) }
        }
    }
}

final class ListeningJournal {
    private let worker = DispatchQueue(label: "phonocove.listens", qos: .utility)
    private let store: ListeningDatabase
    private var pending = [Listen]()
    private var scheduled = false
    private var writes = 0
    private var generation = 0
    var onFailure: (() -> Void)?

    init(_ url: URL) { store = ListeningDatabase(url) }

    // Public methods run on the main queue. A slow disk cannot accumulate
    // unbounded batches. A single delayed flush coalesces rapid skips.
    func add(_ value: Listen) {
        guard pending.count < 32 else { return }
        pending.append(value)
        if pending.count == 32 { flush() }
        if !pending.isEmpty && !scheduled {
            scheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                self?.scheduled = false
                self?.flush()
            }
        }
    }

    private func flush() {
        guard !pending.isEmpty, writes < 2 else { return }
        let batch = pending
        pending = []
        writes += 1
        worker.async {
            let success = (try? self.store.append(batch)) != nil
            DispatchQueue.main.async {
                self.writes -= 1
                if !success { self.onFailure?() }
                if self.pending.count == 32 { self.flush() }
            }
        }
    }

    func recent(_ limit: Int, completion: @escaping ([Listen]) -> Void) {
        let token = generation, staged = Array(pending.reversed())
        worker.async {
            let rows = try? self.store.recent(limit)
            DispatchQueue.main.async {
                guard self.generation == token else { completion([]); return }
                if rows == nil { self.onFailure?() }
                completion(Array((staged + (rows ?? [])).prefix(max(0, limit))))
            }
        }
    }

    func clear(_ completion: @escaping (Bool) -> Void) {
        generation += 1
        pending = []
        worker.async {
            let ok = (try? self.store.clear()) != nil
            DispatchQueue.main.async { completion(ok) }
        }
    }

    func finish(_ completion: @escaping () -> Void) {
        let last = pending
        pending = []
        worker.async {
            if !last.isEmpty { try? self.store.append(last) }
            completion()
        }
    }
}
