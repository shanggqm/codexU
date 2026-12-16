import Foundation

/// Safe real-data warehouse benchmark & acceptance probe (`--probe-warehouse`).
/// Reads the user's real `~/.codex` and `~/.claude` sources read-only, writes ONLY into
/// `CODEXU_CACHE_OVERRIDE` (or an isolated temporary directory), and outputs aggregate
/// metrics with ZERO prompts, titles, raw paths, or PII.
enum WarehouseProbe {
    struct Metrics: Encodable {
        let p0DetectMs: Double
        let p0IngestMs: Double
        let p0HotCount: Int
        let backfillDetectMs: Double
        let backfillIngestMs: Double
        let backfillTotalCount: Int
        let completedSources: Int
        let pendingSources: Int
        let missingSources: Int
        let corruptSources: Int
        let viewBuildMs: Double
        let quietPollHadStatChange: Bool
        let quietPollDataVersionChanged: Bool
        let warehouseBytes: Int64
        let warehouseMiB: Double
        let snapshotV2Bytes: Int
        let crossDayRestored: Bool
        let crossDayIsTodayPending: Bool
        let crossDayTodayTokensIsNil: Bool
        let crossDayHasDetails: Bool
        let crossDayHistoryDays: Int
        let codexTodayTokens: Int64
        let codexSevenDayTokens: Int64
        let codexLifetimeTokens: Int64
        let codexParsedFiles: Int
        let claudeLifetimeTokens: Int64
        let leadershipDefaultScore: Int?
        let totalElapsedMs: Double
    }

