import CryptoKit
import Darwin
import Foundation
import SQLite3

enum WarehouseSQLValue: Equatable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)

    var integer: Int64? { if case .integer(let v) = self { return v }; return nil }
    var real: Double? {
        switch self {
        case .real(let v): return v
        case .integer(let v): return Double(v)
        default: return nil
        }
    }
    var text: String? { if case .text(let v) = self { return v }; return nil }
    var blob: Data? { if case .blob(let v) = self { return v }; return nil }
}

struct WarehouseSourceCursor: Equatable {
    let sourcePK: Int64
    let runtime: String
    let logicalID: String
    let parentLogicalID: String?
    let fileFormat: String
    let stampJSON: String
    let logicalOffset: UInt64
    let parserStateJSON: String
    let sourceUpdatedMs: Int64
    let createdAtMs: Int64
    let sourceKind: String
    let projectKey: String
    let projectName: String
    let automationID: String?
    let threadModel: String?
    let sawTokenEvent: Bool
    let rawTokenEventCount: Int
    let rawInferenceEventCount: Int
    let forkPrefixTokens: Int
    let forkPrefixInferences: Int
    let tokenPrefixLocked: Bool
    let inferencePrefixLocked: Bool
    let sigEpoch: Int64
    let status: String
    let needsRebuild: Bool
    let failCount: Int
    let retryAfterMs: Int64
    let lastErrorCode: String?
    let lastParsedAtMs: Int64

    var decodedStamp: UsageFileStamp? {
        guard !stampJSON.isEmpty, stampJSON != "{}" else { return nil }
        return try? JSONDecoder().decode(UsageFileStamp.self, from: Data(stampJSON.utf8))
    }
}

struct WarehouseCursorDigest: Equatable {
    let sourcePK: Int64
    let runtime: String
    let logicalID: String
    let sourceUpdatedMs: Int64
    let status: String
    let fileFormat: String
    let stampJSON: String
    let needsRebuild: Bool
    let threadModel: String?
    let projectKey: String
    let sourceKind: String
}

/// Single-writer local warehouse SQLite store (`warehouse/v1/<root>/mart.sqlite`).
/// Never construct on the main thread or home snapshot restoration queue.
final class WarehouseStore {
    static let databaseFileName = "mart.sqlite"
    static let lockFileName = "writer.lock"
    static let compactionBatchLimit = 256 // Bounded incremental vacuum & row prune batch

    private var database: OpaquePointer?
    private var lockFD: Int32 = -1
    let directory: URL
    private var deadline: UInt64 = .max
    private var inTransaction = false

    static func warehouseDirectory(context: RuntimeLoadContext) -> URL {
        let root = SHA256.hash(data: Data(context.homeDirectory.standardizedFileURL.path.utf8))
            .map { String(format: "%02x", $0) }.joined()
        let base = ProcessInfo.processInfo.environment["CODEXU_CACHE_OVERRIDE"] != nil
            ? context.cacheDirectory
            : context.homeDirectory.appendingPathComponent("Library/Application Support/codexU", isDirectory: true)
        return base.appendingPathComponent("warehouse/v1/" + root, isDirectory: true)
    }

