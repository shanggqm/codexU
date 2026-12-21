import CryptoKit
import Darwin
import Foundation
import SQLite3

struct WarehouseStatFingerprint: Equatable {
    var codexDBStamp: String = ""
    var claudeDirStamp: String = ""
    var antigravityStamp: String = ""
}

enum WarehouseDetectionMode {
    case hotTodayOnly       // P0 fast path: indexed query on state_5 updated_at >= todayStart - 3600 (<2ms)
    case diffIfStatChanged  // Normal periodic tick: O(1) stat check -> 0 writes when idle; 20ms memory diff when changed
    case dailyReconcile     // Daily T+1 full reconcile: captures overnight .jsonl -> .jsonl.zst archival & restored files
}

struct DiscoveredSourceMeta: Equatable {
    let runtime: String
    let logicalID: String
    let rawLocator: String
    let locatorRank: String
    let threadModel: String?
    let projectPath: String
    let projectKey: String
    let projectName: String
    let sourceKind: String
    let automationID: String?
    let createdAtMs: Int64
    let updatedAtMs: Int64
    let parentLogicalID: String?

    init(
        runtime: String,
        logicalID: String,
        rawLocator: String,
        locatorRank: String,
        threadModel: String?,
        projectPath: String,
        projectKey: String,
        projectName: String,
        sourceKind: String,
        automationID: String?,
        createdAtMs: Int64,
        updatedAtMs: Int64,
        parentLogicalID: String? = nil
    ) {
        self.runtime = runtime
        self.logicalID = logicalID
        self.rawLocator = rawLocator
        self.locatorRank = locatorRank
        self.threadModel = threadModel
        self.projectPath = projectPath
        self.projectKey = projectKey
        self.projectName = projectName
        self.sourceKind = sourceKind
        self.automationID = automationID
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
        self.parentLogicalID = parentLogicalID
    }
}

struct WarehouseDetectionResult {
    let changed: Bool
    let scanComplete: Bool
    let newFingerprint: WarehouseStatFingerprint
    let hotSources: [DiscoveredSourceMeta]
    let backfillSources: [DiscoveredSourceMeta]
    let disappearedPKs: [Int64]
    let projectPathByKey: [String: String]
    let locatorByKey: [String: DiscoveredSourceMeta]
}

final class WarehouseChangeDetector {
    static func normalizeEpochMilliseconds(_ raw: Int64) -> Int64 {
        guard raw > 0 else { return 0 }
        return raw > 10_000_000_000 ? raw : raw * 1000
    }

    static func resolveCodexStateDB(home: URL) -> URL? {
        let candidates = [
            home.appendingPathComponent(".codex/state_5.sqlite"),
            home.appendingPathComponent(".codex/sqlite/state_5.sqlite")
        ]
        for candidate in candidates {
            if SymlinkSafeFileSystem.statRegularFile(atPath: candidate.path) != nil {
                return candidate.resolvingSymlinksInPath()
            }
        }
        return nil
    }