    static func run() -> Int32 {
        let wallStart = ProcessInfo.processInfo.systemUptime
        let env = ProcessInfo.processInfo.environment
        let ownsTempCache: Bool
        let cacheDir: URL
        if let override = env["CODEXU_CACHE_OVERRIDE"], !override.isEmpty {
            cacheDir = URL(fileURLWithPath: override, isDirectory: true)
            ownsTempCache = false
        } else {
            cacheDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("codexu-warehouse-probe-\(UUID().uuidString)", isDirectory: true)
            ownsTempCache = true
        }
        defer {
            if ownsTempCache {
                try? FileManager.default.removeItem(at: cacheDir)
            }
        }

        let maxBackfillSeconds = Double(env["CODEXU_PROBE_MAX_SECONDS"] ?? "") ?? 180.0
        let now = Date()
        let home = env["CODEXU_HOME_OVERRIDE"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser
        let context = RuntimeLoadContext(
            now: now,
            homeDirectory: home,
            cacheDirectory: cacheDir,
            statistics: StatisticsContext(preference: .default, now: now)
        )

        do {
            let dir = WarehouseStore.warehouseDirectory(context: context)
            let store = try WarehouseStore(directory: dir)
            let detector = WarehouseChangeDetector()
            let worker = WarehouseIngestWorker(store: store, detector: detector)
            defer { worker.stopHelpers() }
            let builder = WarehouseViewBuilder(store: store)
            try builder.migrateLegacyInferenceRecordingStart(home: home)
            let codexDB = WarehouseChangeDetector.resolveCodexStateDB(home: home)

            // Phase 1: P0 Hot-Today detection + ingest
            let tDetect0 = ProcessInfo.processInfo.systemUptime
            let known0 = try store.allCursorDigests()
            let hotDet = try detector.detect(context: context, previous: WarehouseStatFingerprint(), knownCursors: known0, mode: .hotTodayOnly)
            let p0DetectMs = (ProcessInfo.processInfo.systemUptime - tDetect0) * 1000

            let tIngest0 = ProcessInfo.processInfo.systemUptime
            var locatorMap = hotDet.locatorByKey
            var hotQueue = hotDet.hotSources
            let p0Count = hotQueue.count
            let p0Deadline = ProcessInfo.processInfo.systemUptime + 30.0
            while !hotQueue.isEmpty && ProcessInfo.processInfo.systemUptime < p0Deadline {
                let meta = hotQueue.removeFirst()
                let res = try worker.processOneBatch(meta: meta, codexStateDB: codexDB, now: now)
                for pk in res.invalidatedSourcePKs {
                    if let cur = try? store.loadCursor(sourcePK: pk) {
                        let k = "\(cur.runtime):\(cur.logicalID)"
                        if let m = locatorMap[k] ?? (cur.runtime == "codex" ? codexDB.flatMap { try? detector.lookupSingleCodexThread(databaseURL: $0, logicalID: cur.logicalID) } : nil) {
                            locatorMap[k] = m
                            if !hotQueue.contains(where: { $0.runtime == m.runtime && $0.logicalID == m.logicalID }) {
                                hotQueue.append(m)
                            }
                        }
                    }
                }
                if let promoted = res.promotedParent {
                    hotQueue.removeAll { $0.runtime == promoted.runtime && $0.logicalID == promoted.logicalID }
                    hotQueue.insert(meta, at: 0)
                    hotQueue.insert(promoted, at: 0)
                } else if !res.completedSource && !res.awaitingNewline {
                    hotQueue.insert(meta, at: 0)
                }
            }
            try store.setMeta("last_hot_scan_day", value: context.statistics.dayKey(for: now))
            try store.setMeta("last_hot_scan_at_ms", value: String(Int64(now.timeIntervalSince1970 * 1000)))
            let p0IngestMs = (ProcessInfo.processInfo.systemUptime - tIngest0) * 1000

            // Phase 2: Full Backfill (reverse-chronological) bounded by maxBackfillSeconds
            let tBFDetect0 = ProcessInfo.processInfo.systemUptime
            let known1 = try store.allCursorDigests()
            let fullDet = try detector.detect(context: context, previous: WarehouseStatFingerprint(), knownCursors: known1, mode: .dailyReconcile)
            for (k, v) in fullDet.locatorByKey { locatorMap[k] = v }
            try worker.markDisappeared(fullDet.disappearedPKs)
            let backfillDetectMs = (ProcessInfo.processInfo.systemUptime - tBFDetect0) * 1000

            let tBFIngest0 = ProcessInfo.processInfo.systemUptime
            var bfQueue = fullDet.hotSources + fullDet.backfillSources
            let bfTotalCount = bfQueue.count
            let bfDeadline = ProcessInfo.processInfo.systemUptime + maxBackfillSeconds
            while !bfQueue.isEmpty && ProcessInfo.processInfo.systemUptime < bfDeadline {
                let meta = bfQueue.removeFirst()
                let res = try worker.processOneBatch(meta: meta, codexStateDB: codexDB, now: now)
                for pk in res.invalidatedSourcePKs {
                    if let cur = try? store.loadCursor(sourcePK: pk) {
                        let k = "\(cur.runtime):\(cur.logicalID)"
                        if let m = locatorMap[k] ?? (cur.runtime == "codex" ? codexDB.flatMap { try? detector.lookupSingleCodexThread(databaseURL: $0, logicalID: cur.logicalID) } : nil) {
                            locatorMap[k] = m
                            if !bfQueue.contains(where: { $0.runtime == m.runtime && $0.logicalID == m.logicalID }) {
                                bfQueue.append(m)
                            }
                        }
                    }
                }
                if let promoted = res.promotedParent {
                    bfQueue.removeAll { $0.runtime == promoted.runtime && $0.logicalID == promoted.logicalID }
                    bfQueue.insert(meta, at: 0)
                    bfQueue.insert(promoted, at: 0)
                } else if !res.completedSource && !res.awaitingNewline {
                    bfQueue.insert(meta, at: 0)
                }
            }
            if bfQueue.isEmpty {
                try store.setMeta("last_reconcile_day", value: context.statistics.dayKey(for: now))
                try store.checkpointWAL()
            }
            let backfillIngestMs = (ProcessInfo.processInfo.systemUptime - tBFIngest0) * 1000

            // Phase 3: View Build timing (< 15ms target)
            let tView0 = ProcessInfo.processInfo.systemUptime
            let codexRes = try builder.buildLocalUsage(scope: .codex, context: context, projectPathByKey: fullDet.projectPathByKey, isTodayPending: false)
            let claudeRes = try builder.buildLocalUsage(scope: .claudeCode, context: context, projectPathByKey: fullDet.projectPathByKey, isTodayPending: false)
            let leadRes = try builder.buildLeadership(context: context, isTodayPending: false)
            let viewBuildMs = (ProcessInfo.processInfo.systemUptime - tView0) * 1000

            // Phase 4: Quiet-period 0-write check
            let knownFinal = try store.allCursorDigests()
            let dvBefore = try store.scalar("PRAGMA data_version")
            let quietDet = try detector.detect(context: context, previous: fullDet.newFingerprint, knownCursors: knownFinal, mode: .diffIfStatChanged)
            let dvAfter = try store.scalar("PRAGMA data_version")

            // Phase 5: Snapshot v2 write + Cross-day restore check
            let snapStore = HomeSnapshotStore()
            var runtimeSnapshots: [RuntimeUsageSnapshot] = []
            if let codexLocal = codexRes.local {
                runtimeSnapshots.append(RuntimeUsageSnapshot(
                    scope: .codex,
                    snapshot: UsageSnapshot(
                        refreshedAt: now, account: nil, limitId: nil, limitName: nil, quotaReadSucceeded: false,
                        fiveHourQuota: nil, sevenDayQuota: nil, monthlyQuota: nil, credits: nil,
                        cloudLifetimeTokens: nil, local: codexLocal, taskBoard: nil, messages: []
                    ),
                    status: .localOnly, quotaSourceLabel: "Codex", usageSourceLabel: "Local"
                ))
            }
            if let claudeLocal = claudeRes.local {
                runtimeSnapshots.append(RuntimeUsageSnapshot(
                    scope: .claudeCode,
                    snapshot: UsageSnapshot(
                        refreshedAt: now, account: nil, limitId: nil, limitName: nil, quotaReadSucceeded: false,
                        fiveHourQuota: nil, sevenDayQuota: nil, monthlyQuota: nil, credits: nil,
                        cloudLifetimeTokens: nil, local: claudeLocal, taskBoard: nil, messages: []
                    ),
                    status: .localOnly, quotaSourceLabel: "Claude", usageSourceLabel: "Local"
                ))
            }
            let multi = MultiRuntimeUsageSnapshot(
                refreshedAt: now,
                runtimes: runtimeSnapshots,
                aggregate: AgentUsageAggregator().aggregate(runtimeSnapshots, at: now),
                leadership: leadRes.snapshot ?? .empty,
                statisticsIdentity: StatisticsIdentity(
                    preference: context.statistics.preference,
                    resolvedIdentifier: context.statistics.resolvedIdentifier,
                    generation: 1,
                    now: now
                )
            )
            _ = snapStore.writeV2(multi, context: context)
            let v2URL = context.cacheDirectory.appendingPathComponent(HomeSnapshotStore.v2FileName)
            let snapBytes = snapStore.readBoundedBytes(at: v2URL, maximumBytes: HomeSnapshotStore.maximumBytes)?.count ?? 0

            let nextDay = now.addingTimeInterval(86400)
            let nextDayContext = RuntimeLoadContext(
                now: nextDay,
                homeDirectory: home,
                cacheDirectory: cacheDir,
                statistics: StatisticsContext(preference: .default, now: nextDay)
            )
            let crossDay = snapStore.readV2(context: nextDayContext)
            let crossCodex = crossDay?.snapshot.runtime(for: .codex)

            let covCodex = try builder.coverage(runtime: "codex")
            let covClaude = try builder.coverage(runtime: "claude-code")
            let dbBytes = store.databaseByteSize()

            let metrics = Metrics(
                p0DetectMs: (p0DetectMs * 100).rounded() / 100,
                p0IngestMs: (p0IngestMs * 100).rounded() / 100,
                p0HotCount: p0Count,
                backfillDetectMs: (backfillDetectMs * 100).rounded() / 100,
                backfillIngestMs: (backfillIngestMs * 100).rounded() / 100,
                backfillTotalCount: bfTotalCount,
                completedSources: covCodex.completedSources + covClaude.completedSources,
                pendingSources: covCodex.pendingSources + covClaude.pendingSources,
                missingSources: covCodex.missingSources + covClaude.missingSources,
                corruptSources: covCodex.corruptSources + covClaude.corruptSources,
                viewBuildMs: (viewBuildMs * 100).rounded() / 100,
                quietPollHadStatChange: quietDet.changed,
                quietPollDataVersionChanged: dvBefore != dvAfter,
                warehouseBytes: dbBytes,
                warehouseMiB: (Double(dbBytes) / (1024.0 * 1024.0) * 100).rounded() / 100,
                snapshotV2Bytes: snapBytes,
                crossDayRestored: crossDay != nil,
                crossDayIsTodayPending: crossCodex?.snapshot.local?.isTodayPending ?? false,
                crossDayTodayTokensIsNil: crossCodex?.todayTokens == nil,
                crossDayHasDetails: crossDay?.hasLocalDetails[.codex] ?? false,
                crossDayHistoryDays: crossCodex?.snapshot.local?.usageTrend?.dayBuckets.count ?? 0,
                codexTodayTokens: codexRes.local?.todayTokens ?? 0,
                codexSevenDayTokens: codexRes.local?.sevenDayTokens ?? 0,
                codexLifetimeTokens: codexRes.local?.lifetimeTokens ?? 0,
                codexParsedFiles: codexRes.local?.detailedUsage?.parsedFileCount ?? 0,
                claudeLifetimeTokens: claudeRes.local?.lifetimeTokens ?? 0,
                leadershipDefaultScore: leadRes.snapshot?.defaultReport?.score,
                totalElapsedMs: ((ProcessInfo.processInfo.systemUptime - wallStart) * 1000 * 100).rounded() / 100
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(metrics)
            if let text = String(data: data, encoding: .utf8) {
                print(text)
            }
            return 0
        } catch {
            fputs("Warehouse probe failed: \(error)\n", stderr)
            return 1
        }
    }
}