    init(directory: URL) throws {
        self.directory = directory
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        for url in [directory,
                    directory.appendingPathComponent(Self.databaseFileName),
                    directory.appendingPathComponent(Self.lockFileName),
                    directory.appendingPathComponent(Self.databaseFileName + "-wal"),
                    directory.appendingPathComponent(Self.databaseFileName + "-shm")] {
            if let attrs = try? fm.attributesOfItem(atPath: url.path),
               attrs[.type] as? FileAttributeType == .typeSymbolicLink {
                throw UsageIndexError.cacheInvalid
            }
        }
        guard chmod(directory.path, 0o700) == 0 else { throw UsageIndexError.cacheInvalid }

        lockFD = open(directory.appendingPathComponent(Self.lockFileName).path,
                      O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lockFD >= 0 else { throw UsageIndexError.indexBusy }
        guard flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
            close(lockFD); lockFD = -1
            throw UsageIndexError.indexBusy
        }

        do {
            let dbPath = directory.appendingPathComponent(Self.databaseFileName).path
            let fd = open(dbPath, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw UsageIndexError.cacheInvalid }
            let okPerm = fchmod(fd, 0o600) == 0
            close(fd)
            guard okPerm else { throw UsageIndexError.cacheInvalid }

            guard sqlite3_open_v2(dbPath, &database, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
                throw UsageIndexError.cacheInvalid
            }
            sqlite3_busy_timeout(database, 100)

            let version = try scalar("PRAGMA user_version") ?? 0
            guard version <= WarehouseSchema.version else { throw UsageIndexError.unsupportedSchema }
            if version == 0 {
                guard try scalar("SELECT count(*) FROM sqlite_master WHERE type='table'") == 0 else {
                    throw UsageIndexError.cacheInvalid
                }
                // auto_vacuum must be configured before creating any tables.
                try execute("PRAGMA auto_vacuum=INCREMENTAL")
            }

            try execute("PRAGMA journal_mode=WAL")
            try execute("PRAGMA synchronous=NORMAL")
            try execute("PRAGMA foreign_keys=ON")
            try execute("PRAGMA temp_store=FILE")
            try execute("PRAGMA cache_size=\(WarehouseSchema.cacheSizeKB)")
            try execute("PRAGMA journal_size_limit=\(WarehouseSchema.journalSizeLimit)")
            try execute("PRAGMA wal_autocheckpoint=1000")
            try execute("PRAGMA max_page_count=\(WarehouseSchema.maxPageCount)")

            if version == 0 {
                try transaction {
                    guard sqlite3_exec(database, WarehouseSchema.ddl, nil, nil, nil) == SQLITE_OK else {
                        throw databaseError()
                    }
                    try execute("PRAGMA user_version=\(WarehouseSchema.version)")
                }
            }

            try protectFiles()
            sqlite3_progress_handler(database, 1000, { pointer in
                guard let pointer else { return 1 }
                let store = Unmanaged<WarehouseStore>.fromOpaque(pointer).takeUnretainedValue()
                return DispatchTime.now().uptimeNanoseconds >= store.deadline ? 1 : 0
            }, Unmanaged.passUnretained(self).toOpaque())
        } catch {
            if let database { sqlite3_close(database); self.database = nil }
            flock(lockFD, LOCK_UN); close(lockFD); lockFD = -1
            throw error
        }
    }

    deinit {
        if let database {
            sqlite3_progress_handler(database, 0, nil, nil)
            sqlite3_close(database)
        }
        if lockFD >= 0 {
            flock(lockFD, LOCK_UN)
            close(lockFD)
        }
    }

    private func protectFiles() throws {
        for name in [Self.databaseFileName, Self.databaseFileName + "-wal",
                     Self.databaseFileName + "-shm", Self.lockFileName] {
            let path = directory.appendingPathComponent(name).path
            if FileManager.default.fileExists(atPath: path) {
                guard chmod(path, 0o600) == 0 else { throw UsageIndexError.cacheInvalid }
            }
        }
    }

    func withDeadline<T>(milliseconds: UInt64 = 500, _ operation: () throws -> T) throws -> T {
        let old = deadline
        deadline = min(old, DispatchTime.now().uptimeNanoseconds &+ milliseconds * 1_000_000)
        defer { deadline = old }
        return try operation()
    }