    func detect(
        context: RuntimeLoadContext,
        previous: WarehouseStatFingerprint,
        knownCursors: [String: WarehouseCursorDigest],
        mode: WarehouseDetectionMode
    ) throws -> WarehouseDetectionResult {
        var next = previous
        let nowMs = Int64(context.now.timeIntervalSince1970 * 1000)
        let todayStartSec = Int64(context.statistics.startOfDay(for: context.now).timeIntervalSince1970)
        let hotThresholdSec = todayStartSec - 3600
        let hotThresholdMs = hotThresholdSec * 1000
        let hasExpiredCodexBackoff = knownCursors.values.contains {
            $0.runtime == "codex" && $0.status == "corrupt_backoff" && $0.retryAfterMs <= nowMs
        }
        let hasExpiredClaudeBackoff = knownCursors.values.contains {
            $0.runtime == "claude-code" && $0.status == "corrupt_backoff" && $0.retryAfterMs <= nowMs
        }
        let hasExpiredAgyBackoff = knownCursors.values.contains {
            $0.runtime == "antigravity" && $0.status == "corrupt_backoff" && $0.retryAfterMs <= nowMs
        }

        let codexDB = Self.resolveCodexStateDB(home: context.homeDirectory)
        var codexRows: [DiscoveredSourceMeta] = []
        var ranFullCodexScan = false
        var codexScanComplete = true
        var projectPaths: [String: String] = [:]
        var locatorByKey: [String: DiscoveredSourceMeta] = [:]

        if let codexDB {
            let dbStamp = fileAndWALStamp(codexDB)
            let shouldScan = (mode != .diffIfStatChanged)
                || (dbStamp != previous.codexDBStamp)
                || knownCursors.isEmpty
                || hasExpiredCodexBackoff

            if shouldScan {
                let minSec: Int64? = (mode == .hotTodayOnly) ? hotThresholdSec : nil
                let codexRes = try readCodexThreads(databaseURL: codexDB, minUpdatedSec: minSec)
                codexRows = codexRes.rows
                codexScanComplete = codexRes.complete
                if codexScanComplete {
                    next.codexDBStamp = dbStamp
                }
                ranFullCodexScan = (minSec == nil && codexScanComplete)
                for row in codexRows {
                    locatorByKey["\(row.runtime):\(row.logicalID)"] = row
                    if !row.projectPath.isEmpty {
                        projectPaths[row.projectKey] = row.projectPath
                    }
                }
            }
        }

        let claudeRoot = context.homeDirectory.appendingPathComponent(".claude/projects")
        let claudeRootExists = SymlinkSafeFileSystem.statDirectory(atPath: claudeRoot.path) != nil
        let claudeRootHasEntry = !claudeRootExists && SymlinkSafeFileSystem.entryExistsOrIsSymlink(atPath: claudeRoot.path)
        let claudeStamp = computeClaudeDirStamp(root: claudeRoot, hasInaccessibleEntry: claudeRootHasEntry)
        var claudeRows: [DiscoveredSourceMeta] = []
        var ranFullClaudeScan = false
        var claudeScanComplete = !claudeRootHasEntry
        if mode != .diffIfStatChanged || claudeStamp != previous.claudeDirStamp || (knownCursors.isEmpty && claudeRootExists) || hasExpiredClaudeBackoff {
            if claudeRootExists {
                let claudeRes = try discoverClaudeSources(root: claudeRoot)
                claudeRows = claudeRes.rows
                claudeScanComplete = claudeRes.complete
                for row in claudeRows {
                    locatorByKey["\(row.runtime):\(row.logicalID)"] = row
                    if !row.projectPath.isEmpty {
                        projectPaths[row.projectKey] = row.projectPath
                    }
                }
            }
            if claudeScanComplete {
                next.claudeDirStamp = claudeStamp
                ranFullClaudeScan = true
            }
        }

        let agyRoots = AntigravitySourceRoots.existingRoots(home: context.homeDirectory)
        let hasAgyEntry = AntigravitySourceRoots.hasAnyConfiguredRootEntry(home: context.homeDirectory)
        let agyStamp = computeAntigravityStamp(roots: agyRoots, hasConfiguredEntry: hasAgyEntry)
        var agyRows: [DiscoveredSourceMeta] = []
        var ranFullAgyScan = false
        var agyScanComplete = !(agyRoots.isEmpty && hasAgyEntry)
        let hasKnownAgy = knownCursors.values.contains { $0.runtime == "antigravity" }
        if mode != .diffIfStatChanged
            || agyStamp != previous.antigravityStamp
            || (knownCursors.isEmpty && !agyRoots.isEmpty)
            || (hasKnownAgy && agyRoots.isEmpty)
            || hasExpiredAgyBackoff
        {
            if !(agyRoots.isEmpty && hasAgyEntry) {
                let agyHotMs: Int64? = (mode == .hotTodayOnly) ? hotThresholdMs : nil
                let agyRes = discoverAntigravitySources(roots: agyRoots, hotThresholdMs: agyHotMs)
                agyRows = agyRes.rows
                agyScanComplete = agyRes.complete
                for row in agyRows {
                    locatorByKey["\(row.runtime):\(row.logicalID)"] = row
                    if !row.projectPath.isEmpty {
                        projectPaths[row.projectKey] = row.projectPath
                    }
                }
                if agyScanComplete {
                    next.antigravityStamp = agyStamp
                    ranFullAgyScan = (agyHotMs == nil)
                }
            }
        }

        var candidates: [DiscoveredSourceMeta] = []
        for meta in (codexRows + claudeRows + agyRows) {
            let key = "\(meta.runtime):\(meta.logicalID)"
            guard let existing = knownCursors[key] else {
                candidates.append(meta)
                continue
            }
            if existing.status == "missing_preserved" {
                // Only re-queue a missing source if its file has actually reappeared on disk.
                let resolved = UsageSourceAccess.resolvedURL(URL(fileURLWithPath: meta.rawLocator))
                if SymlinkSafeFileSystem.statRegularFile(atPath: resolved.path) != nil {
                    candidates.append(meta)
                }
                continue
            }
            let isHot = meta.updatedAtMs >= hotThresholdMs
            let fileChanged = (isHot || mode == .dailyReconcile)
                && didFileStatChange(rawLocator: meta.rawLocator, stampJSON: existing.stampJSON)
            let metaChanged = meta.threadModel != existing.threadModel
                || meta.projectKey != existing.projectKey
                || meta.sourceKind != existing.sourceKind
            let backoffExpired = existing.status == "corrupt_backoff" && existing.retryAfterMs <= nowMs
            if existing.needsRebuild
                || existing.status == "pending"
                || backoffExpired
                || meta.updatedAtMs != existing.sourceUpdatedMs
                || fileChanged
                || metaChanged
            {
                candidates.append(meta)
            }
        }

        var disappeared: [Int64] = []
        if ranFullCodexScan || ranFullClaudeScan || ranFullAgyScan {
            let liveKeys = Set(locatorByKey.keys)
            for (key, digest) in knownCursors {
                let scanned: Bool
                switch digest.runtime {
                case "codex":       scanned = ranFullCodexScan
                case "claude-code": scanned = ranFullClaudeScan
                case "antigravity": scanned = ranFullAgyScan
                default:            scanned = false
                }
                if scanned,
                   !liveKeys.contains(key),
                   digest.status != "missing_preserved" {
                    disappeared.append(digest.sourcePK)
                }
            }
        }

        candidates.sort { $0.updatedAtMs > $1.updatedAtMs }
        let hot = candidates.filter { $0.updatedAtMs >= hotThresholdMs }
        let rawBackfill = candidates.filter { $0.updatedAtMs < hotThresholdMs }
        let backfill = Self.interleaveBackfillByRuntime(rawBackfill)
        let changed = !candidates.isEmpty || !disappeared.isEmpty || next != previous
        let scanComplete = codexScanComplete && claudeScanComplete && agyScanComplete

        return WarehouseDetectionResult(
            changed: changed,
            scanComplete: scanComplete,
            newFingerprint: next,
            hotSources: hot,
            backfillSources: backfill,
            disappearedPKs: disappeared,
            projectPathByKey: projectPaths,
            locatorByKey: locatorByKey
        )
    }

    /// Fair cross-runtime interleaving for cold/large backfill queues:
    /// Round-robins the newest `seedPerRuntime` sources from each runtime first so Codex, Claude Code,
    /// and Antigravity all surface recent stats within seconds even when one runtime has thousands of files,
    /// then drains remaining historical sources reverse-chronologically.
    static func interleaveBackfillByRuntime(
        _ sortedDescending: [DiscoveredSourceMeta],
        seedPerRuntime: Int = 24
    ) -> [DiscoveredSourceMeta] {
        guard sortedDescending.count > 1, seedPerRuntime > 0 else { return sortedDescending }
        let preferredOrder = ["codex", "claude-code", "antigravity"]
        var buckets: [String: [DiscoveredSourceMeta]] = [:]
        var extraRuntimes: [String] = []
        for item in sortedDescending {
            if buckets[item.runtime] == nil {
                buckets[item.runtime] = []
                if !preferredOrder.contains(item.runtime) {
                    extraRuntimes.append(item.runtime)
                }
            }
            buckets[item.runtime]?.append(item)
        }
        let runtimes = preferredOrder.filter { buckets[$0] != nil } + extraRuntimes.sorted()
        guard runtimes.count > 1 else { return sortedDescending }

        var seed: [DiscoveredSourceMeta] = []
        seed.reserveCapacity(min(sortedDescending.count, runtimes.count * seedPerRuntime))
        var consumedCounts: [String: Int] = [:]
        for round in 0..<seedPerRuntime {
            var addedAny = false
            for rt in runtimes {
                guard let list = buckets[rt], round < list.count else { continue }
                seed.append(list[round])
                consumedCounts[rt] = round + 1
                addedAny = true
            }
            if !addedAny { break }
        }

        var remainder: [DiscoveredSourceMeta] = []
        remainder.reserveCapacity(max(0, sortedDescending.count - seed.count))
        for rt in runtimes {
            guard let list = buckets[rt] else { continue }
            let offset = consumedCounts[rt] ?? 0
            if offset < list.count {
                remainder.append(contentsOf: list[offset...])
            }
        }
        remainder.sort { $0.updatedAtMs > $1.updatedAtMs }
        return seed + remainder
    }