    func transaction<T>(_ operation: () throws -> T) throws -> T {
        if inTransaction {
            let sp = "sp_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
            try execute("SAVEPOINT " + sp)
            do {
                let res = try operation()
                try execute("RELEASE " + sp)
                return res
            } catch {
                let old = deadline; deadline = .max
                try? execute("ROLLBACK TO " + sp)
                try? execute("RELEASE " + sp)
                deadline = old
                throw error
            }
        }
        try execute("BEGIN IMMEDIATE")
        inTransaction = true
        defer { inTransaction = false }
        do {
            let res = try operation()
            try execute("COMMIT")
            return res
        } catch {
            let old = deadline; deadline = .max
            try? execute("ROLLBACK")
            deadline = old
            throw error
        }
    }

    func execute(_ sql: String, _ values: [WarehouseSQLValue] = []) throws {
        let stmt = try prepare(sql, values)
        defer { sqlite3_finalize(stmt) }
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { return }
            guard rc == SQLITE_ROW else { throw databaseError() }
        }
    }

    func rows(
        _ sql: String,
        _ values: [WarehouseSQLValue] = [],
        limit: Int = 1000,
        maximumBytes: Int = 8 * 1024 * 1024
    ) throws -> [[WarehouseSQLValue]] {
        guard limit > 0, limit <= 50_000 else { throw UsageIndexError.resourceLimited }
        let stmt = try prepare(sql, values)
        defer { sqlite3_finalize(stmt) }
        var out: [[WarehouseSQLValue]] = []
        var bytes = 0
        let colCount = sqlite3_column_count(stmt)
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { return out }
            guard rc == SQLITE_ROW else { throw databaseError() }
            guard out.count < limit else { throw UsageIndexError.resourceLimited }
            var row: [WarehouseSQLValue] = []
            row.reserveCapacity(Int(colCount))
            for col in 0..<colCount {
                switch sqlite3_column_type(stmt, col) {
                case SQLITE_NULL:
                    row.append(.null); bytes += 1
                case SQLITE_INTEGER:
                    row.append(.integer(sqlite3_column_int64(stmt, col))); bytes += 8
                case SQLITE_FLOAT:
                    row.append(.real(sqlite3_column_double(stmt, col))); bytes += 8
                case SQLITE_TEXT:
                    let len = Int(sqlite3_column_bytes(stmt, col))
                    guard len <= maximumBytes - bytes else { throw UsageIndexError.resourceLimited }
                    bytes += len
                    guard let ptr = sqlite3_column_text(stmt, col) else { throw UsageIndexError.cacheInvalid }
                    row.append(.text(String(decoding: UnsafeBufferPointer(start: ptr, count: len), as: UTF8.self)))
                case SQLITE_BLOB:
                    let len = Int(sqlite3_column_bytes(stmt, col))
                    guard len <= maximumBytes - bytes else { throw UsageIndexError.resourceLimited }
                    bytes += len
                    if len == 0 {
                        row.append(.blob(Data()))
                    } else if let ptr = sqlite3_column_blob(stmt, col) {
                        row.append(.blob(Data(bytes: ptr, count: len)))
                    } else {
                        throw UsageIndexError.cacheInvalid
                    }
                default:
                    throw UsageIndexError.cacheInvalid
                }
                guard bytes <= maximumBytes else { throw UsageIndexError.resourceLimited }
            }
            out.append(row)
        }
    }

    /// Streams rows one by one to keep memory bounded without allocating an intermediate matrix.
    func forEachRow(
        _ sql: String,
        _ values: [WarehouseSQLValue] = [],
        maximumRows: Int = 200_000,
        _ body: (OpaquePointer) throws -> Void
    ) throws {
        let stmt = try prepare(sql, values)
        defer { sqlite3_finalize(stmt) }
        var count = 0
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { return }
            guard rc == SQLITE_ROW else { throw databaseError() }
            count += 1
            guard count <= maximumRows else { throw UsageIndexError.resourceLimited }
            try body(stmt)
        }
    }

    func scalar(_ sql: String, _ values: [WarehouseSQLValue] = []) throws -> Int64? {
        try rows(sql, values, limit: 1).first?.first?.integer
    }

    func scalarText(_ sql: String, _ values: [WarehouseSQLValue] = []) throws -> String? {
        try rows(sql, values, limit: 1).first?.first?.text
    }

    func lastInsertRowID() -> Int64 {
        guard let database else { return 0 }
        return sqlite3_last_insert_rowid(database)
    }

    // MARK: - Meta

    func meta(_ key: String) throws -> String? {
        try scalarText("SELECT value FROM warehouse_meta WHERE key = ?", [.text(key)])
    }

    func setMeta(_ key: String, value: String) throws {
        try execute(
            "INSERT INTO warehouse_meta(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            [.text(key), .text(value)]
        )
    }

    // MARK: - Cursor Operations

    func loadCursor(sourcePK: Int64) throws -> WarehouseSourceCursor? {
        let result = try rows(Self.cursorSelectSQL + " WHERE source_pk = ?", [.integer(sourcePK)], limit: 1)
        return result.first.flatMap(Self.decodeCursor)
    }

    func loadCursor(runtime: String, logicalID: String) throws -> WarehouseSourceCursor? {
        let result = try rows(Self.cursorSelectSQL + " WHERE runtime = ? AND logical_id = ?",
                              [.text(runtime), .text(logicalID)], limit: 1)
        return result.first.flatMap(Self.decodeCursor)
    }

    func allCursorDigests() throws -> [String: WarehouseCursorDigest] {
        var map: [String: WarehouseCursorDigest] = [:]
        try forEachRow("""
            SELECT source_pk, runtime, logical_id, source_updated_ms, status, file_format,
                   stamp_json, needs_rebuild, thread_model, project_key, source_kind
            FROM source_cursor
            """) { stmt in
            let pk = sqlite3_column_int64(stmt, 0)
            let runtime = Self.colText(stmt, 1) ?? ""
            let logical = Self.colText(stmt, 2) ?? ""
            let updated = sqlite3_column_int64(stmt, 3)
            let status = Self.colText(stmt, 4) ?? "pending"
            let format = Self.colText(stmt, 5) ?? "unknown"
            let stamp = Self.colText(stmt, 6) ?? "{}"
            let rebuild = sqlite3_column_int64(stmt, 7) != 0
            let model = Self.colText(stmt, 8)
            let projectKey = Self.colText(stmt, 9) ?? ""
            let sourceKind = Self.colText(stmt, 10) ?? "main"
            map["\(runtime):\(logical)"] = WarehouseCursorDigest(
                sourcePK: pk, runtime: runtime, logicalID: logical,
                sourceUpdatedMs: updated, status: status, fileFormat: format,
                stampJSON: stamp, needsRebuild: rebuild, threadModel: model,
                projectKey: projectKey, sourceKind: sourceKind
            )
        }
        return map
    }

    @discardableResult
    func upsertDiscoveredSource(_ meta: DiscoveredSourceMeta) throws -> Int64 {
        if let existing = try loadCursor(runtime: meta.runtime, logicalID: meta.logicalID) {
            let metaChanged = existing.threadModel != meta.threadModel
                || existing.projectKey != meta.projectKey
                || existing.sourceKind != meta.sourceKind
                || existing.automationID != meta.automationID
            let nextNeedsRebuild = existing.needsRebuild || metaChanged
            let nextStatus: String = (metaChanged || existing.status == "missing_preserved" || meta.updatedAtMs != existing.sourceUpdatedMs)
                ? "pending"
                : existing.status
            let resetRetry: Int64 = (nextStatus == "pending") ? 0 : existing.retryAfterMs
            try execute("""
                UPDATE source_cursor
                SET source_updated_ms = ?, created_at_ms = CASE WHEN created_at_ms = 0 THEN ? ELSE created_at_ms END,
                    source_kind = ?, project_key = ?, project_name = ?, automation_id = ?, thread_model = ?,
                    needs_rebuild = ?, status = ?, retry_after_ms = ?
                WHERE source_pk = ?
                """, [
                    .integer(meta.updatedAtMs), .integer(meta.createdAtMs),
                    .text(meta.sourceKind), .text(meta.projectKey), .text(meta.projectName),
                    meta.automationID.map(WarehouseSQLValue.text) ?? .null,
                    meta.threadModel.map(WarehouseSQLValue.text) ?? .null,
                    .integer(nextNeedsRebuild ? 1 : 0), .text(nextStatus), .integer(resetRetry),
                    .integer(existing.sourcePK)
                ])
            return existing.sourcePK
        }

        try execute("""
            INSERT INTO source_cursor(
                runtime, logical_id, file_format, stamp_json, logical_offset, parser_state_json,
                source_updated_ms, created_at_ms, source_kind, project_key, project_name,
                automation_id, thread_model, status
            ) VALUES (?, ?, 'unknown', '{}', 0, '{}', ?, ?, ?, ?, ?, ?, ?, 'pending')
            """, [
                .text(meta.runtime), .text(meta.logicalID),
                .integer(meta.updatedAtMs), .integer(meta.createdAtMs),
                .text(meta.sourceKind), .text(meta.projectKey), .text(meta.projectName),
                meta.automationID.map(WarehouseSQLValue.text) ?? .null,
                meta.threadModel.map(WarehouseSQLValue.text) ?? .null
            ])
        return lastInsertRowID()
    }

    // MARK: - Signature Chunks (4 KiB fixed chunks, O(1) append, zero O(N^2) WAL amplification)

    func appendSignatureChunks(sourcePK: Int64, kind: String, newBytes: Data) throws {
        guard !newBytes.isEmpty, newBytes.count % 16 == 0 else { return }
        let last = try rows(
            "SELECT chunk_idx, item_count, hashes FROM source_sig_chunk WHERE source_pk=? AND kind=? ORDER BY chunk_idx DESC LIMIT 1",
            [.integer(sourcePK), .text(kind)], limit: 1
        ).first

        var chunkIdx = last?[0].integer ?? 0
        var existingCount = Int(last?[1].integer ?? 0)
        var tailBlob = last?[2].blob ?? Data()
        let base = newBytes.startIndex
        var offset = 0
        let cap = WarehouseSchema.sigChunkCapacity

        if existingCount > 0 && existingCount < cap {
            let takeItems = min(cap - existingCount, (newBytes.count - offset) / 16)
            let takeBytes = takeItems * 16
            tailBlob.append(newBytes[(base + offset)..<(base + offset + takeBytes)])
            existingCount += takeItems
            offset += takeBytes
            try execute(
                "UPDATE source_sig_chunk SET item_count=?, hashes=? WHERE source_pk=? AND kind=? AND chunk_idx=?",
                [.integer(Int64(existingCount)), .blob(tailBlob), .integer(sourcePK), .text(kind), .integer(chunkIdx)]
            )
            chunkIdx += 1
        } else if existingCount == cap {
            chunkIdx += 1
        }

        while offset < newBytes.count {
            let takeItems = min(cap, (newBytes.count - offset) / 16)
            let takeBytes = takeItems * 16
            let slice = Data(newBytes[(base + offset)..<(base + offset + takeBytes)])
            try execute(
                "INSERT INTO source_sig_chunk(source_pk, kind, chunk_idx, item_count, hashes) VALUES (?,?,?,?,?)",
                [.integer(sourcePK), .text(kind), .integer(chunkIdx), .integer(Int64(takeItems)), .blob(slice)]
            )
            chunkIdx += 1
            offset += takeBytes
        }
    }

    func signatureCount(sourcePK: Int64, kind: String) throws -> Int {
        Int(try scalar("SELECT COALESCE(SUM(item_count), 0) FROM source_sig_chunk WHERE source_pk=? AND kind=?",
                       [.integer(sourcePK), .text(kind)]) ?? 0)
    }

    /// Reads up to `maxItems` consecutive 16-byte hashes starting at `startIndex`.
    func readSignatureWindow(sourcePK: Int64, kind: String, startIndex: Int, maxItems: Int = 2048) throws -> Data {
        guard startIndex >= 0, maxItems > 0 else { return Data() }
        let cap = WarehouseSchema.sigChunkCapacity
        let firstChunk = Int64(startIndex / cap)
        let lastChunk = Int64((startIndex + maxItems - 1) / cap)
        var out = Data()
        var needed = maxItems
        var inChunkOffset = startIndex % cap

        let chunkRows = try rows(
            "SELECT chunk_idx, item_count, hashes FROM source_sig_chunk WHERE source_pk=? AND kind=? AND chunk_idx BETWEEN ? AND ? ORDER BY chunk_idx ASC",
            [.integer(sourcePK), .text(kind), .integer(firstChunk), .integer(lastChunk)],
            limit: Int(lastChunk - firstChunk + 2)
        )
        for row in chunkRows {
            guard needed > 0, let count = row[1].integer, let blob = row[2].blob else { break }
            let available = Int(count) - inChunkOffset
            if available > 0 {
                let take = min(available, needed)
                let startByte = blob.startIndex + inChunkOffset * 16
                let endByte = startByte + take * 16
                if endByte <= blob.endIndex {
                    out.append(blob[startByte..<endByte])
                    needed -= take
                }
            }
            inChunkOffset = 0
        }
        return out
    }

    // MARK: - Maintenance & Storage Budget

    func runDailyCompaction(nowMs: Int64) throws {
        let cutoff = nowMs - 35 * 86_400_000
        let maxBatches = 64
        for _ in 0..<maxBatches {
            var deleted = 0
            try transaction {
                try execute("DELETE FROM dwd_inference_sample_35d WHERE rowid IN (SELECT rowid FROM dwd_inference_sample_35d WHERE completed_at_ms < ? LIMIT \(Self.compactionBatchLimit))", [.integer(cutoff)])
                deleted += Int(database.map { sqlite3_changes($0) } ?? 0)
                try execute("DELETE FROM dwd_leadership_interval_35d WHERE rowid IN (SELECT rowid FROM dwd_leadership_interval_35d WHERE end_ms < ? LIMIT \(Self.compactionBatchLimit))", [.integer(cutoff)])
                deleted += Int(database.map { sqlite3_changes($0) } ?? 0)
            }
            if deleted < Self.compactionBatchLimit { break }
        }
        try execute("PRAGMA incremental_vacuum(\(Self.compactionBatchLimit))")
        try checkpointWAL()
    }

    func checkpointWAL() throws {
        guard let database else { return }
        var logFrames: Int32 = 0
        var checkpointed: Int32 = 0
        _ = sqlite3_wal_checkpoint_v2(database, nil, SQLITE_CHECKPOINT_PASSIVE, &logFrames, &checkpointed)
        try? protectFiles()
    }

    func databaseByteSize() -> Int64 {
        let fm = FileManager.default
        var total: Int64 = 0
        for name in [Self.databaseFileName, Self.databaseFileName + "-wal", Self.databaseFileName + "-shm"] {
            let path = directory.appendingPathComponent(name).path
            if let size = (try? fm.attributesOfItem(atPath: path))?[.size] as? NSNumber {
                total += size.int64Value
            }
        }
        return total
    }

    // MARK: - SQLite Internals

    private static let cursorSelectSQL = """
        SELECT source_pk, runtime, logical_id, parent_logical_id, file_format, stamp_json,
               logical_offset, parser_state_json, source_updated_ms, created_at_ms,
               source_kind, project_key, project_name, automation_id, thread_model,
               saw_token_event, raw_token_event_count, raw_inference_event_count,
               fork_prefix_tokens, fork_prefix_inferences, token_prefix_locked, inference_prefix_locked,
               sig_epoch, status, needs_rebuild, fail_count, retry_after_ms, last_error_code, last_parsed_at_ms
        FROM source_cursor
        """

    private static func decodeCursor(_ r: [WarehouseSQLValue]) -> WarehouseSourceCursor? {
        guard r.count >= 29,
              let pk = r[0].integer, let runtime = r[1].text, let logical = r[2].text else { return nil }
        return WarehouseSourceCursor(
            sourcePK: pk,
            runtime: runtime,
            logicalID: logical,
            parentLogicalID: r[3].text,
            fileFormat: r[4].text ?? "unknown",
            stampJSON: r[5].text ?? "{}",
            logicalOffset: UInt64(max(0, r[6].integer ?? 0)),
            parserStateJSON: r[7].text ?? "{}",
            sourceUpdatedMs: r[8].integer ?? 0,
            createdAtMs: r[9].integer ?? 0,
            sourceKind: r[10].text ?? "main",
            projectKey: r[11].text ?? "",
            projectName: r[12].text ?? "",
            automationID: r[13].text,
            threadModel: r[14].text,
            sawTokenEvent: (r[15].integer ?? 0) != 0,
            rawTokenEventCount: Int(r[16].integer ?? 0),
            rawInferenceEventCount: Int(r[17].integer ?? 0),
            forkPrefixTokens: Int(r[18].integer ?? 0),
            forkPrefixInferences: Int(r[19].integer ?? 0),
            tokenPrefixLocked: (r[20].integer ?? 0) != 0,
            inferencePrefixLocked: (r[21].integer ?? 0) != 0,
            sigEpoch: r[22].integer ?? 0,
            status: r[23].text ?? "pending",
            needsRebuild: (r[24].integer ?? 0) != 0,
            failCount: Int(r[25].integer ?? 0),
            retryAfterMs: r[26].integer ?? 0,
            lastErrorCode: r[27].text,
            lastParsedAtMs: r[28].integer ?? 0
        )
    }

    static func colText(_ stmt: OpaquePointer, _ col: Int32) -> String? {
        guard sqlite3_column_type(stmt, col) != SQLITE_NULL,
              let ptr = sqlite3_column_text(stmt, col) else { return nil }
        let len = Int(sqlite3_column_bytes(stmt, col))
        return String(decoding: UnsafeBufferPointer(start: ptr, count: len), as: UTF8.self)
    }

    private func prepare(_ sql: String, _ values: [WarehouseSQLValue]) throws -> OpaquePointer {
        guard let database else { throw UsageIndexError.databaseFailure }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw databaseError()
        }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, val) in values.enumerated() {
            let idx = Int32(i + 1)
            let rc: Int32
            switch val {
            case .null:
                rc = sqlite3_bind_null(stmt, idx)
            case .integer(let v):
                rc = sqlite3_bind_int64(stmt, idx, v)
            case .real(let v):
                rc = sqlite3_bind_double(stmt, idx, v)
            case .text(let s):
                rc = s.withCString { sqlite3_bind_text(stmt, idx, $0, -1, transient) }
            case .blob(let d):
                if d.isEmpty {
                    rc = sqlite3_bind_zeroblob(stmt, idx, 0)
                } else {
                    rc = d.withUnsafeBytes { buf in
                        sqlite3_bind_blob(stmt, idx, buf.baseAddress, Int32(buf.count), transient)
                    }
                }
            }
            guard rc == SQLITE_OK else {
                sqlite3_finalize(stmt)
                throw databaseError()
            }
        }
        return stmt
    }

    private func databaseError() -> UsageIndexError {
        guard let database else { return .databaseFailure }
        switch sqlite3_errcode(database) {
        case SQLITE_BUSY, SQLITE_LOCKED: return .indexBusy
        case SQLITE_FULL: return .diskFull
        case SQLITE_INTERRUPT: return .cancelled
        case SQLITE_CORRUPT, SQLITE_NOTADB: return .cacheInvalid
        default: return .databaseFailure
        }
    }
}