    /// O(1) point lookup in `state_5.sqlite` for an unindexed historical parent thread during P0 bootstrap.
    func lookupSingleCodexThread(databaseURL: URL, logicalID: String) throws -> DiscoveredSourceMeta? {
        try readCodexThreads(databaseURL: databaseURL, minUpdatedSec: nil, singleID: logicalID).rows.first
    }

    /// Reads Codex threads handling all `updated_at` / `updated_at_ms` column combinations.
    func readCodexThreads(
        databaseURL: URL,
        minUpdatedSec: Int64?,
        singleID: String? = nil,
        deadlineSeconds: Double = 3
    ) throws -> (rows: [DiscoveredSourceMeta], complete: Bool) {
        var db: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db else {
            if let db { sqlite3_close(db) }
            throw UsageIndexError.cacheInvalid
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 100)

        let deadline = Deadline(seconds: deadlineSeconds)
        sqlite3_progress_handler(db, 1000, { ptr in
            guard let ptr else { return 1 }
            return Unmanaged<Deadline>.fromOpaque(ptr).takeUnretainedValue().expired ? 1 : 0
        }, Unmanaged.passUnretained(deadline).toOpaque())
        defer { sqlite3_progress_handler(db, 0, nil, nil) }

        guard sqlite3_exec(db, "BEGIN", nil, nil, nil) == SQLITE_OK else { throw UsageIndexError.indexBusy }
        defer { sqlite3_exec(db, "ROLLBACK", nil, nil, nil) }

        var cols = Set<String>()
        var schemaStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(threads)", -1, &schemaStmt, nil) == SQLITE_OK,
              let schemaStmt else { throw UsageIndexError.cacheInvalid }
        while sqlite3_step(schemaStmt) == SQLITE_ROW {
            if let ptr = sqlite3_column_text(schemaStmt, 1) { cols.insert(String(cString: ptr)) }
        }
        sqlite3_finalize(schemaStmt)

        let hasUpdatedSec = cols.contains("updated_at")
        let hasUpdatedMs = cols.contains("updated_at_ms")
        let updatedExpr: String
        if hasUpdatedMs && hasUpdatedSec {
            updatedExpr = "COALESCE(updated_at_ms, updated_at * 1000)"
        } else if hasUpdatedMs {
            updatedExpr = "updated_at_ms"
        } else if hasUpdatedSec {
            updatedExpr = "updated_at"
        } else {
            updatedExpr = "0"
        }

        let hasCreatedSec = cols.contains("created_at")
        let hasCreatedMs = cols.contains("created_at_ms")
        let createdExpr: String
        if hasCreatedMs && hasCreatedSec {
            createdExpr = "COALESCE(created_at_ms, created_at * 1000)"
        } else if hasCreatedMs {
            createdExpr = "created_at_ms"
        } else if hasCreatedSec {
            createdExpr = "created_at"
        } else {
            createdExpr = "0"
        }
        let modelExpr = cols.contains("model") ? "model" : "NULL"
        let cwdExpr = cols.contains("cwd") ? "cwd" : "''"
        let kindExpr = cols.contains("thread_source") ? "thread_source" : "NULL"
        let autoExpr = (cols.contains("title") && cols.contains("thread_source")) ? """
            CASE WHEN thread_source='automation' AND instr(title,'Automation ID: ')>0
            THEN substr(substr(title,instr(title,'Automation ID: ')+15),1,
                 CASE WHEN instr(substr(title,instr(title,'Automation ID: ')+15),char(10))>0
                      THEN instr(substr(title,instr(title,'Automation ID: ')+15),char(10))-1
                      ELSE length(title) END)
            ELSE NULL END
            """ : "NULL"

        var whereClauses = ["rollout_path IS NOT NULL", "rollout_path <> ''"]
        var bindMinValue: Int64?
        if singleID != nil {
            whereClauses.append("id = ?")
        } else if let minUpdatedSec {
            if hasUpdatedSec {
                whereClauses.append("updated_at >= ?")
                bindMinValue = minUpdatedSec
            } else if hasUpdatedMs {
                whereClauses.append("updated_at_ms >= ?")
                bindMinValue = minUpdatedSec * 1000
            }
        }
        let sql = """
            SELECT id, rollout_path, \(modelExpr), \(cwdExpr), \(updatedExpr), \(createdExpr), \(kindExpr), \(autoExpr)
            FROM threads
            WHERE \(whereClauses.joined(separator: " AND "))
            ORDER BY id
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw UsageIndexError.cacheInvalid
        }
        defer { sqlite3_finalize(stmt) }

        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        if let singleID {
            _ = singleID.withCString { sqlite3_bind_text(stmt, 1, $0, -1, transient) }
        } else if let bindMinValue {
            sqlite3_bind_int64(stmt, 1, bindMinValue)
        }

        var result: [DiscoveredSourceMeta] = []
        var completed = false
        while !deadline.expired {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { completed = true; break }
            if rc == SQLITE_INTERRUPT { break }
            guard rc == SQLITE_ROW else { throw UsageIndexError.databaseFailure }
            guard let id = WarehouseStore.colText(stmt, 0), !id.isEmpty,
                  let locator = WarehouseStore.colText(stmt, 1), !locator.isEmpty else { continue }
            let model = WarehouseStore.colText(stmt, 2)
            let cwd = WarehouseStore.colText(stmt, 3) ?? ""
            let updatedMs = Self.normalizeEpochMilliseconds(sqlite3_column_int64(stmt, 4))
            let createdMs = Self.normalizeEpochMilliseconds(sqlite3_column_int64(stmt, 5))
            let rawKind = WarehouseStore.colText(stmt, 6)?.lowercased() ?? "main"
            let sourceKind: String
            switch rawKind {
            case "subagent": sourceKind = "subagent"
            case "automation": sourceKind = "automation"
            default: sourceKind = "main"
            }
            let autoID = WarehouseStore.colText(stmt, 7)
            let projectKey = UsageLeadershipAdapter.projectID(runtime: "codex", path: cwd)
            let projectName = cwd.isEmpty ? "未归类" : URL(fileURLWithPath: cwd).lastPathComponent
            result.append(DiscoveredSourceMeta(
                runtime: "codex",
                logicalID: id,
                rawLocator: locator,
                locatorRank: id,
                threadModel: model,
                projectPath: cwd,
                projectKey: projectKey,
                projectName: projectName,
                sourceKind: sourceKind,
                automationID: autoID,
                createdAtMs: createdMs,
                updatedAtMs: updatedMs
            ))
        }
        return (result, completed)
    }

    private func discoverClaudeSources(root: URL) throws -> (rows: [DiscoveredSourceMeta], complete: Bool) {
        var out: [DiscoveredSourceMeta] = []
        let rootPath = root.standardizedFileURL.path
        let res = try UsageSourceDiscovery.claude(root: root) { page in
            for src in page {
                let updatedMs = Self.normalizeEpochMilliseconds(src.updatedAt)
                let rank = src.locator.hasPrefix(rootPath)
                    ? String(src.locator.dropFirst(rootPath.count))
                    : src.locator
                let projectKey = UsageLeadershipAdapter.projectID(runtime: "claude-code", path: src.project)
                let projectName = src.project.isEmpty ? "Claude Code" : URL(fileURLWithPath: src.project).lastPathComponent
                out.append(DiscoveredSourceMeta(
                    runtime: "claude-code",
                    logicalID: src.logicalID,
                    rawLocator: src.locator,
                    locatorRank: rank,
                    threadModel: nil,
                    projectPath: src.project,
                    projectKey: projectKey,
                    projectName: projectName,
                    sourceKind: src.locator.contains("/subagents/") ? "subagent" : "main",
                    automationID: nil,
                    createdAtMs: 0,
                    updatedAtMs: updatedMs
                ))
            }
        }
        return (out, res.complete)
    }

    private struct AntigravitySummaryMeta {
        let workspacePath: String
        let parentConversationID: String
        let updatedMs: Int64
    }

    private func resolveAntigravityTranscript(in resolvedConvDir: URL) -> (url: URL, stat: stat)? {
        let logsDir = resolvedConvDir
            .appendingPathComponent(".system_generated", isDirectory: true)
            .appendingPathComponent("logs", isDirectory: true)
        let compactURL = logsDir.appendingPathComponent("transcript.jsonl")
        if let st = SymlinkSafeFileSystem.statRegularFile(atPath: compactURL.path), st.st_size > 0 {
            return (compactURL, st)
        }
        let fullURL = logsDir.appendingPathComponent("transcript_full.jsonl")
        if let st = SymlinkSafeFileSystem.statRegularFile(atPath: fullURL.path), st.st_size > 0 {
            return (fullURL, st)
        }
        return nil
    }

    private func discoverAntigravitySources(
        roots: [URL],
        hotThresholdMs: Int64?
    ) -> (rows: [DiscoveredSourceMeta], complete: Bool) {
        guard !roots.isEmpty else { return ([], true) }
        let fm = FileManager.default
        struct Candidate {
            let meta: DiscoveredSourceMeta
            let mtimeNsec: Int64
            let rootPriority: Int
        }
        var dedupByConversation: [String: Candidate] = [:]
        var complete = true

        for (rootIdx, root) in roots.enumerated() {
            let summaries = readAntigravitySummaryMetadata(
                dbURL: root.appendingPathComponent("conversation_summaries.db")
            )
            let brainCandidate = root.appendingPathComponent("brain", isDirectory: true)
            let brainState = SymlinkSafeFileSystem.inspectDirectoryAccess(
                at: brainCandidate,
                stopAtAncestor: root,
                verifyReadable: true
            )
            let brainURL: URL
            switch brainState {
            case .accessible(let resolved):
                brainURL = resolved
            case .permissionDenied, .danglingSymlink:
                complete = false
                continue
            case .missing:
                continue
            }

            let convDirs: [URL]
            do {
                convDirs = try fm.contentsOfDirectory(
                    at: brainURL,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                )
            } catch {
                complete = false
                continue
            }

            for convDir in convDirs {
                let convState = SymlinkSafeFileSystem.inspectDirectoryAccess(
                    at: convDir,
                    stopAtAncestor: brainURL,
                    verifyReadable: false
                )
                let resolvedConvDir: URL
                switch convState {
                case .accessible(let resolved):
                    resolvedConvDir = resolved
                case .permissionDenied, .danglingSymlink:
                    complete = false
                    continue
                case .missing:
                    continue
                }

                let convID = convDir.lastPathComponent
                guard !convID.isEmpty else { continue }

                guard let transcript = resolveAntigravityTranscript(in: resolvedConvDir) else { continue }
                let transcriptURL = transcript.url
                let st = transcript.stat

                let mtimeMs = Int64(st.st_mtimespec.tv_sec) * 1000 + Int64(st.st_mtimespec.tv_nsec) / 1_000_000
                let mtimeNsec = Int64(st.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_mtimespec.tv_nsec)
                if let hotThresholdMs, mtimeMs < hotThresholdMs { continue }

                let summary = summaries[convID]
                let projectPath = summary?.workspacePath ?? ""
                let projectKey = UsageLeadershipAdapter.projectID(runtime: "antigravity", path: projectPath)
                let projectName = projectPath.isEmpty
                    ? "Antigravity"
                    : URL(fileURLWithPath: projectPath).lastPathComponent
                let parentID = summary?.parentConversationID ?? ""
                let isSubagent = !parentID.isEmpty
                let updatedMs = max(mtimeMs, summary?.updatedMs ?? 0)

                let meta = DiscoveredSourceMeta(
                    runtime: "antigravity",
                    logicalID: convID,
                    rawLocator: transcriptURL.path,
                    locatorRank: "\(rootIdx):\(transcriptURL.path)",
                    threadModel: nil,
                    projectPath: projectPath,
                    projectKey: projectKey,
                    projectName: projectName,
                    sourceKind: isSubagent ? "subagent" : "main",
                    automationID: nil,
                    createdAtMs: 0,
                    updatedAtMs: updatedMs,
                    parentLogicalID: isSubagent ? parentID : nil
                )

                if let prev = dedupByConversation[convID] {
                    let newer = mtimeNsec > prev.mtimeNsec
                        || (mtimeNsec == prev.mtimeNsec && rootIdx < prev.rootPriority)
                    if newer {
                        dedupByConversation[convID] = Candidate(meta: meta, mtimeNsec: mtimeNsec, rootPriority: rootIdx)
                    }
                } else {
                    dedupByConversation[convID] = Candidate(meta: meta, mtimeNsec: mtimeNsec, rootPriority: rootIdx)
                }
            }
        }

        return (dedupByConversation.values.map(\.meta), complete)
    }

    private func readAntigravitySummaryMetadata(dbURL: URL) -> [String: AntigravitySummaryMeta] {
        let resolvedDB = dbURL.resolvingSymlinksInPath()
        guard SymlinkSafeFileSystem.statRegularFile(atPath: resolvedDB.path) != nil else { return [:] }
        var db: OpaquePointer?
        guard sqlite3_open_v2(resolvedDB.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db else {
            if let db { sqlite3_close(db) }
            return [:]
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 100)

        let deadline = Deadline(seconds: 2)
        sqlite3_progress_handler(db, 1000, { ptr in
            guard let ptr else { return 1 }
            return Unmanaged<Deadline>.fromOpaque(ptr).takeUnretainedValue().expired ? 1 : 0
        }, Unmanaged.passUnretained(deadline).toOpaque())
        defer { sqlite3_progress_handler(db, 0, nil, nil) }

        let sql = """
        SELECT conversation_id, workspace_uris, COALESCE(parent_conversation_id, ''), last_modified_time
        FROM conversation_summaries
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [:] }
        defer { sqlite3_finalize(stmt) }

        var map: [String: AntigravitySummaryMeta] = [:]
        while !deadline.expired && sqlite3_step(stmt) == SQLITE_ROW {
            guard let convID = WarehouseStore.colText(stmt, 0), !convID.isEmpty else { continue }
            let wsPath = AntigravitySourceRoots.primaryWorkspacePath(from: WarehouseStore.colText(stmt, 1))
            let parentID = WarehouseStore.colText(stmt, 2) ?? ""
            let updatedMs = WarehouseStore.colText(stmt, 3).flatMap(AntigravityDateParser.parseEpochMs) ?? 0
            map[convID] = AntigravitySummaryMeta(
                workspacePath: wsPath,
                parentConversationID: parentID,
                updatedMs: updatedMs
            )
        }
        return map
    }

    private func computeAntigravityStamp(roots: [URL], hasConfiguredEntry: Bool) -> String {
        guard !roots.isEmpty else { return hasConfiguredEntry ? "inaccessible" : "missing" }
        let fm = FileManager.default
        var parts: [String] = []
        var count = 0
        for root in roots {
            parts.append("db:\(root.path):\(fileAndWALStamp(root.appendingPathComponent("conversation_summaries.db")))")
            let brainCandidate = root.appendingPathComponent("brain", isDirectory: true)
            let brainState = SymlinkSafeFileSystem.inspectDirectoryAccess(
                at: brainCandidate,
                stopAtAncestor: root,
                verifyReadable: true
            )
            let brainURL: URL
            switch brainState {
            case .accessible(let resolved):
                brainURL = resolved
            case .permissionDenied:
                parts.append("brain-denied:\(root.path)")
                continue
            case .danglingSymlink:
                parts.append("brain-dangling:\(root.path)")
                continue
            case .missing:
                continue
            }
            guard let convDirs = try? fm.contentsOfDirectory(
                at: brainURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else {
                parts.append("brain-unreadable:\(brainURL.path)")
                continue
            }
            for convDir in convDirs {
                count += 1
                if count > 4096 { break }
                guard let resolvedConvDir = SymlinkSafeFileSystem.resolvedDirectoryURL(at: convDir),
                      let transcript = resolveAntigravityTranscript(in: resolvedConvDir) else { continue }
                let st = transcript.stat
                parts.append("tr:\(transcript.url.path):\(st.st_ino):\(st.st_size):\(st.st_mtimespec.tv_sec):\(st.st_mtimespec.tv_nsec)")
            }
        }
        parts.sort()
        var hasher = SHA256()
        for p in parts { hasher.update(data: Data(p.utf8)); hasher.update(data: Data([10])) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func fileAndWALStamp(_ dbURL: URL) -> String {
        let resolved = dbURL.resolvingSymlinksInPath()
        func statPart(_ path: String) -> String {
            var st = stat()
            guard Darwin.fstatat(AT_FDCWD, path, &st, 0) == 0 else { return "none" }
            return "\(st.st_ino):\(st.st_size):\(st.st_mtimespec.tv_sec):\(st.st_mtimespec.tv_nsec)"
        }
        return statPart(resolved.path) + "|" + statPart(resolved.path + "-wal")
    }

    private func computeClaudeDirStamp(root: URL, hasInaccessibleEntry: Bool = false) -> String {
        guard SymlinkSafeFileSystem.statDirectory(atPath: root.path) != nil else {
            return hasInaccessibleEntry ? "inaccessible" : "missing"
        }
        var hasher = SHA256()
        var entries: [String] = []
        _ = try? SymlinkSafeFileSystem.walkRegularFiles(
            under: root,
            pathExtension: "jsonl",
            maxEntries: 4096
        ) { entry in
            let st = entry.fileStat
            let mt = Int64(st.st_mtimespec.tv_sec) * 1000 + Int64(st.st_mtimespec.tv_nsec) / 1_000_000
            entries.append("\(entry.logicalURL.path):\(st.st_size):\(mt)")
            return true
        }
        entries.sort()
        for e in entries { hasher.update(data: Data(e.utf8)); hasher.update(data: Data([10])) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Sub-millisecond stat guard for hot today sources to catch same-second appends or un-bumped state_5.
    private func didFileStatChange(rawLocator: String, stampJSON: String) -> Bool {
        guard let oldStamp = try? JSONDecoder().decode(UsageFileStamp.self, from: Data(stampJSON.utf8)) else {
            return true
        }
        let resolved = UsageSourceAccess.resolvedURL(URL(fileURLWithPath: rawLocator))
        guard let st = SymlinkSafeFileSystem.statRegularFile(atPath: resolved.path) else { return true }
        let isZst = resolved.pathExtension == "zst"
        let prefix = isZst ? "zstd:" : ""
        let currentIdentity = "\(prefix)\(st.st_dev):\(st.st_ino):\(st.st_birthtimespec.tv_sec):\(st.st_birthtimespec.tv_nsec)"
        if currentIdentity != oldStamp.identity { return true }
        if Int64(st.st_mtimespec.tv_sec) != oldStamp.modifiedSeconds
            || Int64(st.st_mtimespec.tv_nsec) != oldStamp.modifiedNanoseconds {
            return true
        }
        if !isZst && UInt64(max(0, st.st_size)) != oldStamp.size { return true }
        return false
    }

    private final class Deadline {
        let end: UInt64
        init(seconds: Double) {
            let bounded = seconds.isFinite ? min(max(seconds, 0), 10) : 0
            end = DispatchTime.now().uptimeNanoseconds + UInt64(bounded * 1_000_000_000)
        }
        var expired: Bool { DispatchTime.now().uptimeNanoseconds >= end }
    }
}
