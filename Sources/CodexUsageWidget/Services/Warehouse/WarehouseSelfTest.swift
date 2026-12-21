import Darwin
import Foundation
import SQLite3

/// Comprehensive automated self-test suite for local warehouse v1 (`--self-test-warehouse`).
/// Covers AC-01~AC-10 and all Round 1 / Round 2 architecture review gates.
enum WarehouseSelfTest {
    static func run() -> Bool {
        var failures: [String] = []
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            if !condition() {
                failures.append(message)
                fputs("[FAIL] \(message)\n", stderr)
            }
        }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("codexu-warehouse-selftest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

            try testSchemaPermissionsAndSymlinkRejection(root: root, expect: expect)
            try testState5CompatibilityAndQuietZeroWrite(root: root, expect: expect)
            try testZstdSiblingFallbackFormatSwitchMissingAndCorrupt(root: root, expect: expect)
            try testForkDeferralMultiLevelDualLocksAndInferenceSeq(root: root, expect: expect)
            try testClaudeDedupRebuildWithoutSelfCollisionAndPeerPromotion(root: root, expect: expect)
            try testPricingLongContextParityAndTimezoneZeroReparse(root: root, expect: expect)
            try testSnapshotV2CapPrivacyCrossDayAndWriteGuard(root: root, expect: expect)
            try testCrashIdempotencyMidRebuild(root: root, expect: expect)
            try testRealIPCHelperAndAwaitingNewlineNoSpin(root: root, expect: expect)
            try testClaudeNonPingPongReenqueueIsTodayPendingAndMsOnlyState5(root: root, expect: expect)
            try testOtherModelsAggregateNoLeakAndCrossDatelineTimezoneZeroWrite(root: root, expect: expect)
            try testExternalSSDSymlinkedSessionsAndCycleGuard(root: root, expect: expect)
            try testCorruptBackoffExpiryAndSourceAccessUpgradeRecovery(root: root, expect: expect)
            try testBackgroundBackfillConvergenceAndRuntimeInterleaving(root: root, expect: expect)
        } catch {
            failures.append("Unhandled test exception: \(error)")
            fputs("[FAIL] Unhandled exception: \(error)\n", stderr)
        }

        if failures.isEmpty {
            print("Warehouse self-test passed (14 suites).")
            return true
        }
        fputs("Warehouse self-test failed with \(failures.count) failure(s).\n", stderr)
        return false
    }

    // MARK: - 1. Schema, Permissions, Bounds & Symlink Rejection

    private static func testSchemaPermissionsAndSymlinkRejection(
        root: URL,
        expect: (@autoclosure () -> Bool, String) -> Void
    ) throws {
        let dir = root.appendingPathComponent("schema-test", isDirectory: true)
        let store = try WarehouseStore(directory: dir)

        let tables = try store.rows(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
            limit: 64
        ).compactMap { $0[0].text }

        let expectedTables = [
            "claude_msg_ref",
            "dwd_inference_sample_35d",
            "dwd_leadership_interval_35d",
            "dws_source_tool_skill",
            "dws_source_usage_15m",
            "source_cursor",
            "source_sig_chunk",
            "warehouse_meta",
        ]
        expect(tables == expectedTables, "Schema must have exact 8 tables; got \(tables)")
        expect(!tables.contains { $0.contains("fact") || $0.contains("revision") || $0.hasPrefix("dm_") || $0.contains("ads_") },
               "Schema must not contain removed fact/revision/dm/ads tables")

        let cursorCols = try store.rows("PRAGMA table_info(source_cursor)", limit: 64).compactMap { $0[1].text }
        expect(!cursorCols.contains("is_staging"), "source_cursor must not contain is_staging column")

        let maxPages = try store.scalar("PRAGMA max_page_count")
        expect(maxPages == WarehouseSchema.maxPageCount, "PRAGMA max_page_count must be \(WarehouseSchema.maxPageCount), got \(String(describing: maxPages))")
        let journalMode = try store.scalarText("PRAGMA journal_mode")?.lowercased()
        expect(journalMode == "wal", "PRAGMA journal_mode must be wal, got \(String(describing: journalMode))")
        let autoVacuum = try store.scalar("PRAGMA auto_vacuum")
        expect(autoVacuum == 2, "PRAGMA auto_vacuum must be 2 (INCREMENTAL), got \(String(describing: autoVacuum))")

        let dirAttrs = try FileManager.default.attributesOfItem(atPath: dir.path)
        let dirPerms = (dirAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        expect((dirPerms & 0o777) == 0o700, "Warehouse directory permissions must be 0700, got \(String(dirPerms & 0o777, radix: 8))")

        let dbAttrs = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("mart.sqlite").path)
        let dbPerms = (dbAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        expect((dbPerms & 0o777) == 0o600, "mart.sqlite permissions must be 0600, got \(String(dbPerms & 0o777, radix: 8))")

        // Symlink rejection
        let symlinkDir = root.appendingPathComponent("symlink-warehouse", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: dir)
        var rejectedDir = false
        do { _ = try WarehouseStore(directory: symlinkDir) } catch { rejectedDir = true }
        expect(rejectedDir, "WarehouseStore must reject symlink warehouse directory")

        let realDir2 = root.appendingPathComponent("symlink-db-dir", isDirectory: true)
        try FileManager.default.createDirectory(at: realDir2, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: realDir2.appendingPathComponent("mart.sqlite"),
            withDestinationURL: dir.appendingPathComponent("mart.sqlite")
        )
        var rejectedDB = false
        do { _ = try WarehouseStore(directory: realDir2) } catch { rejectedDB = true }
        expect(rejectedDB, "WarehouseStore must reject symlink mart.sqlite")
    }

    // MARK: - 2. state_5.sqlite Compatibility (seconds vs ms) & Quiet 0-Write

    private static func testState5CompatibilityAndQuietZeroWrite(
        root: URL,
        expect: (@autoclosure () -> Bool, String) -> Void
    ) throws {
        let now = Date(timeIntervalSince1970: 1_780_000_000) // fixed timestamp
        let nowSec = Int64(now.timeIntervalSince1970)
        let nowMs = nowSec * 1000

        // Schema A: seconds-only `updated_at` (no `updated_at_ms` column)
        let homeA = root.appendingPathComponent("state5-sec", isDirectory: true)
        let codexDirA = homeA.appendingPathComponent(".codex", isDirectory: true)
        try FileManager.default.createDirectory(at: codexDirA.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        let sessionA = codexDirA.appendingPathComponent("sessions/thread-sec.jsonl")
        try makeCodexJSONL(events: [
            (ts: now, input: 1000, cached: 200, output: 150, reasoning: 50, model: "gpt-5.4")
        ]).write(to: sessionA, atomically: true, encoding: .utf8)

        try createState5SQLite(
            at: codexDirA.appendingPathComponent("state_5.sqlite"),
            includeMsColumn: false,
            rows: [
                (id: "thread-sec", rolloutPath: sessionA.path, createdAt: nowSec - 60, updatedAt: nowSec,
                 updatedAtMs: nil, cwd: "/tmp/proj-a", source: "cli", model: "gpt-5.4")
            ]
        )

        let ctxA = makeContext(home: homeA, cache: root.appendingPathComponent("cache-a"), now: now)
        let detector = WarehouseChangeDetector()
        let detA = try detector.detect(context: ctxA, previous: WarehouseStatFingerprint(), knownCursors: [:], mode: .hotTodayOnly)
        expect(detA.hotSources.count == 1 && detA.hotSources[0].logicalID == "thread-sec",
               "Seconds-only state_5.sqlite must discover today's hot thread without SQL error")
        expect(detA.hotSources[0].updatedAtMs == nowMs,
               "Seconds-only updated_at must normalize to milliseconds")

        // Schema B: both `updated_at` and `updated_at_ms`
        let homeB = root.appendingPathComponent("state5-ms", isDirectory: true)
        let codexDirB = homeB.appendingPathComponent(".codex", isDirectory: true)
        try FileManager.default.createDirectory(at: codexDirB.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        let sessionB = codexDirB.appendingPathComponent("sessions/thread-ms.jsonl")
        try makeCodexJSONL(events: [
            (ts: now, input: 2000, cached: 500, output: 300, reasoning: 100, model: "gpt-5.4")
        ]).write(to: sessionB, atomically: true, encoding: .utf8)

        try createState5SQLite(
            at: codexDirB.appendingPathComponent("state_5.sqlite"),
            includeMsColumn: true,
            rows: [
                (id: "thread-ms", rolloutPath: sessionB.path, createdAt: nowSec - 60, updatedAt: nowSec,
                 updatedAtMs: nowMs + 456, cwd: "/tmp/proj-b", source: "cli", model: "gpt-5.4")
            ]
        )

        let ctxB = makeContext(home: homeB, cache: root.appendingPathComponent("cache-b"), now: now)
        let storeB = try WarehouseStore(directory: WarehouseStore.warehouseDirectory(context: ctxB))
        let workerB = WarehouseIngestWorker(store: storeB, detector: detector, customParser: { try WarehouseParseHelper.executeInProcess($0) })
        let detB1 = try detector.detect(context: ctxB, previous: WarehouseStatFingerprint(), knownCursors: [:], mode: .hotTodayOnly)
        expect(detB1.hotSources.count == 1 && detB1.hotSources[0].updatedAtMs == nowMs + 456,
               "state_5.sqlite with updated_at_ms must preserve exact millisecond precision")
        for meta in detB1.hotSources {
            _ = try drainSource(worker: workerB, meta: meta, codexStateDB: codexDirB.appendingPathComponent("state_5.sqlite"), now: now)
        }
        let knownB = try storeB.allCursorDigests()

        // Quiet-period check: unchanged stat fingerprint => changed == false and 0 SQLite writes
        let dvBefore = try storeB.scalar("PRAGMA data_version")
        let walPath = WarehouseStore.warehouseDirectory(context: ctxB).appendingPathComponent("mart.sqlite-wal").path
        let walMtimeBefore = (try? FileManager.default.attributesOfItem(atPath: walPath)[.modificationDate] as? Date)
        let detB2 = try detector.detect(context: ctxB, previous: detB1.newFingerprint, knownCursors: knownB, mode: .diffIfStatChanged)
        let dvAfter = try storeB.scalar("PRAGMA data_version")
        let walMtimeAfter = (try? FileManager.default.attributesOfItem(atPath: walPath)[.modificationDate] as? Date)
        expect(!detB2.changed && detB2.hotSources.isEmpty && detB2.backfillSources.isEmpty,
               "Quiet poll with unchanged stat fingerprint must produce zero work")
        expect(dvBefore == dvAfter && walMtimeBefore == walMtimeAfter,
               "Quiet poll must execute zero SQLite writes")
    }

    // MARK: - 3. Zstd, Sibling Fallback, Format Switch, Missing Preserved & Corrupt Backoff

    private static func testZstdSiblingFallbackFormatSwitchMissingAndCorrupt(
        root: URL,
        expect: (@autoclosure () -> Bool, String) -> Void
    ) throws {
        let now = Date(timeIntervalSince1970: 1_780_100_000)
        let nowSec = Int64(now.timeIntervalSince1970)
        let home = root.appendingPathComponent("zstd-home", isDirectory: true)
        let codexDir = home.appendingPathComponent(".codex", isDirectory: true)
        let sessionsDir = codexDir.appendingPathComponent("sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)

        let jsonlPath = sessionsDir.appendingPathComponent("t-switch.jsonl")
        let zstPath = sessionsDir.appendingPathComponent("t-switch.jsonl.zst")
        let corruptPath = sessionsDir.appendingPathComponent("t-corrupt.jsonl.zst")

        let ev1Text = makeCodexJSONL(events: [
            (ts: now.addingTimeInterval(-120), input: 1000, cached: 100, output: 200, reasoning: 50, model: "gpt-5.4")
        ])
        let ev2Text = makeCodexJSONL(events: [
            (ts: now.addingTimeInterval(-120), input: 1000, cached: 100, output: 200, reasoning: 50, model: "gpt-5.4"),
            (ts: now.addingTimeInterval(-60), input: 1500, cached: 200, output: 300, reasoning: 80, model: "gpt-5.4")
        ])
        try ev1Text.write(to: jsonlPath, atomically: true, encoding: .utf8)
        // Corrupt zstd magic/frame
        try Data([0x28, 0xB5, 0x2F, 0xFD, 0xFF, 0xFF, 0x00, 0x99]).write(to: corruptPath)

        try createState5SQLite(
            at: codexDir.appendingPathComponent("state_5.sqlite"),
            includeMsColumn: true,
            rows: [
                (id: "t-switch", rolloutPath: jsonlPath.path, createdAt: nowSec - 300, updatedAt: nowSec - 120,
                 updatedAtMs: (nowSec - 120) * 1000, cwd: "/tmp/p1", source: "cli", model: "gpt-5.4"),
                (id: "t-corrupt", rolloutPath: corruptPath.path, createdAt: nowSec - 300, updatedAt: nowSec - 60,
                 updatedAtMs: (nowSec - 60) * 1000, cwd: "/tmp/p1", source: "cli", model: "gpt-5.4"),
            ]
        )

        let ctx = makeContext(home: home, cache: root.appendingPathComponent("zstd-cache"), now: now)
        let store = try WarehouseStore(directory: WarehouseStore.warehouseDirectory(context: ctx))
        let detector = WarehouseChangeDetector()
        let worker = WarehouseIngestWorker(store: store, detector: detector, customParser: { try WarehouseParseHelper.executeInProcess($0) })
        let builder = WarehouseViewBuilder(store: store)
        let stateDB = codexDir.appendingPathComponent("state_5.sqlite")

        // Step A: Ingest plain `.jsonl` + corrupt `.zst`
        let det1 = try detector.detect(context: ctx, previous: WarehouseStatFingerprint(), knownCursors: [:], mode: .dailyReconcile)
        for meta in det1.hotSources + det1.backfillSources {
            _ = try drainSource(worker: worker, meta: meta, codexStateDB: stateDB, now: now)
        }
        let usage1 = try builder.buildLocalUsage(scope: .codex, context: ctx, projectPathByKey: det1.projectPathByKey, isTodayPending: false).local
        expect(usage1?.todayTokens == 1200, "Initial .jsonl ingest expected 1200 tokens, got \(String(describing: usage1?.todayTokens))")

        let corruptCursor = try store.loadCursor(runtime: "codex", logicalID: "t-corrupt")
        expect(corruptCursor?.status == "corrupt_backoff" && (corruptCursor?.retryAfterMs ?? 0) > Int64(now.timeIntervalSince1970 * 1000),
               "Corrupt .zst must enter corrupt_backoff with future retry_after_ms")

        // Step B: Format switch `.jsonl -> .jsonl.zst` with sibling fallback (state_5 still points to `.jsonl`!)
        // Case B1: Identical content compressed into `.jsonl.zst`, `.jsonl` removed => 0 double counting!
        try FileManager.default.removeItem(at: jsonlPath)
        try encodeZstdRawFrame(Data(ev1Text.utf8)).write(to: zstPath)

        // Advance updated_at in state_5 so detector picks it up
        try createState5SQLite(
            at: stateDB,
            includeMsColumn: true,
            rows: [
                (id: "t-switch", rolloutPath: jsonlPath.path, createdAt: nowSec - 300, updatedAt: nowSec - 90,
                 updatedAtMs: (nowSec - 90) * 1000, cwd: "/tmp/p1", source: "cli", model: "gpt-5.4"),
                (id: "t-corrupt", rolloutPath: corruptPath.path, createdAt: nowSec - 300, updatedAt: nowSec - 60,
                 updatedAtMs: (nowSec - 60) * 1000, cwd: "/tmp/p1", source: "cli", model: "gpt-5.4"),
            ]
        )
        let known1 = try store.allCursorDigests()
        let det2 = try detector.detect(context: ctx, previous: WarehouseStatFingerprint(), knownCursors: known1, mode: .dailyReconcile)
        expect(det2.hotSources.contains { $0.logicalID == "t-switch" },
               "Sibling .jsonl.zst fallback must discover t-switch when state_5 still points to .jsonl")
        for meta in det2.hotSources where meta.logicalID == "t-switch" {
            _ = try drainSource(worker: worker, meta: meta, codexStateDB: stateDB, now: now)
        }
        let switchedCursor = try store.loadCursor(runtime: "codex", logicalID: "t-switch")
        expect(switchedCursor?.fileFormat == "zst",
               "Sibling .jsonl.zst fallback must switch cursor fileFormat to zst")
        let usage2 = try builder.buildLocalUsage(scope: .codex, context: ctx, projectPathByKey: det2.projectPathByKey, isTodayPending: false).local
        expect(usage2?.todayTokens == 1200, "Identical .jsonl -> .jsonl.zst switch must keep exact 1200 tokens without double-counting, got \(String(describing: usage2?.todayTokens))")

        // Case B2: Appended content in `.jsonl.zst` => incremental delta only!
        try encodeZstdRawFrame(Data(ev2Text.utf8)).write(to: zstPath)
        try createState5SQLite(
            at: stateDB,
            includeMsColumn: true,
            rows: [
                (id: "t-switch", rolloutPath: jsonlPath.path, createdAt: nowSec - 300, updatedAt: nowSec - 30,
                 updatedAtMs: (nowSec - 30) * 1000, cwd: "/tmp/p1", source: "cli", model: "gpt-5.4"),
            ]
        )
        let known2 = try store.allCursorDigests()
        let det3 = try detector.detect(context: ctx, previous: WarehouseStatFingerprint(), knownCursors: known2, mode: .dailyReconcile)
        for meta in det3.hotSources where meta.logicalID == "t-switch" {
            _ = try drainSource(worker: worker, meta: meta, codexStateDB: stateDB, now: now)
        }
        let usage3 = try builder.buildLocalUsage(scope: .codex, context: ctx, projectPathByKey: det3.projectPathByKey, isTodayPending: false).local
        expect(usage3?.todayTokens == 3000, "Appended .jsonl.zst must incrementally add only delta (1200+1800=3000), got \(String(describing: usage3?.todayTokens))")

        // Case B3: Modified prefix in `.jsonl.zst` => UsageFileStamp detects mismatch and cleanly rebuilds without duplicate tokens!
        let rewrittenText = makeCodexJSONL(events: [
            (ts: now.addingTimeInterval(-100), input: 4000, cached: 0, output: 500, reasoning: 0, model: "gpt-5.4")
        ])
        try encodeZstdRawFrame(Data(rewrittenText.utf8)).write(to: zstPath)
        try createState5SQLite(
            at: stateDB,
            includeMsColumn: true,
            rows: [
                (id: "t-switch", rolloutPath: jsonlPath.path, createdAt: nowSec - 300, updatedAt: nowSec,
                 updatedAtMs: nowSec * 1000, cwd: "/tmp/p1", source: "cli", model: "gpt-5.4"),
            ]
        )
        let known3 = try store.allCursorDigests()
        let det4 = try detector.detect(context: ctx, previous: WarehouseStatFingerprint(), knownCursors: known3, mode: .dailyReconcile)
        for meta in det4.hotSources where meta.logicalID == "t-switch" {
            _ = try drainSource(worker: worker, meta: meta, codexStateDB: stateDB, now: now)
        }
        let usage4 = try builder.buildLocalUsage(scope: .codex, context: ctx, projectPathByKey: det4.projectPathByKey, isTodayPending: false).local
        expect(usage4?.todayTokens == 4500, "Rewritten .jsonl.zst prefix must trigger clean rebuild to 4500, got \(String(describing: usage4?.todayTokens))")

        // Case C: Permanent missing file => status = missing_preserved, preserves 4500 history & exits hot queue
        try FileManager.default.removeItem(at: zstPath)
        let known4 = try store.allCursorDigests()
        let det5 = try detector.detect(context: ctx, previous: WarehouseStatFingerprint(), knownCursors: known4, mode: .dailyReconcile)
        try worker.markDisappeared(det5.disappearedPKs)
        for meta in det5.hotSources + det5.backfillSources where meta.logicalID == "t-switch" {
            _ = try drainSource(worker: worker, meta: meta, codexStateDB: stateDB, now: now)
        }
        let missingCur = try store.loadCursor(runtime: "codex", logicalID: "t-switch")
        expect(missingCur?.status == "missing_preserved", "Disappeared source must transition to missing_preserved")
        let usage5 = try builder.buildLocalUsage(scope: .codex, context: ctx, projectPathByKey: det5.projectPathByKey, isTodayPending: false).local
        expect(usage5?.todayTokens == 4500 && (usage5?.historyMissingSources ?? 0) >= 1,
               "missing_preserved must retain 4500 historical tokens and report missing source count")
        let known5 = try store.allCursorDigests()
        let det6 = try detector.detect(context: ctx, previous: WarehouseStatFingerprint(), knownCursors: known5, mode: .hotTodayOnly)
        expect(!det6.hotSources.contains { $0.logicalID == "t-switch" },
               "missing_preserved source must exit hot queue")
    }

    // MARK: - 4. Fork Deferral, Multi-Level A->B->C, Dual Independent Locks & Inference Seq Parity

    private static func testForkDeferralMultiLevelDualLocksAndInferenceSeq(
        root: URL,
        expect: (@autoclosure () -> Bool, String) -> Void
    ) throws {
        let now = Date(timeIntervalSince1970: 1_780_200_000)
        let nowSec = Int64(now.timeIntervalSince1970)
        let oldSec = nowSec - 86400 * 10 // 10 days ago (NOT in hotTodayOnly!)
        let home = root.appendingPathComponent("fork-home", isDirectory: true)
        let codexDir = home.appendingPathComponent(".codex", isDirectory: true)
        let sessionsDir = codexDir.appendingPathComponent("sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)

        let pathA = sessionsDir.appendingPathComponent("fork-A.jsonl")
        let pathB = sessionsDir.appendingPathComponent("fork-B.jsonl")
        let pathC = sessionsDir.appendingPathComponent("fork-C.jsonl")
        let pathBadParent = sessionsDir.appendingPathComponent("bad-parent.jsonl.zst")
        let pathChildOfBad = sessionsDir.appendingPathComponent("child-of-bad.jsonl")

        let evShared1 = (ts: Date(timeIntervalSince1970: Double(oldSec)), input: Int64(1000), cached: Int64(0), output: Int64(100), reasoning: Int64(0), model: "gpt-5.4")
        let evShared2 = (ts: Date(timeIntervalSince1970: Double(oldSec + 30)), input: Int64(2000), cached: Int64(0), output: Int64(200), reasoning: Int64(0), model: "gpt-5.4")
        let evBOnly   = (ts: Date(timeIntervalSince1970: Double(nowSec - 120)), input: Int64(500), cached: Int64(0), output: Int64(50), reasoning: Int64(0), model: "gpt-5.4")
        let evCOnly   = (ts: Date(timeIntervalSince1970: Double(nowSec - 60)), input: Int64(700), cached: Int64(0), output: Int64(70), reasoning: Int64(0), model: "gpt-5.4")

        // A has shared1 + shared2 (with inference turns)
        try makeCodexJSONLWithTurns(sessionID: "fork-A", forkedFrom: nil, events: [evShared1, evShared2]).write(to: pathA, atomically: true, encoding: .utf8)
        // B forks A: has shared1 + shared2 + evBOnly
        try makeCodexJSONLWithTurns(sessionID: "fork-B", forkedFrom: "fork-A", events: [evShared1, evShared2, evBOnly]).write(to: pathB, atomically: true, encoding: .utf8)
        // C forks B: has shared1 + shared2 + evBOnly + evCOnly
        try makeCodexJSONLWithTurns(sessionID: "fork-C", forkedFrom: "fork-B", events: [evShared1, evShared2, evBOnly, evCOnly]).write(to: pathC, atomically: true, encoding: .utf8)

        // Corrupt parent + valid child to verify no deadlock
        try Data([0x28, 0xB5, 0x2F, 0xFD, 0xFF, 0x00]).write(to: pathBadParent)
        try makeCodexJSONLWithTurns(sessionID: "child-of-bad", forkedFrom: "bad-parent", events: [
            (ts: now, input: 300, cached: 0, output: 30, reasoning: 0, model: "gpt-5.4")
        ]).write(to: pathChildOfBad, atomically: true, encoding: .utf8)

        let stateDB = codexDir.appendingPathComponent("state_5.sqlite")
        try createState5SQLite(
            at: stateDB,
            includeMsColumn: true,
            rows: [
                (id: "fork-A", rolloutPath: pathA.path, createdAt: oldSec, updatedAt: oldSec + 30,
                 updatedAtMs: (oldSec + 30) * 1000, cwd: "/tmp/p", source: "cli", model: "gpt-5.4"),
                (id: "fork-B", rolloutPath: pathB.path, createdAt: nowSec - 180, updatedAt: nowSec - 120,
                 updatedAtMs: (nowSec - 120) * 1000, cwd: "/tmp/p", source: "cli", model: "gpt-5.4"),
                (id: "fork-C", rolloutPath: pathC.path, createdAt: nowSec - 90, updatedAt: nowSec - 60,
                 updatedAtMs: (nowSec - 60) * 1000, cwd: "/tmp/p", source: "cli", model: "gpt-5.4"),
                (id: "bad-parent", rolloutPath: pathBadParent.path, createdAt: oldSec, updatedAt: oldSec,
                 updatedAtMs: oldSec * 1000, cwd: "/tmp/p", source: "cli", model: "gpt-5.4"),
                (id: "child-of-bad", rolloutPath: pathChildOfBad.path, createdAt: nowSec - 30, updatedAt: nowSec - 10,
                 updatedAtMs: (nowSec - 10) * 1000, cwd: "/tmp/p", source: "cli", model: "gpt-5.4"),
            ]
        )

        let ctx = makeContext(home: home, cache: root.appendingPathComponent("fork-cache"), now: now)
        let store = try WarehouseStore(directory: WarehouseStore.warehouseDirectory(context: ctx))
        let detector = WarehouseChangeDetector()
        let worker = WarehouseIngestWorker(store: store, detector: detector, customParser: { try WarehouseParseHelper.executeInProcess($0) })
        let builder = WarehouseViewBuilder(store: store)

        // P0 hot-today ONLY sees fork-C, fork-B, child-of-bad (NOT historical fork-A or bad-parent!)
        let detHot = try detector.detect(context: ctx, previous: WarehouseStatFingerprint(), knownCursors: [:], mode: .hotTodayOnly)
        expect(!detHot.hotSources.contains { $0.logicalID == "fork-A" },
               "Historical fork-A should not be in hotTodayOnly initial list")
        var queue = detHot.hotSources
        var promotedAnyParent = false
        var steps = 0
        while !queue.isEmpty && steps < 40 {
            steps += 1
            let meta = queue.removeFirst()
            let res = try worker.processOneBatch(meta: meta, codexStateDB: stateDB, now: now)
            if let promoted = res.promotedParent {
                promotedAnyParent = true
                queue.removeAll { $0.runtime == promoted.runtime && $0.logicalID == promoted.logicalID }
                queue.insert(meta, at: 0)
                queue.insert(promoted, at: 0)
            } else if !res.completedSource {
                queue.insert(meta, at: 0)
            }
        }
        expect(promotedAnyParent, "Child-before-parent in P0 must promote historical parent from state_5.sqlite")
        expect(queue.isEmpty, "Queue must converge without deadlock even with corrupt parent")

        // Verify exact totals across A + B + C + child-of-bad:
        // A: 1100 + 2200 = 3300 (historical)
        // B unique: 550 (today)
        // C unique: 770 (today)
        // child-of-bad: 330 (today)
        // Total today = 550 + 770 + 330 = 1650; Total lifetime = 3300 + 1650 = 4950
        let local = try builder.buildLocalUsage(scope: .codex, context: ctx, projectPathByKey: detHot.projectPathByKey, isTodayPending: false).local
        expect(local?.todayTokens == 1650, "Multi-level fork today tokens expected 1650, got \(String(describing: local?.todayTokens))")
        expect(local?.lifetimeTokens == 4950, "Multi-level fork lifetime tokens expected 4950, got \(String(describing: local?.lifetimeTokens))")
        expect(local?.detailedUsage?.tokenEventCount == 5, "Unique tokenEventCount across A(2)+B(1)+C(1)+child(1) expected 5, got \(String(describing: local?.detailedUsage?.tokenEventCount))")

        // Verify dual independent locks: B diverged on both token & inference, so both locked;
        // Now test child that reaches parent EOF without divergence => locks must remain 0!
        let pathD = sessionsDir.appendingPathComponent("fork-D-eof.jsonl")
        try makeCodexJSONLWithTurns(sessionID: "fork-D-eof", forkedFrom: "fork-A", events: [evShared1, evShared2]).write(to: pathD, atomically: true, encoding: .utf8)
        let metaD = DiscoveredSourceMeta(
            runtime: "codex", logicalID: "fork-D-eof", rawLocator: pathD.path, locatorRank: pathD.path,
            threadModel: "gpt-5.4", projectPath: "/tmp/p", projectKey: "/tmp/p", projectName: "p",
            sourceKind: "main", automationID: nil, createdAtMs: nowSec * 1000, updatedAtMs: nowSec * 1000
        )
        _ = try drainSource(worker: worker, meta: metaD, codexStateDB: stateDB, now: now)
        let curD = try store.loadCursor(runtime: "codex", logicalID: "fork-D-eof")
        expect(curD?.tokenPrefixLocked == false && curD?.inferencePrefixLocked == false,
               "Reaching parent EOF without divergence must NOT lock token or inference prefix")

        // Verify multi-batch `dwd_inference_sample_35d` seq does NOT overwrite previous batch
        let pathMulti = sessionsDir.appendingPathComponent("multi-batch-inf.jsonl")
        var batchEvents: [(ts: Date, input: Int64, cached: Int64, output: Int64, reasoning: Int64, model: String)] = []
        for i in 0..<250 {
            batchEvents.append((
                ts: now.addingTimeInterval(Double(-250 + i)),
                input: 100, cached: 0, output: 50, reasoning: 0, model: "gpt-5.4"
            ))
        }
        // 250 turns * 3 lines = 750 lines > 400 lines per batch => guarantees >= 2 batches!
        try makeCodexJSONLWithTurns(sessionID: "multi-batch-inf", forkedFrom: nil, events: batchEvents).write(to: pathMulti, atomically: true, encoding: .utf8)
        let metaMulti = DiscoveredSourceMeta(
            runtime: "codex", logicalID: "multi-batch-inf", rawLocator: pathMulti.path, locatorRank: pathMulti.path,
            threadModel: "gpt-5.4", projectPath: "/tmp/p", projectKey: "/tmp/p", projectName: "p",
            sourceKind: "main", automationID: nil, createdAtMs: nowSec * 1000, updatedAtMs: nowSec * 1000
        )
        let batches = try drainSource(worker: worker, meta: metaMulti, codexStateDB: stateDB, now: now)
        let multiPK = try store.loadCursor(runtime: "codex", logicalID: "multi-batch-inf")!.sourcePK
        let infCount = try store.scalar("SELECT COUNT(*) FROM dwd_inference_sample_35d WHERE source_pk = ?", [.integer(multiPK)]) ?? 0
        expect(batches >= 2 && infCount == 250,
               "Multi-batch inference ingest must preserve all 250 seq rows without overwrite (batches=\(batches), rows=\(infCount))")
    }

    // MARK: - 5. Claude Dedup, Single-Source Rebuild Without Self-Collision, Peer Promotion & Fallback

    private static func testClaudeDedupRebuildWithoutSelfCollisionAndPeerPromotion(
        root: URL,
        expect: (@autoclosure () -> Bool, String) -> Void
    ) throws {
        let now = Date(timeIntervalSince1970: 1_780_300_000)
        let home = root.appendingPathComponent("claude-home", isDirectory: true)
        let projDir = home.appendingPathComponent(".claude/projects/demo-proj", isDirectory: true)
        try FileManager.default.createDirectory(at: projDir, withIntermediateDirectories: true)

        let mainFile = projDir.appendingPathComponent("a-main.jsonl")
        let subFile  = projDir.appendingPathComponent("z-subagent.jsonl")
        let tsISO = ISO8601DateFormatter().string(from: now.addingTimeInterval(-30))
        let sharedLine = """
        {"timestamp":"\(tsISO)","cwd":"/tmp/demo","requestId":"req-1","message":{"id":"msg-1","model":"claude-sonnet-4-6","usage":{"input_tokens":1000,"cache_read_input_tokens":200,"cache_creation_input_tokens":100,"output_tokens":300}}}
        """
        let uniqueSubLine = """
        {"timestamp":"\(tsISO)","cwd":"/tmp/demo","requestId":"req-2","message":{"id":"msg-2","model":"claude-sonnet-4-6","usage":{"input_tokens":500,"cache_read_input_tokens":0,"cache_creation_input_tokens":0,"output_tokens":100}}}
        """
        try (sharedLine + "\n").write(to: mainFile, atomically: true, encoding: .utf8)
        try (sharedLine + "\n" + uniqueSubLine + "\n").write(to: subFile, atomically: true, encoding: .utf8)

        let ctx = makeContext(home: home, cache: root.appendingPathComponent("claude-cache"), now: now)
        let store = try WarehouseStore(directory: WarehouseStore.warehouseDirectory(context: ctx))
        let detector = WarehouseChangeDetector()
        let worker = WarehouseIngestWorker(store: store, detector: detector, customParser: { try WarehouseParseHelper.executeInProcess($0) })
        let builder = WarehouseViewBuilder(store: store)

        let det1 = try detector.detect(context: ctx, previous: WarehouseStatFingerprint(), knownCursors: [:], mode: .dailyReconcile)
        for meta in det1.hotSources + det1.backfillSources {
            _ = try drainSource(worker: worker, meta: meta, codexStateDB: nil, now: now)
        }
        // msg-1 = 1000+200+100+300 = 1600; msg-2 = 500+100 = 600; total = 2200 (msg-1 deduped!)
        let claude1 = try builder.buildLocalUsage(scope: .claudeCode, context: ctx, projectPathByKey: det1.projectPathByKey, isTodayPending: false).local
        expect(claude1?.todayTokens == 2200, "Claude cross-file dedup expected 2200 tokens, got \(String(describing: claude1?.todayTokens))")
        expect(claude1?.detailedUsage?.today.tokens.cachedInputTokens == 200
               && claude1?.detailedUsage?.today.tokens.cacheWriteInputTokens == 100,
               "Claude cache_creation must map to cacheWriteInputTokens rather than cachedInputTokens")
        expect(abs((claude1?.detailedUsage?.today.estimatedCostUSD ?? 0) - 0.010935) < 1e-9
               && claude1?.detailedUsage?.today.usesReferencePricing == false,
               "Claude Sonnet 4.6 official cost with 5m cache write should equal 0.010935 (got \(claude1?.detailedUsage?.today.estimatedCostUSD ?? -1))")
        expect(claude1?.usageTrend?.modelTrends == nil, "Claude UsageTrend must keep modelTrends == nil")

        // Single-source rebuild of the winner (`a-main.jsonl`) MUST NOT self-collide and zero out msg-1!
        let mainMeta = (det1.hotSources + det1.backfillSources).first { URL(fileURLWithPath: $0.rawLocator).lastPathComponent == "a-main.jsonl" }!
        let mainPK = try store.loadCursor(runtime: "claude-code", logicalID: mainMeta.logicalID)!.sourcePK
        try store.transaction {
            try store.execute("UPDATE source_cursor SET needs_rebuild = 1, status = 'pending' WHERE source_pk = ?", [.integer(mainPK)])
        }
        _ = try drainSource(worker: worker, meta: mainMeta, codexStateDB: nil, now: now)
        let claudeAfterRebuild = try builder.buildLocalUsage(scope: .claudeCode, context: ctx, projectPathByKey: det1.projectPathByKey, isTodayPending: false).local
        expect(claudeAfterRebuild?.todayTokens == 2200,
               "Claude single-source rebuild must NOT self-collide and lose msg-1; got \(String(describing: claudeAfterRebuild?.todayTokens))")

        // Winner deletion -> releaseClaudeSourceAndPromotePeers -> peer (`z-subagent.jsonl`) promoted to rebuild and takes msg-1!
        let subMeta = (det1.hotSources + det1.backfillSources).first { URL(fileURLWithPath: $0.rawLocator).lastPathComponent == "z-subagent.jsonl" }!
        try FileManager.default.removeItem(at: mainFile)
        try worker.releaseClaudeSourceAndPromotePeers(sourcePK: mainPK)
        let subCursor = try store.loadCursor(runtime: "claude-code", logicalID: subMeta.logicalID)
        expect(subCursor?.needsRebuild == true, "Deleting Claude winner must mark peer needs_rebuild = 1")
        _ = try drainSource(worker: worker, meta: subMeta, codexStateDB: nil, now: now)
        let claudeAfterPromo = try builder.buildLocalUsage(scope: .claudeCode, context: ctx, projectPathByKey: det1.projectPathByKey, isTodayPending: false).local
        expect(claudeAfterPromo?.todayTokens == 2200,
               "After winner deletion & peer promotion, total must stay 2200; got \(String(describing: claudeAfterPromo?.todayTokens))")

        // Native fallback when no Claude project files exist
        let fallbackHome = root.appendingPathComponent("claude-fallback-home", isDirectory: true)
        try FileManager.default.createDirectory(at: fallbackHome.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try #"{"totalTokens":200000,"todayTokens":1200,"sevenDayTokens":3000,"totalCostUSD":1.25}"#
            .write(to: fallbackHome.appendingPathComponent(".claude/stats-cache.json"), atomically: true, encoding: .utf8)
        let fbCtx = makeContext(home: fallbackHome, cache: root.appendingPathComponent("claude-fb-cache"), now: now)
        let fbStore = try WarehouseStore(directory: WarehouseStore.warehouseDirectory(context: fbCtx))
        let fbBuilder = WarehouseViewBuilder(store: fbStore)
        let fbLocal = try fbBuilder.buildLocalUsage(scope: .claudeCode, context: fbCtx, projectPathByKey: [:], isTodayPending: false).local
        expect(fbLocal?.lifetimeTokens == 200_000, "Claude native stats-cache fallback must preserve lifetimeTokens=200000")

        // Claude 5m/1h cache writes + Fast mode + Haiku 5.5 >100K long context through Warehouse v3
        let richHome = root.appendingPathComponent("claude-rich-home", isDirectory: true)
        let richProj = richHome.appendingPathComponent(".claude/projects/rich-proj", isDirectory: true)
        try FileManager.default.createDirectory(at: richProj, withIntermediateDirectories: true)
        let richFile = richProj.appendingPathComponent("session.jsonl")
        let richLines = [
            #"{"timestamp":"\#(tsISO)","cwd":"/tmp/rich","message":{"id":"r1","model":"claude-opus-5-5","usage":{"input_tokens":10000,"cache_read_input_tokens":40000,"cache_creation_input_tokens":30000,"cache_creation":{"ephemeral_5m_input_tokens":10000,"ephemeral_1h_input_tokens":20000},"output_tokens":10000,"service_tier":"standard","speed":"fast"}}}"#,
            #"{"timestamp":"\#(tsISO)","cwd":"/tmp/rich","message":{"id":"r2","model":"claude-haiku-5-5","usage":{"input_tokens":60000,"cache_read_input_tokens":40000,"cache_creation_input_tokens":20000,"cache_creation":{"ephemeral_5m_input_tokens":10000,"ephemeral_1h_input_tokens":10000},"output_tokens":10000,"service_tier":"standard","speed":"standard"}}}"#
        ].joined(separator: "\n") + "\n"
        try richLines.write(to: richFile, atomically: true, encoding: .utf8)
        let richCtx = makeContext(home: richHome, cache: root.appendingPathComponent("claude-rich-cache"), now: now)
        let richSync = try WarehouseScheduler.runBoundedSync(context: richCtx, deadlineSeconds: 8, mode: .dailyReconcile)
        let richToday = richSync.claude?.detailedUsage?.today
        expect(richToday?.tokens.cachedInputTokens == 80_000
               && richToday?.tokens.cacheWriteInputTokens == 50_000
               && richToday?.tokens.cacheWrite1hInputTokens == 30_000,
               "Warehouse v3 must preserve Claude cached=80k, write=50k, write1h=30k")
        expect(abs((richToday?.estimatedCostUSD ?? 0) - 0.98925) < 1e-9
               && richToday?.usesReferencePricing == false,
               "Warehouse v3 Claude Opus 5.5 fast + 1h write + Haiku 5.5 >100k should equal 0.98925 (got \(richToday?.estimatedCostUSD ?? -1))")
        expect(abs((richSync.aggregate?.detailedUsage?.today.estimatedCostUSD ?? 0) - 0.98925) < 1e-9,
               "Warehouse aggregate view must match single-runtime Claude 1h cache write cost")
    }

    // MARK: - 6. Pricing Long-Context Parity & Timezone Switch 0-Reparse

    private static func testPricingLongContextParityAndTimezoneZeroReparse(
        root: URL,
        expect: (@autoclosure () -> Bool, String) -> Void
    ) throws {
        // Choose timestamp at 2026-06-15 02:30:00 UTC:
        // In Asia/Shanghai (+8) -> 2026-06-15 10:30 (Jun 15)
        // In America/Los_Angeles (-7) -> 2026-06-14 19:30 (Jun 14)
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        comps.year = 2026; comps.month = 6; comps.day = 15; comps.hour = 2; comps.minute = 30
        let ts = comps.date!
        let nowSec = Int64(ts.timeIntervalSince1970)

        let home = root.appendingPathComponent("pricing-home", isDirectory: true)
        let sessions = home.appendingPathComponent(".codex/sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let file = sessions.appendingPathComponent("pricing-test.jsonl")

        // Event 1: gpt-5.5 above 272K longContextThreshold with cached > input clamp edge!
        // Event 2: gpt-5.4 normal context
        let ev1 = (ts: ts, input: Int64(300_000), cached: Int64(310_000), output: Int64(10_000), reasoning: Int64(2_000), model: "gpt-5.5")
        let ev2 = (ts: ts, input: Int64(50_000), cached: Int64(10_000), output: Int64(5_000), reasoning: Int64(0), model: "gpt-5.4")
        try makeCodexJSONL(events: [ev1, ev2]).write(to: file, atomically: true, encoding: .utf8)
        try createState5SQLite(
            at: home.appendingPathComponent(".codex/state_5.sqlite"),
            includeMsColumn: true,
            rows: [(id: "pricing-test", rolloutPath: file.path, createdAt: nowSec - 60, updatedAt: nowSec,
                    updatedAtMs: nowSec * 1000, cwd: "/tmp/pricing", source: "cli", model: "gpt-5.4")]
        )

        let ctxSH = makeContext(home: home, cache: root.appendingPathComponent("pricing-cache"), now: ts, zone: "Asia/Shanghai")
        let store = try WarehouseStore(directory: WarehouseStore.warehouseDirectory(context: ctxSH))
        let detector = WarehouseChangeDetector()
        let worker = WarehouseIngestWorker(store: store, detector: detector, customParser: { try WarehouseParseHelper.executeInProcess($0) })
        let builder = WarehouseViewBuilder(store: store)
        let det = try detector.detect(context: ctxSH, previous: WarehouseStatFingerprint(), knownCursors: [:], mode: .dailyReconcile)
        for meta in det.hotSources + det.backfillSources {
            _ = try drainSource(worker: worker, meta: meta, codexStateDB: home.appendingPathComponent(".codex/state_5.sqlite"), now: ts)
        }

        let localSH = try builder.buildLocalUsage(scope: .codex, context: ctxSH, projectPathByKey: det.projectPathByKey, isTodayPending: false).local!
        let direct1 = ModelPricingCatalog.shared.price(for: ev1.model).estimate(
            input: ev1.input, cached: ev1.cached, write: 0, output: ev1.output, serviceTier: nil
        )
        let direct2 = ModelPricingCatalog.shared.price(for: ev2.model).estimate(
            input: ev2.input, cached: ev2.cached, write: 0, output: ev2.output, serviceTier: nil
        )
        let expectedCost = direct1 + direct2
        let actualCost = localSH.detailedUsage?.lifetime.estimatedCostUSD ?? -1
        expect(abs(actualCost - expectedCost) < 1e-6,
               "Pricing parity with gpt-5.5 272K long-context + cached clamp failed: expected \(expectedCost), got \(actualCost)")

        // Switch timezone to America/Los_Angeles (0 writes, 0 reparses, < 50ms)
        let ctxLA = makeContext(home: home, cache: root.appendingPathComponent("pricing-cache"), now: ts.addingTimeInterval(3600 * 6), zone: "America/Los_Angeles")
        // ts + 6h = 2026-06-15 08:30 UTC = 2026-06-15 01:30 LA -> ev at 2026-06-14 19:30 LA is YESTERDAY in LA, TODAY in Shanghai!
        let dvBefore = try store.scalar("PRAGMA data_version")
        let t0 = ProcessInfo.processInfo.systemUptime
        let localLA = try builder.buildLocalUsage(scope: .codex, context: ctxLA, projectPathByKey: det.projectPathByKey, isTodayPending: false).local!
        let elapsedMs = (ProcessInfo.processInfo.systemUptime - t0) * 1000
        let dvAfter = try store.scalar("PRAGMA data_version")
        expect(dvBefore == dvAfter, "Timezone rebuild must perform 0 SQLite writes")
        expect(elapsedMs < 50, "Timezone rebuild must complete in < 50ms, took \(elapsedMs)ms")
        expect(localSH.todayTokens == 365_000 && localLA.todayTokens == 0 && localLA.sevenDayTokens == 365_000,
               "Timezone switch must re-bucket 15m UTC buckets accurately (SH today=\(localSH.todayTokens), LA today=\(localLA.todayTokens), LA 7d=\(localLA.sevenDayTokens))")
    }

    // MARK: - 7. Snapshot v2 Cap (<= 256 KiB), Privacy, Cross-Day Baseline & Write Guard

    private static func testSnapshotV2CapPrivacyCrossDayAndWriteGuard(
        root: URL,
        expect: (@autoclosure () -> Bool, String) -> Void
    ) throws {
        let now = Date(timeIntervalSince1970: 1_780_400_000)
        let home = root.appendingPathComponent("snap-home", isDirectory: true)
        let cache = root.appendingPathComponent("snap-cache", isDirectory: true)
        let ctxDay1 = makeContext(home: home, cache: cache, now: now, zone: "Asia/Shanghai")

        // Build heavy 180-day x 15-model snapshot with sensitive paths using real archivedTrend
        let stats = ctxDay1.statistics
        let startDay = stats.calendar.date(byAdding: .day, value: -179, to: stats.startOfDay(for: now))!
        var dailyTotals: [String: PricedTokenUsage] = [:]
        var modelDays: [String: [String: PricedTokenUsage]] = [:]
        var modelNames: [String: String] = [:]
        for d in 0..<180 {
            let date = stats.calendar.date(byAdding: .day, value: d, to: startDay)!
            let key = stats.dayKey(for: date)
            let dayTok = TokenBreakdown(inputTokens: 10000, cachedInputTokens: 2000, outputTokens: 1000, reasoningOutputTokens: 200, totalTokens: 11000)
            dailyTotals[key] = PricedTokenUsage(tokens: dayTok, estimatedCostUSD: 0.42, usesReferencePricing: false)
            for m in 0..<15 {
                let mid = "model-\(m)"
                modelNames[mid] = mid
                let t = Int64(1000 * (15 - m))
                let mt = TokenBreakdown(inputTokens: t, cachedInputTokens: 0, outputTokens: 100, reasoningOutputTokens: 0, totalTokens: t + 100)
                modelDays[mid, default: [:]][key] = PricedTokenUsage(tokens: mt, estimatedCostUSD: 0.05, usesReferencePricing: false)
            }
        }
        let heavyTrend = CodexUsageReader().archivedTrend(
            days: dailyTotals, statistics: stats, models: modelDays, names: modelNames
        )
        let secretPath = "/Users/secret-alice/private-repo/secret-project"
        let codexLocal = LocalUsage(
            lifetimeTokens: 5_000_000, todayTokens: 11_000, sevenDayTokens: 77_000, threadCount: 120,
            lastUpdatedAt: now, dailyBuckets: [], recentThreads: [],
            detailedUsage: DetailedUsage(
                today: PricedTokenUsage(tokens: TokenBreakdown(inputTokens: 10000, cachedInputTokens: 2000, outputTokens: 1000, reasoningOutputTokens: 200, totalTokens: 11000), estimatedCostUSD: 0.42, usesReferencePricing: false),
                sevenDay: PricedTokenUsage(tokens: TokenBreakdown(inputTokens: 70000, cachedInputTokens: 14000, outputTokens: 7000, reasoningOutputTokens: 1400, totalTokens: 77000), estimatedCostUSD: 2.94, usesReferencePricing: false),
                month: PricedTokenUsage(tokens: TokenBreakdown(inputTokens: 300000, cachedInputTokens: 60000, outputTokens: 30000, reasoningOutputTokens: 6000, totalTokens: 330000), estimatedCostUSD: 12.6, usesReferencePricing: false),
                lifetime: PricedTokenUsage(tokens: TokenBreakdown(inputTokens: 4500000, cachedInputTokens: 900000, outputTokens: 500000, reasoningOutputTokens: 100000, totalTokens: 5000000), estimatedCostUSD: 190.0, usesReferencePricing: false),
                parsedFileCount: 120, tokenEventCount: 800
            ),
            usageTrend: heavyTrend,
            inferencePerformance: ModelInferencePerformanceHistory(
                recordingStartedAt: startDay,
                today: ModelInferencePerformance(period: .today, coverageDayCount: 1, groups: [], totalCallCount: 3),
                sevenDays: ModelInferencePerformance(period: .sevenDays, coverageDayCount: 7, groups: [], totalCallCount: 21),
                twentyEightDays: ModelInferencePerformance(period: .twentyEightDays, coverageDayCount: 28, groups: [], totalCallCount: 80)
            ),
            projectBoard: ProjectBoard(
                recentProjects: [ProjectUsage(id: secretPath, name: "secret-project", fullPath: secretPath, tokens: 77000, estimatedCostUSD: 2.94, threadCount: 5, lastActiveAt: now, sourceQuality: .detailed)],
                allProjects: [ProjectUsage(id: secretPath, name: "secret-project", fullPath: secretPath, tokens: 5000000, estimatedCostUSD: 190.0, threadCount: 120, lastActiveAt: now, sourceQuality: .detailed)]
            ),
            toolUsages: [ToolUsage(id: "shell", name: "shell", category: "shell", callCount: 50, estimatedTokens: 100000, estimatedCostUSD: 2.0)],
            skillUsages: [SkillUsage(id: "sk", name: "my-skill", path: secretPath + "/SKILL.md", sourceLabel: "Codex", loadCount: 4, threadCount: 2, staticTokenEstimate: 500, staticByteCount: 2000, lastLoadedAt: now)]
        )
        let claudeTrend = UsageTrend(
            dayBuckets: heavyTrend.dayBuckets, heatmapWeeks: heavyTrend.heatmapWeeks, heatmapThresholds: heavyTrend.heatmapThresholds,
            summary: heavyTrend.summary, modelTrends: nil,
            month: heavyTrend.month, projectedMonthCostUSD: heavyTrend.projectedMonthCostUSD, activeDayCount: heavyTrend.activeDayCount, sourceQuality: .detailed
        )
        let claudeLocal = LocalUsage(
            lifetimeTokens: 200_000, todayTokens: 5_000, sevenDayTokens: 35_000, threadCount: 10,
            lastUpdatedAt: now, dailyBuckets: [], recentThreads: [], detailedUsage: nil, usageTrend: claudeTrend,
            inferencePerformance: nil, projectBoard: nil, toolUsages: [], skillUsages: []
        )
        let leadershipReportToday = LeadershipReport(
            period: .today, score: 88, coreScore: 88,
            title: LeadershipTitle(level: 5, name: "硅基统帅", lowerBound: 76, upperBound: 89),
            dimensions: [], maturity: 1.0, evidenceCoverage: 1.0, activeDayCount: 1,
            agentCount: 3, aiHours: 1.5, autonomousHours: 0.8, averageParallelism: 1.5, peakConcurrency: 2,
            projectCount: 1, dailyPoints: [], projects: []
        )
        let leadershipReport28 = LeadershipReport(
            period: .twentyEightDays, score: 82, coreScore: 82,
            title: LeadershipTitle(level: 5, name: "硅基统帅", lowerBound: 76, upperBound: 89),
            dimensions: [], maturity: 1.0, evidenceCoverage: 1.0, activeDayCount: 20,
            agentCount: 40, aiHours: 32.0, autonomousHours: 18.0, averageParallelism: 2.0, peakConcurrency: 4,
            projectCount: 3,
            dailyPoints: [LeadershipDayPoint(day: startDay, agentCount: 3, aiHours: 2.0, peakConcurrency: 2)],
            projects: []
        )
        let leadership = LeadershipDashboardSnapshot(
            modelVersion: LeadershipScoreModel.version,
            refreshedAt: now,
            reports: [leadershipReportToday, leadershipReport28]
        )
        let codexSnap = RuntimeUsageSnapshot(
            scope: .codex,
            snapshot: UsageSnapshot(
                refreshedAt: now, account: nil, limitId: nil, limitName: nil, quotaReadSucceeded: false,
                fiveHourQuota: nil, sevenDayQuota: nil, monthlyQuota: nil, credits: nil,
                cloudLifetimeTokens: nil, local: codexLocal, taskBoard: nil, messages: []
            ),
            status: .localOnly, quotaSourceLabel: "Codex", usageSourceLabel: "Local"
        )
        let claudeSnap = RuntimeUsageSnapshot(
            scope: .claudeCode,
            snapshot: UsageSnapshot(
                refreshedAt: now, account: nil, limitId: nil, limitName: nil, quotaReadSucceeded: false,
                fiveHourQuota: nil, sevenDayQuota: nil, monthlyQuota: nil, credits: nil,
                cloudLifetimeTokens: nil, local: claudeLocal, taskBoard: nil, messages: []
            ),
            status: .localOnly, quotaSourceLabel: "Claude", usageSourceLabel: "Local"
        )
        let runtimes = [codexSnap, claudeSnap]
        let snapshot = MultiRuntimeUsageSnapshot(
            refreshedAt: now,
            runtimes: runtimes,
            aggregate: AgentUsageAggregator().aggregate(runtimes, at: now),
            leadership: leadership,
            statisticsIdentity: StatisticsIdentity(
                preference: ctxDay1.statistics.preference,
                resolvedIdentifier: ctxDay1.statistics.resolvedIdentifier,
                generation: 1,
                now: now
            )
        )

        let store = HomeSnapshotStore()
        expect(store.writeV2(snapshot, context: ctxDay1), "writeV2 must succeed for 180d x 15-model snapshot")
        let v2URL = ctxDay1.cacheDirectory.appendingPathComponent(HomeSnapshotStore.v2FileName)
        let rawBytes = store.readBoundedBytes(at: v2URL, maximumBytes: HomeSnapshotStore.maximumBytes) ?? Data()
        expect(!rawBytes.isEmpty && rawBytes.count <= HomeSnapshotStore.maximumBytes,
               "home-snapshot-v2.json must be <= 256 KiB, got \(rawBytes.count) bytes")
        let rawText = String(decoding: rawBytes, as: UTF8.self)
        expect(!rawText.contains(secretPath) && !rawText.contains("/Users/secret-alice"),
               "home-snapshot-v2.json must not contain raw file paths")

        // Same-day read
        let sameDay = store.readV2(context: ctxDay1)
        expect(sameDay != nil, "Same-day readV2 must restore snapshot")
        let restoredCodexSame = sameDay?.snapshot.runtime(for: .codex)
        let restoredClaudeSame = sameDay?.snapshot.runtime(for: .claudeCode)
        expect(restoredCodexSame?.snapshot.local?.isTodayPending == false && restoredCodexSame?.todayTokens == 11_000,
               "Same-day readV2 must preserve todayTokens=11000")
        expect((restoredCodexSame?.snapshot.local?.usageTrend?.modelTrends?.count ?? 99) <= 9,
               "CompactTrendRecord must cap model series to Top-8 + Other (<= 9)")
        expect(restoredClaudeSame?.snapshot.local?.usageTrend?.modelTrends == nil,
               "Claude modelTrends == nil must be preserved across writeV2 -> readV2")
        expect(sameDay?.hasLocalDetails[.codex] == true,
               "v2 snapshot with trend must set hasLocalDetails[.codex] == true")

        // Cross-day read (next morning!)
        let ctxDay2 = makeContext(home: home, cache: cache, now: now.addingTimeInterval(86400), zone: "Asia/Shanghai")
        let crossDay = store.readV2(context: ctxDay2)
        expect(crossDay != nil && crossDay?.isSameDay == false, "Cross-day readV2 must still restore historical baseline instead of returning nil")
        let crossCodex = crossDay?.snapshot.runtime(for: .codex)
        expect(crossCodex?.snapshot.local?.isTodayPending == true, "Cross-day restore must mark isTodayPending == true")
        expect(crossCodex?.todayTokens == nil, "Cross-day restore must keep RuntimeUsageSnapshot.todayTokens == nil")
        expect((crossCodex?.snapshot.local?.usageTrend?.dayBuckets.count ?? 0) >= 180,
               "Cross-day restore must preserve 180d historical trend anchored at anchorObservedAt")
        expect(crossDay?.snapshot.leadership.report(period: .twentyEightDays)?.score == 82,
               "Cross-day restore must preserve 28d historical leadership")
        expect(crossDay?.snapshot.leadership.report(period: .today) == nil,
               "Cross-day restore must clear yesterday's .today leadership report")
        expect(crossCodex?.snapshot.local?.inferencePerformance?.performance(for: .today) == nil,
               "Cross-day restore must clear yesterday's .today inference summary")
        expect(crossDay?.hasLocalDetails[.codex] == true && crossDay?.hasLeadershipDetails == true,
               "Cross-day restore must keep hasLocalDetails/hasLeadershipDetails == true so historical charts render immediately")

        // Write guard: refuse to overwrite v2 snapshot while isTodayPending == true!
        if let pendingSnap = crossDay?.snapshot {
            expect(!store.writeV2(pendingSnap, context: ctxDay2),
                   "writeV2 must refuse to persist when any runtime has isTodayPending == true")
        }
    }

    // MARK: - 8. Crash Idempotency Mid-Rebuild

    private static func testCrashIdempotencyMidRebuild(
        root: URL,
        expect: (@autoclosure () -> Bool, String) -> Void
    ) throws {
        let now = Date(timeIntervalSince1970: 1_780_500_000)
        let nowSec = Int64(now.timeIntervalSince1970)
        let home = root.appendingPathComponent("crash-home", isDirectory: true)
        let sessions = home.appendingPathComponent(".codex/sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)

        let file = sessions.appendingPathComponent("crash-src.jsonl")
        let initText = makeCodexJSONL(events: [
            (ts: now.addingTimeInterval(-600), input: 1000, cached: 0, output: 100, reasoning: 0, model: "gpt-5.4")
        ])
        try initText.write(to: file, atomically: true, encoding: .utf8)

        let ctx = makeContext(home: home, cache: root.appendingPathComponent("crash-cache"), now: now)
        let store = try WarehouseStore(directory: WarehouseStore.warehouseDirectory(context: ctx))
        let detector = WarehouseChangeDetector()
        let builder = WarehouseViewBuilder(store: store)
        let meta = DiscoveredSourceMeta(
            runtime: "codex", logicalID: "crash-src", rawLocator: file.path, locatorRank: file.path,
            threadModel: "gpt-5.4", projectPath: "/tmp/c", projectKey: "/tmp/c", projectName: "c",
            sourceKind: "main", automationID: nil, createdAtMs: nowSec * 1000, updatedAtMs: nowSec * 1000
        )

        let worker1 = WarehouseIngestWorker(store: store, detector: detector, customParser: { try WarehouseParseHelper.executeInProcess($0) })
        _ = try drainSource(worker: worker1, meta: meta, codexStateDB: nil, now: now)
        let before = try builder.buildLocalUsage(scope: .codex, context: ctx, projectPathByKey: [:], isTodayPending: false).local
        expect(before?.todayTokens == 1100, "Pre-rebuild baseline expected 1100")

        // Rewrite file with 600 events (1200 lines > 1000 lines/batch => guarantees >= 2 batches) and simulate mid-rebuild crash after batch 1
        var rebuiltEvents: [(ts: Date, input: Int64, cached: Int64, output: Int64, reasoning: Int64, model: String)] = []
        for i in 0..<600 {
            rebuiltEvents.append((ts: now.addingTimeInterval(Double(-600 + i)), input: 10, cached: 0, output: 2, reasoning: 0, model: "gpt-5.4"))
        }
        try makeCodexJSONL(events: rebuiltEvents).write(to: file, atomically: true, encoding: .utf8)
        let pk = try store.loadCursor(runtime: "codex", logicalID: "crash-src")!.sourcePK
        try store.transaction {
            try store.execute("UPDATE source_cursor SET needs_rebuild = 1, status = 'pending' WHERE source_pk = ?", [.integer(pk)])
        }

        // Run ONLY batch 1 on worker1, then discard worker1 (simulating crash mid-rebuild!)
        let step1 = try worker1.processOneBatch(meta: meta, codexStateDB: nil, now: now)
        expect(!step1.completedSource, "Rewritten 600-event source should require > 1 batch")
        worker1.stopHelpers()

        // DB MUST still reflect consistent old total (1100) — never half-written or zeroed!
        let midCrash = try builder.buildLocalUsage(scope: .codex, context: ctx, projectPathByKey: [:], isTodayPending: false).local
        expect(midCrash?.todayTokens == 1100,
               "Interrupted mid-rebuild must keep old consistent DB totals (1100), got \(String(describing: midCrash?.todayTokens))")

        // Fresh worker retries and finishes cleanly to exact 600 * 12 = 7200!
        let worker2 = WarehouseIngestWorker(store: store, detector: detector, customParser: { try WarehouseParseHelper.executeInProcess($0) })
        _ = try drainSource(worker: worker2, meta: meta, codexStateDB: nil, now: now)
        let after = try builder.buildLocalUsage(scope: .codex, context: ctx, projectPathByKey: [:], isTodayPending: false).local
        expect(after?.todayTokens == 7200,
               "Post-crash retry must converge cleanly to 7200 tokens, got \(String(describing: after?.todayTokens))")
    }

    // MARK: - 9. Real `--warehouse-parse-helper` IPC + Unterminated Tail Line (P0-1, P1-2)

    private static func testRealIPCHelperAndAwaitingNewlineNoSpin(
        root: URL,
        expect: (@autoclosure () -> Bool, String) -> Void
    ) throws {
        let now = Date(timeIntervalSince1970: 1_780_600_000)
        let nowSec = Int64(now.timeIntervalSince1970)
        let home = root.appendingPathComponent("ipc-home", isDirectory: true)
        let sessions = home.appendingPathComponent(".codex/sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)

        // File 1: JSONL with unterminated trailing line (no final `\n`)
        let liveFile = sessions.appendingPathComponent("live-streaming.jsonl")
        let fullText = makeCodexJSONL(events: [
            (ts: now.addingTimeInterval(-60), input: 1000, cached: 0, output: 100, reasoning: 0, model: "gpt-5.4"),
            (ts: now.addingTimeInterval(-30), input: 500, cached: 0, output: 50, reasoning: 0, model: "gpt-5.4")
        ])
        let withoutTrailingNewline = String(fullText.dropLast()) // remove trailing '\n'
        try withoutTrailingNewline.write(to: liveFile, atomically: true, encoding: .utf8)

        // File 2: real `.jsonl.zst` exercised through real child IPC process
        let zstFile = sessions.appendingPathComponent("ipc-zst.jsonl.zst")
        let zstContent = makeCodexJSONL(events: [
            (ts: now.addingTimeInterval(-120), input: 2000, cached: 400, output: 200, reasoning: 0, model: "gpt-5.4")
        ])
        try encodeZstdRawFrame(Data(zstContent.utf8)).write(to: zstFile)

        try createState5SQLite(
            at: home.appendingPathComponent(".codex/state_5.sqlite"),
            includeMsColumn: true,
            rows: [
                (id: "live-streaming", rolloutPath: liveFile.path, createdAt: nowSec - 120, updatedAt: nowSec - 30,
                 updatedAtMs: (nowSec - 30) * 1000, cwd: "/tmp/ipc", source: "cli", model: "gpt-5.4"),
                (id: "ipc-zst", rolloutPath: zstFile.path, createdAt: nowSec - 200, updatedAt: nowSec - 120,
                 updatedAtMs: (nowSec - 120) * 1000, cwd: "/tmp/ipc", source: "cli", model: "gpt-5.4"),
            ]
        )

        let ctx = makeContext(home: home, cache: root.appendingPathComponent("ipc-cache"), now: now)
        let t0 = ProcessInfo.processInfo.systemUptime
        // runBoundedSync uses REAL `--warehouse-parse-helper` child process (no customParser)!
        let res1 = try WarehouseScheduler.runBoundedSync(context: ctx, deadlineSeconds: 6, mode: .dailyReconcile)
        let elapsed = ProcessInfo.processInfo.systemUptime - t0
        expect(elapsed < 4.5, "Unterminated trailing JSONL must NOT spin-loop to deadline; took \(elapsed)s")
        // First event of live-streaming (1100) + ipc-zst (2200) = 3300 (trailing unterminated 550 awaits newline)
        expect(res1.codex?.todayTokens == 3300,
               "Real IPC + unterminated tail expected 3300 tokens, got \(String(describing: res1.codex?.todayTokens))")

        // Flush newline and re-run -> trailing 550 event cleanly committed to 3850!
        try fullText.write(to: liveFile, atomically: true, encoding: .utf8)
        let res2 = try WarehouseScheduler.runBoundedSync(context: ctx, deadlineSeconds: 6, mode: .hotTodayOnly)
        expect(res2.codex?.todayTokens == 3850,
               "After flushing newline, trailing event must commit to 3850, got \(String(describing: res2.codex?.todayTokens))")
    }

    // MARK: - 10. Claude Non-Ping-Pong, Displaced Peer Re-Enqueue, isTodayPending & ms-Only state_5 (P0-2, P0-3, P0-4, P1-6)

    private static func testClaudeNonPingPongReenqueueIsTodayPendingAndMsOnlyState5(
        root: URL,
        expect: (@autoclosure () -> Bool, String) -> Void
    ) throws {
        let now = Date(timeIntervalSince1970: 1_780_700_000)
        let home = root.appendingPathComponent("p0-claude-home", isDirectory: true)
        let projDir = home.appendingPathComponent(".claude/projects/p0-proj", isDirectory: true)
        try FileManager.default.createDirectory(at: projDir, withIntermediateDirectories: true)

        let tsISO = ISO8601DateFormatter().string(from: now.addingTimeInterval(-30))
        let sharedLine = """
        {"timestamp":"\(tsISO)","cwd":"/tmp/p0","requestId":"req-shared","message":{"id":"msg-shared","model":"claude-sonnet-4-6","usage":{"input_tokens":1000,"cache_read_input_tokens":0,"cache_creation_input_tokens":0,"output_tokens":200}}}
        """
        let subUnique = """
        {"timestamp":"\(tsISO)","cwd":"/tmp/p0","requestId":"req-sub","message":{"id":"msg-sub","model":"claude-sonnet-4-6","usage":{"input_tokens":400,"cache_read_input_tokens":0,"cache_creation_input_tokens":0,"output_tokens":100}}}
        """

        // Step A (P0-3): Ingest lower-rank z-subagent first -> wins both msg-shared (1200) and msg-sub (500) = 1700
        let subFile = projDir.appendingPathComponent("z-subagent.jsonl")
        try (sharedLine + "\n" + subUnique + "\n").write(to: subFile, atomically: true, encoding: .utf8)
        let ctx = makeContext(home: home, cache: root.appendingPathComponent("p0-claude-cache"), now: now)
        let sync1 = try WarehouseScheduler.runBoundedSync(context: ctx, deadlineSeconds: 6, mode: .dailyReconcile)
        expect(sync1.claude?.todayTokens == 1700, "Initial subagent-only Claude total expected 1700, got \(String(describing: sync1.claude?.todayTokens))")

        // Now higher-rank a-main arrives with msg-shared -> MUST preempt & immediately re-enqueue z-subagent so total stays 1700 (not 2900!)
        let mainFile = projDir.appendingPathComponent("a-main.jsonl")
        try (sharedLine + "\n").write(to: mainFile, atomically: true, encoding: .utf8)
        let sync2 = try WarehouseScheduler.runBoundedSync(context: ctx, deadlineSeconds: 6, mode: .dailyReconcile)
        expect(sync2.claude?.todayTokens == 1700,
               "After a-main preempts z-subagent, displaced peer must auto-rebuild in same sync so total stays 1700 (no double count), got \(String(describing: sync2.claude?.todayTokens))")
        expect(sync2.claude?.detailedUsage?.tokenEventCount == 2,
               "Claude deduplicated tokenEventCount expected 2, got \(String(describing: sync2.claude?.detailedUsage?.tokenEventCount))")

        // Step B (P0-2): Rebuilding winner a-main while keeping msg-shared MUST NOT mark z-subagent needs_rebuild (zero ping-pong!)
        let store = try WarehouseStore(directory: WarehouseStore.warehouseDirectory(context: ctx))
        let detector = WarehouseChangeDetector()
        let worker = WarehouseIngestWorker(store: store, detector: detector, customParser: { try WarehouseParseHelper.executeInProcess($0) })
        let allDigests = try store.allCursorDigests()
        let mainDigest = allDigests.values.first { $0.logicalID.hasSuffix("a-main.jsonl") }!
        let subDigest = allDigests.values.first { $0.logicalID.hasSuffix("z-subagent.jsonl") }!
        try store.transaction {
            try store.execute("UPDATE source_cursor SET needs_rebuild = 1, status = 'pending' WHERE source_pk = ?", [.integer(mainDigest.sourcePK)])
        }
        let detMain = try detector.detect(context: ctx, previous: WarehouseStatFingerprint(), knownCursors: try store.allCursorDigests(), mode: .dailyReconcile)
        let mainMeta = (detMain.hotSources + detMain.backfillSources).first { $0.logicalID == mainDigest.logicalID }!
        let stepRes = try worker.processOneBatch(meta: mainMeta, codexStateDB: nil, now: now)
        let subCurAfter = try store.loadCursor(sourcePK: subDigest.sourcePK)
        expect(stepRes.invalidatedSourcePKs.isEmpty && subCurAfter?.needsRebuild == false,
               "Rebuilding Claude winner with unchanged ownership must NOT ping-pong peer into needs_rebuild")

        // Step C (P0-4): ~/.claude.json with skillUsage + isTodayPending == true + missing source must preserve flags!
        try #"{"skillUsage":{"demo-skill":{"loadCount":3}}}"#.write(to: home.appendingPathComponent(".claude.json"), atomically: true, encoding: .utf8)
        try store.transaction {
            try store.execute("UPDATE source_cursor SET status = 'missing_preserved' WHERE source_pk = ?", [.integer(subDigest.sourcePK)])
        }
        let builder = WarehouseViewBuilder(store: store)
        let pendingClaude = try builder.buildLocalUsage(scope: .claudeCode, context: ctx, projectPathByKey: [:], isTodayPending: true).local
        expect(pendingClaude?.isTodayPending == true && (pendingClaude?.historyMissingSources ?? 0) >= 1,
               "mergeClaudeLocalUsage with ~/.claude.json skillUsage must preserve isTodayPending=true and historyMissingSources>=1")
        let pendingRT = RuntimeUsageSnapshot(
            scope: .claudeCode,
            snapshot: UsageSnapshot(
                refreshedAt: now, account: nil, limitId: nil, limitName: nil, quotaReadSucceeded: false,
                fiveHourQuota: nil, sevenDayQuota: nil, monthlyQuota: nil, credits: nil,
                cloudLifetimeTokens: nil, local: pendingClaude, taskBoard: nil, messages: []
            ),
            status: .localOnly, quotaSourceLabel: "", usageSourceLabel: ""
        )
        expect(pendingRT.todayTokens == nil, "Claude cross-day RuntimeUsageSnapshot.todayTokens must be nil when isTodayPending=true")

        // Step D (P1-6): state_5.sqlite with ONLY `updated_at_ms` (no `updated_at`) + `thread_source = 'subagent'`
        let msHome = root.appendingPathComponent("ms-only-home", isDirectory: true)
        let msSessions = msHome.appendingPathComponent(".codex/sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: msSessions, withIntermediateDirectories: true)
        let msFile = msSessions.appendingPathComponent("sub-thread.jsonl")
        try makeCodexJSONLWithTurns(sessionID: "sub-thread", forkedFrom: nil, events: [
            (ts: now, input: 1000, cached: 0, output: 100, reasoning: 0, model: "gpt-5.4")
        ]).write(to: msFile, atomically: true, encoding: .utf8)
        let msDB = msHome.appendingPathComponent(".codex/state_5.sqlite")
        var rawDB: OpaquePointer?
        guard sqlite3_open_v2(msDB.path, &rawDB, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, let rawDB else {
            throw UsageIndexError.databaseFailure
        }
        defer { sqlite3_close_v2(rawDB) }
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        let ddl = """
            CREATE TABLE threads (
                id TEXT PRIMARY KEY, rollout_path TEXT NOT NULL,
                created_at_ms INTEGER NOT NULL, updated_at_ms INTEGER NOT NULL,
                thread_source TEXT NOT NULL, cwd TEXT NOT NULL, title TEXT NOT NULL DEFAULT '', model TEXT
            );
            INSERT INTO threads VALUES ('sub-thread', '\(msFile.path)', \(nowMs - 60_000), \(nowMs), 'subagent', '/tmp/ms', '', 'gpt-5.4');
            """
        guard sqlite3_exec(rawDB, ddl, nil, nil, nil) == SQLITE_OK else { throw UsageIndexError.databaseFailure }
        let msCtx = makeContext(home: msHome, cache: root.appendingPathComponent("ms-only-cache"), now: now)
        let msSync = try WarehouseScheduler.runBoundedSync(context: msCtx, deadlineSeconds: 6, mode: .dailyReconcile)
        expect(msSync.codex?.todayTokens == 1100 && msSync.leadership?.defaultReport != nil,
               "ms-only state_5.sqlite with thread_source='subagent' must parse cleanly and produce leadership report")

        // Verify unchanged `.jsonl` produces 0 candidates in dailyReconcile (P1-6)
        let msStore = try WarehouseStore(directory: WarehouseStore.warehouseDirectory(context: msCtx))
        let msDetAgain = try detector.detect(context: msCtx, previous: WarehouseStatFingerprint(), knownCursors: try msStore.allCursorDigests(), mode: .dailyReconcile)
        expect(msDetAgain.hotSources.isEmpty && msDetAgain.backfillSources.isEmpty,
               "Unchanged .jsonl must produce 0 candidates in dailyReconcile (0 bytes re-read)")
    }

    // MARK: - 11. `other-models` Aggregate Guard & Cross-Dateline Timezone 0-Write (P1-3, P1-5)

    private static func testOtherModelsAggregateNoLeakAndCrossDatelineTimezoneZeroWrite(
        root: URL,
        expect: (@autoclosure () -> Bool, String) -> Void
    ) throws {
        // P1-5: 15 catalog models -> CompactTrendRecord -> restore -> ModelUsageAreaSeriesBuilder
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        comps.year = 2026; comps.month = 6; comps.day = 15; comps.hour = 2; comps.minute = 30
        let now = comps.date!
        let stats = StatisticsContext(preference: StatisticsTimeZonePreference(selection: .fixed, fixedIdentifier: "Asia/Shanghai"), now: now)
        let dk = stats.dayKey(for: now)
        var days: [String: PricedTokenUsage] = [:]
        var modelDays: [String: [String: PricedTokenUsage]] = [:]
        var modelNames: [String: String] = [:]
        // Use real catalog model names + aliases so usesReferencePricing == false
        let catalogModels = ["gpt-5.4", "gpt-5.3", "gpt-5.2", "gpt-5.1", "gpt-5", "gpt-5-mini", "gpt-5-nano", "o3", "o4-mini", "gpt-4.1", "gpt-4o"]
        for (i, m) in catalogModels.enumerated() {
            let tok = TokenBreakdown(inputTokens: Int64((20 - i) * 1000), cachedInputTokens: 0, outputTokens: 100, reasoningOutputTokens: 0, totalTokens: Int64((20 - i) * 1000 + 100))
            let priced = PricedTokenUsage(tokens: tok, estimatedCostUSD: 0.05, usesReferencePricing: false)
            var agg = days[dk] ?? .zero
            agg.add(tokens: tok, costUSD: 0.05, usesReferencePricing: false)
            days[dk] = agg
            modelDays[m] = [dk: priced]
            modelNames[m] = m
        }
        let trend = CodexUsageReader().archivedTrend(days: days, statistics: stats, models: modelDays, names: modelNames)
        let compact = CompactTrendRecord.encode(from: trend, anchorNow: now, statistics: stats, maxDays: 191)
        let restored = compact.restoreUsageTrend(preference: stats.preference, isSameDay: true, liveStatistics: stats)
        let series = ModelUsageAreaSeriesBuilder.build(from: restored)
        expect(!series.contains { $0.model == ModelUsageAreaSeriesBuilder.otherModelID },
               "No rendered series may expose raw internal key 'other-models' as model name")
        let aggSeries = series.first { $0.isAggregate }
        expect(aggSeries != nil && aggSeries?.model == nil && aggSeries?.usesReferencePricing == false,
               "Aggregate other-models series must have isAggregate=true, model=nil, usesReferencePricing=false")

        // P1-3 (AC-07): WarehouseScheduler cross-dateline timezone switch must execute 0 SQLite writes!
        let home = root.appendingPathComponent("sched-tz-home", isDirectory: true)
        let sessions = home.appendingPathComponent(".codex/sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let file = sessions.appendingPathComponent("tz-test.jsonl")
        try makeCodexJSONL(events: [
            (ts: now, input: 1000, cached: 0, output: 200, reasoning: 0, model: "gpt-5.4")
        ]).write(to: file, atomically: true, encoding: .utf8)
        let nowSec = Int64(now.timeIntervalSince1970)
        try createState5SQLite(
            at: home.appendingPathComponent(".codex/state_5.sqlite"),
            includeMsColumn: true,
            rows: [(id: "tz-test", rolloutPath: file.path, createdAt: nowSec - 60, updatedAt: nowSec,
                    updatedAtMs: nowSec * 1000, cwd: "/tmp/tz", source: "cli", model: "gpt-5.4")]
        )
        let cache = root.appendingPathComponent("sched-tz-cache", isDirectory: true)
        let ctxSH = makeContext(home: home, cache: cache, now: now, zone: "Asia/Shanghai")
        let ctxLA = makeContext(home: home, cache: cache, now: now, zone: "America/Los_Angeles")
        expect(ctxSH.statistics.dayKey(for: now) != ctxLA.statistics.dayKey(for: now),
               "Test setup sanity: Shanghai and Los Angeles must sit on opposite sides of midnight")

        let scheduler = WarehouseScheduler()
        let firstReady = DispatchSemaphore(value: 0)
        var gotFirst = false
        scheduler.subscribe(context: ctxSH) { pub in
            if pub.scope == .codex && !pub.isTodayPending && pub.local?.lifetimeTokens == 1200 && !gotFirst {
                gotFirst = true
                firstReady.signal()
            }
        }
        expect(firstReady.wait(timeout: .now() + 8) == .success, "Scheduler must converge initial Shanghai context")

        // Check SQLite data_version via read-only connection before & after cross-dateline TZ switch
        let dbPath = WarehouseStore.warehouseDirectory(context: ctxSH).appendingPathComponent("mart.sqlite").path
        func readDataVersion() -> Int64 {
            var db: OpaquePointer?
            guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else { return -1 }
            defer { sqlite3_close_v2(db) }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "PRAGMA data_version", -1, &stmt, nil) == SQLITE_OK, let stmt else { return -1 }
            defer { sqlite3_finalize(stmt) }
            return sqlite3_step(stmt) == SQLITE_ROW ? sqlite3_column_int64(stmt, 0) : -1
        }
        let mtimeBefore = (try? FileManager.default.attributesOfItem(atPath: dbPath + "-wal")[.modificationDate] as? Date)
        let tzDone = DispatchSemaphore(value: 0)
        var gotLA = false
        let tSwitch0 = ProcessInfo.processInfo.systemUptime
        scheduler.subscribe(context: ctxLA) { pub in
            if pub.scope == .codex && !gotLA {
                gotLA = true
                tzDone.signal()
            }
        }
        expect(tzDone.wait(timeout: .now() + 2) == .success, "Cross-dateline timezone switch must republish promptly")
        let switchMs = (ProcessInfo.processInfo.systemUptime - tSwitch0) * 1000
        let mtimeAfter = (try? FileManager.default.attributesOfItem(atPath: dbPath + "-wal")[.modificationDate] as? Date)
        expect(switchMs < 500 && mtimeBefore == mtimeAfter,
               "Cross-dateline timezone switch must execute 0 SQLite writes and complete fast (ms=\(switchMs))")
        let stopped = DispatchSemaphore(value: 0)
        scheduler.stop { stopped.signal() }
        _ = stopped.wait(timeout: .now() + 3)
        _ = readDataVersion()
    }

    // MARK: - Helpers

    private static func makeContext(home: URL, cache: URL, now: Date, zone: String = "Asia/Shanghai") -> RuntimeLoadContext {
        RuntimeLoadContext(
            now: now,
            homeDirectory: home,
            cacheDirectory: cache,
            statistics: StatisticsContext(
                preference: StatisticsTimeZonePreference(selection: .fixed, fixedIdentifier: zone),
                now: now
            )
        )
    }

    @discardableResult
    private static func drainSource(
        worker: WarehouseIngestWorker,
        meta: DiscoveredSourceMeta,
        codexStateDB: URL?,
        now: Date
    ) throws -> Int {
        var batches = 0
        for _ in 0..<200 {
            batches += 1
            let res = try worker.processOneBatch(meta: meta, codexStateDB: codexStateDB, now: now)
            if res.completedSource { break }
        }
        return batches
    }

    private static func createState5SQLite(
        at url: URL,
        includeMsColumn: Bool,
        rows: [(id: String, rolloutPath: String, createdAt: Int64, updatedAt: Int64, updatedAtMs: Int64?, cwd: String, source: String, model: String)]
    ) throws {
        try? FileManager.default.removeItem(at: url)
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, let db else {
            throw UsageIndexError.databaseFailure
        }
        defer { sqlite3_close_v2(db) }
        let ddl = includeMsColumn ? """
            CREATE TABLE threads (
                id TEXT PRIMARY KEY,
                rollout_path TEXT NOT NULL,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                updated_at_ms INTEGER,
                source TEXT NOT NULL,
                model_provider TEXT NOT NULL,
                cwd TEXT NOT NULL,
                title TEXT NOT NULL DEFAULT '',
                tokens_used INTEGER NOT NULL DEFAULT 0,
                archived INTEGER NOT NULL DEFAULT 0,
                model TEXT
            );
            CREATE INDEX idx_threads_updated_at ON threads(updated_at);
            """ : """
            CREATE TABLE threads (
                id TEXT PRIMARY KEY,
                rollout_path TEXT NOT NULL,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                source TEXT NOT NULL,
                model_provider TEXT NOT NULL,
                cwd TEXT NOT NULL,
                title TEXT NOT NULL DEFAULT '',
                tokens_used INTEGER NOT NULL DEFAULT 0,
                archived INTEGER NOT NULL DEFAULT 0,
                model TEXT
            );
            CREATE INDEX idx_threads_updated_at ON threads(updated_at);
            """
        guard sqlite3_exec(db, ddl, nil, nil, nil) == SQLITE_OK else { throw UsageIndexError.databaseFailure }

        let sql = includeMsColumn
            ? "INSERT INTO threads(id, rollout_path, created_at, updated_at, updated_at_ms, source, model_provider, cwd, model) VALUES (?,?,?,?,?,?,?,?,?)"
            : "INSERT INTO threads(id, rollout_path, created_at, updated_at, source, model_provider, cwd, model) VALUES (?,?,?,?,?,?,?,?)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw UsageIndexError.databaseFailure }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for r in rows {
            sqlite3_reset(stmt)
            sqlite3_bind_text(stmt, 1, r.id, -1, transient)
            sqlite3_bind_text(stmt, 2, r.rolloutPath, -1, transient)
            sqlite3_bind_int64(stmt, 3, r.createdAt)
            sqlite3_bind_int64(stmt, 4, r.updatedAt)
            if includeMsColumn {
                if let ms = r.updatedAtMs { sqlite3_bind_int64(stmt, 5, ms) } else { sqlite3_bind_null(stmt, 5) }
                sqlite3_bind_text(stmt, 6, r.source, -1, transient)
                sqlite3_bind_text(stmt, 7, "openai", -1, transient)
                sqlite3_bind_text(stmt, 8, r.cwd, -1, transient)
                sqlite3_bind_text(stmt, 9, r.model, -1, transient)
            } else {
                sqlite3_bind_text(stmt, 5, r.source, -1, transient)
                sqlite3_bind_text(stmt, 6, "openai", -1, transient)
                sqlite3_bind_text(stmt, 7, r.cwd, -1, transient)
                sqlite3_bind_text(stmt, 8, r.model, -1, transient)
            }
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw UsageIndexError.databaseFailure }
        }
    }

    private static func makeCodexJSONL(
        events: [(ts: Date, input: Int64, cached: Int64, output: Int64, reasoning: Int64, model: String)]
    ) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var lines: [String] = []
        var cumInput: Int64 = 0
        var cumCached: Int64 = 0
        var cumOutput: Int64 = 0
        var cumReasoning: Int64 = 0
        for ev in events {
            let tsStr = iso.string(from: ev.ts)
            lines.append(#"{"timestamp":"\#(tsStr)","type":"turn_context","payload":{"model":"\#(ev.model)","effort":"medium"}}"#)
            cumInput += ev.input
            cumCached += ev.cached
            cumOutput += ev.output
            cumReasoning += ev.reasoning
            let tot = ev.input + ev.output
            let cumTot = cumInput + cumOutput
            lines.append("""
            {"timestamp":"\(tsStr)","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":\(ev.input),"cached_input_tokens":\(ev.cached),"output_tokens":\(ev.output),"reasoning_output_tokens":\(ev.reasoning),"total_tokens":\(tot)},"total_token_usage":{"input_tokens":\(cumInput),"cached_input_tokens":\(cumCached),"output_tokens":\(cumOutput),"reasoning_output_tokens":\(cumReasoning),"total_tokens":\(cumTot)}}}}
            """)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func makeCodexJSONLWithTurns(
        sessionID: String,
        forkedFrom: String?,
        events: [(ts: Date, input: Int64, cached: Int64, output: Int64, reasoning: Int64, model: String)]
    ) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var lines: [String] = []
        let firstTs = iso.string(from: events.first?.ts ?? Date())
        if let forkedFrom {
            lines.append(#"{"timestamp":"\#(firstTs)","type":"session_meta","payload":{"id":"\#(sessionID)","forked_from_id":"\#(forkedFrom)","cwd":"/tmp/p"}}"#)
        } else {
            lines.append(#"{"timestamp":"\#(firstTs)","type":"session_meta","payload":{"id":"\#(sessionID)","cwd":"/tmp/p"}}"#)
        }
        var cumInput: Int64 = 0
        var cumCached: Int64 = 0
        var cumOutput: Int64 = 0
        var cumReasoning: Int64 = 0
        for (idx, ev) in events.enumerated() {
            let startDate = ev.ts.addingTimeInterval(-2.0)
            let midDate = ev.ts.addingTimeInterval(-0.5)
            let tStart = iso.string(from: startDate)
            let tMid = iso.string(from: midDate)
            let tEnd = iso.string(from: ev.ts)
            lines.append(#"{"timestamp":"\#(tStart)","type":"turn_context","payload":{"model":"\#(ev.model)","effort":"medium","turn_id":"turn-\#(idx)"}}"#)
            lines.append(#"{"timestamp":"\#(tStart)","type":"event_msg","payload":{"type":"task_started","turn_id":"turn-\#(idx)","started_at":\#(startDate.timeIntervalSince1970)}}"#)
            lines.append(#"{"timestamp":"\#(tMid)","type":"event_msg","payload":{"type":"agent_message","message":"ok"}}"#)
            cumInput += ev.input
            cumCached += ev.cached
            cumOutput += ev.output
            cumReasoning += ev.reasoning
            let tot = ev.input + ev.output
            let cumTot = cumInput + cumOutput
            lines.append("""
            {"timestamp":"\(tMid)","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":\(ev.input),"cached_input_tokens":\(ev.cached),"output_tokens":\(ev.output),"reasoning_output_tokens":\(ev.reasoning),"total_tokens":\(tot)},"total_token_usage":{"input_tokens":\(cumInput),"cached_input_tokens":\(cumCached),"output_tokens":\(cumOutput),"reasoning_output_tokens":\(cumReasoning),"total_tokens":\(cumTot)}}}}
            """)
            lines.append(#"{"timestamp":"\#(tEnd)","type":"event_msg","payload":{"type":"task_complete","turn_id":"turn-\#(idx)","completed_at":\#(ev.ts.timeIntervalSince1970),"duration_ms":2000}}"#)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Pure-Swift RFC 8878 Zstandard raw-block frame encoder (zero external CLI dependency,
    /// exercises `Sources/ThirdParty/zstd/decoder.c` end-to-end).
    private static func encodeZstdRawFrame(_ payload: Data) -> Data {
        var out = Data([0x28, 0xB5, 0x2F, 0xFD, 0x00, 0x60]) // magic + FHD(0) + 64 KiB window
        let bytes = [UInt8](payload)
        let chunkLimit = 65_536
        if bytes.isEmpty {
            // Single empty last raw block
            out.append(contentsOf: [0x01, 0x00, 0x00])
            return out
        }
        var offset = 0
        while offset < bytes.count {
            let len = min(chunkLimit, bytes.count - offset)
            let isLast: UInt32 = (offset + len >= bytes.count) ? 1 : 0
            let header: UInt32 = isLast | (UInt32(len) << 3) // block_type = 0 (Raw_Block)
            out.append(UInt8(header & 0xFF))
            out.append(UInt8((header >> 8) & 0xFF))
            out.append(UInt8((header >> 16) & 0xFF))
            out.append(contentsOf: bytes[offset..<(offset + len)])
            offset += len
        }
        return out
    }

    // MARK: - 12. External SSD Symlinked Sessions (Codex + Claude) & Symlink Cycle Guard

    private static func testExternalSSDSymlinkedSessionsAndCycleGuard(
        root: URL,
        expect: (@autoclosure () -> Bool, String) -> Void
    ) throws {
        let fm = FileManager.default
        let now = Date()
        let nowSec = Int64(now.timeIntervalSince1970)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        let home = root.appendingPathComponent("ssd-home", isDirectory: true)
        let ssd = root.appendingPathComponent("external-ssd", isDirectory: true)
        try fm.createDirectory(at: home.appendingPathComponent(".codex", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appendingPathComponent(".claude", isDirectory: true), withIntermediateDirectories: true)

        // Codex: symlinked sessions dir + symlinked rollout file + symlinked state_5.sqlite on external SSD
        let ssdCodexDir = ssd.appendingPathComponent("codex-data", isDirectory: true)
        let ssdCodexSessions = ssdCodexDir.appendingPathComponent("sessions", isDirectory: true)
        let ssdCodexRawFiles = ssdCodexDir.appendingPathComponent("raw-files", isDirectory: true)
        try fm.createDirectory(at: ssdCodexSessions, withIntermediateDirectories: true)
        try fm.createDirectory(at: ssdCodexRawFiles, withIntermediateDirectories: true)

        let realCodexRollout = ssdCodexRawFiles.appendingPathComponent("rollout-ssd-target.jsonl")
        try makeCodexJSONL(events: [
            (ts: now, input: 1200, cached: 200, output: 300, reasoning: 50, model: "gpt-5.4")
        ]).write(to: realCodexRollout, atomically: true, encoding: .utf8)
        let linkedCodexRolloutInSSD = ssdCodexSessions.appendingPathComponent("rollout-ssd-link.jsonl")
        try fm.createSymbolicLink(at: linkedCodexRolloutInSSD, withDestinationURL: realCodexRollout)
        try fm.createSymbolicLink(
            at: home.appendingPathComponent(".codex/sessions", isDirectory: true),
            withDestinationURL: ssdCodexSessions
        )

        let ssdState5 = ssdCodexDir.appendingPathComponent("state_5.sqlite")
        let homeRolloutPath = home.appendingPathComponent(".codex/sessions/rollout-ssd-link.jsonl").path
        try createState5SQLite(
            at: ssdState5,
            includeMsColumn: true,
            rows: [
                (id: "codex-ssd-1", rolloutPath: homeRolloutPath, createdAt: nowSec - 60, updatedAt: nowSec,
                 updatedAtMs: nowSec * 1000, cwd: "/Volumes/SSD/workspace/codex-proj", source: "cli", model: "gpt-5.4")
            ]
        )
        try fm.createSymbolicLink(
            at: home.appendingPathComponent(".codex/state_5.sqlite"),
            withDestinationURL: ssdState5
        )

        // Claude: symlinked ~/.claude/projects -> SSD + nested symlinked project dir + file symlink + cycle symlink!
        let ssdClaudeProjects = ssd.appendingPathComponent("claude-projects", isDirectory: true)
        let ssdClaudeExtraProj = ssd.appendingPathComponent("claude-extra-proj", isDirectory: true)
        let ssdClaudeRawFile = ssd.appendingPathComponent("claude-raw.jsonl")
        try fm.createDirectory(at: ssdClaudeProjects.appendingPathComponent("proj-direct", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: ssdClaudeExtraProj, withIntermediateDirectories: true)
        try fm.createSymbolicLink(
            at: home.appendingPathComponent(".claude/projects", isDirectory: true),
            withDestinationURL: ssdClaudeProjects
        )
        try fm.createSymbolicLink(
            at: ssdClaudeProjects.appendingPathComponent("proj-linked", isDirectory: true),
            withDestinationURL: ssdClaudeExtraProj
        )
        // Deliberate directory symlink cycle to verify (st_dev, st_ino) cycle guard never loops!
        try fm.createSymbolicLink(
            at: ssdClaudeExtraProj.appendingPathComponent("cycle-back", isDirectory: true),
            withDestinationURL: ssdClaudeProjects
        )
        // Dangling symlink must be ignored cleanly
        try fm.createSymbolicLink(
            at: ssdClaudeExtraProj.appendingPathComponent("dangling.jsonl"),
            withDestinationURL: ssd.appendingPathComponent("does-not-exist.jsonl")
        )

        let tsStr = iso.string(from: now)
        let claudeLine1 = """
        {"type":"assistant","timestamp":"\(tsStr)","cwd":"/Volumes/SSD/workspace/claude-a","message":{"id":"msg_ssd_1","model":"claude-sonnet-4-6","usage":{"input_tokens":500,"cache_read_input_tokens":100,"cache_creation_input_tokens":0,"output_tokens":200}}}
        """
        let claudeLine2 = """
        {"type":"assistant","timestamp":"\(tsStr)","cwd":"/Volumes/SSD/workspace/claude-b","message":{"id":"msg_ssd_2","model":"claude-sonnet-4-6","usage":{"input_tokens":700,"cache_read_input_tokens":0,"cache_creation_input_tokens":0,"output_tokens":300}}}
        """
        try (claudeLine1 + "\n").write(
            to: ssdClaudeProjects.appendingPathComponent("proj-direct/session-a.jsonl"),
            atomically: true,
            encoding: .utf8
        )
        try (claudeLine2 + "\n").write(to: ssdClaudeRawFile, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(
            at: ssdClaudeExtraProj.appendingPathComponent("session-b-link.jsonl"),
            withDestinationURL: ssdClaudeRawFile
        )

        let ctx = makeContext(home: home, cache: root.appendingPathComponent("cache-ssd"), now: now)
        let synced = try WarehouseScheduler.runBoundedSync(context: ctx, deadlineSeconds: 8, mode: .dailyReconcile)
        expect(
            synced.codex?.lifetimeTokens == 1500,
            "Codex symlinked SSD state_5 + sessions + rollout file should yield 1500 tokens (got \(synced.codex?.lifetimeTokens ?? -1))"
        )
        expect(
            synced.claude?.lifetimeTokens == 1800,
            "Claude symlinked SSD projects + nested dir + file symlink (with cycle guard) should yield 1800 tokens (got \(synced.claude?.lifetimeTokens ?? -1))"
        )

        // Quiet re-detect check: symlinked targets must NOT trigger spurious reparse via lstat mismatch
        let store = try WarehouseStore(directory: WarehouseStore.warehouseDirectory(context: ctx))
        let detector = WarehouseChangeDetector()
        let known = try store.allCursorDigests()
        let firstDet = try detector.detect(context: ctx, previous: WarehouseStatFingerprint(), knownCursors: known, mode: .diffIfStatChanged)
        let secondDet = try detector.detect(context: ctx, previous: firstDet.newFingerprint, knownCursors: known, mode: .diffIfStatChanged)
        expect(
            secondDet.hotSources.isEmpty && secondDet.backfillSources.isEmpty && !secondDet.changed,
            "Unchanged symlinked SSD sources must stay quiet on subsequent diffIfStatChanged tick"
        )
    }

    // MARK: - 13. Corrupt Backoff Expiry & source_access_version Auto-Recovery

    private static func testCorruptBackoffExpiryAndSourceAccessUpgradeRecovery(
        root: URL,
        expect: (@autoclosure () -> Bool, String) -> Void
    ) throws {
        let fm = FileManager.default
        let home = root.appendingPathComponent("home-backoff", isDirectory: true)
        let cache = root.appendingPathComponent("cache-backoff", isDirectory: true)
        let logsDir = home.appendingPathComponent(".gemini/antigravity/brain/conv-recover/.system_generated/logs", isDirectory: true)
        try fm.createDirectory(at: logsDir, withIntermediateDirectories: true)

        let baseNow = Date()
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let t1 = iso.string(from: baseNow.addingTimeInterval(-3600))
        let transcriptURL = logsDir.appendingPathComponent("transcript.jsonl")
        let validLine = "{\"type\":\"PLANNER_RESPONSE\",\"created_at\":\"\(t1)\",\"model\":\"gemini-4-neon-high\",\"input_tokens\":800,\"cache_read_tokens\":200,\"output_tokens\":100}\n"
        try Data(validLine.utf8).write(to: transcriptURL)

        let ctx = makeContext(home: home, cache: cache, now: baseNow)
        let initial = try WarehouseScheduler.runBoundedSync(context: ctx, deadlineSeconds: 8, mode: .dailyReconcile)
        expect(initial.antigravity?.lifetimeTokens == 1100, "Initial Antigravity sync must ingest 1100 tokens")

        let warehouseDir = WarehouseStore.warehouseDirectory(context: ctx)
        let detector = WarehouseChangeDetector()

        // 13a. Simulate a stuck corrupt_backoff cursor from a prior transient EPERM/ELOOP failure
        let futureRetryMs = Int64(baseNow.timeIntervalSince1970 * 1000) + 60_000
        do {
            let store = try WarehouseStore(directory: warehouseDir)
            try store.transaction {
                try store.execute(
                    """
                    UPDATE source_cursor
                    SET status = 'corrupt_backoff', fail_count = 2, retry_after_ms = ?, needs_rebuild = 0
                    WHERE runtime = 'antigravity' AND logical_id = 'conv-recover'
                    """,
                    [.integer(futureRetryMs)]
                )
            }
            let known = try store.allCursorDigests()
            let baseDet = try detector.detect(context: ctx, previous: WarehouseStatFingerprint(), knownCursors: known, mode: .diffIfStatChanged)
            // Before retry_after_ms expires, unchanged source must NOT be re-queued on diffIfStatChanged
            let stillBackedOff = try detector.detect(context: ctx, previous: baseDet.newFingerprint, knownCursors: known, mode: .diffIfStatChanged)
            expect(
                stillBackedOff.hotSources.isEmpty && stillBackedOff.backfillSources.isEmpty,
                "Active corrupt_backoff before retry_after_ms must wait until expiry"
            )

            // After retry_after_ms expires, diffIfStatChanged MUST re-queue even when file stamp is unchanged
            let expiredCtx = makeContext(home: home, cache: cache, now: baseNow.addingTimeInterval(120))
            let afterExpiry = try detector.detect(context: expiredCtx, previous: baseDet.newFingerprint, knownCursors: known, mode: .diffIfStatChanged)
            let requeued = (afterExpiry.hotSources + afterExpiry.backfillSources).contains {
                $0.runtime == "antigravity" && $0.logicalID == "conv-recover"
            }
            expect(requeued, "Expired corrupt_backoff cursor must be re-queued automatically on diffIfStatChanged")

            // 13b. Simulate upgrade from older source_access_version (v5 -> v6)
            try store.transaction {
                try store.setMeta("source_access_version", value: "5")
                try store.setMeta("last_reconcile_day", value: ctx.statistics.dayKey(for: baseNow))
            }
        }

        // Re-opening WarehouseStore must auto-reset corrupt_backoff -> pending and clear last_reconcile_day
        let upgradedStore = try WarehouseStore(directory: warehouseDir)
        let upgradedCursor = try upgradedStore.loadCursor(runtime: "antigravity", logicalID: "conv-recover")
        expect(upgradedCursor?.status == "pending", "source_access_version upgrade must reset corrupt_backoff to pending")
        expect(upgradedCursor?.failCount == 0 && upgradedCursor?.retryAfterMs == 0, "source_access_version upgrade must clear fail_count and retry_after_ms")
        let upgradedReconcileDay = try upgradedStore.meta("last_reconcile_day")
        let upgradedAccessVersion = try upgradedStore.meta("source_access_version")
        expect(upgradedReconcileDay == nil, "source_access_version upgrade must clear last_reconcile_day")
        expect(upgradedAccessVersion == String(UsageSourceAccess.readerVersion),
               "source_access_version meta must be updated to current readerVersion")
    }

    // MARK: - 14. Background Backfill Convergence & Multi-Runtime Interleaving

    private static func testBackgroundBackfillConvergenceAndRuntimeInterleaving(
        root: URL,
        expect: (@autoclosure () -> Bool, String) -> Void
    ) throws {
        // 14a. interleaveBackfillByRuntime must prevent hundreds of newer Codex sessions from starving Antigravity
        var mixed: [DiscoveredSourceMeta] = []
        for i in 0..<60 {
            mixed.append(DiscoveredSourceMeta(
                runtime: "codex", logicalID: "codex-\(i)", rawLocator: "/tmp/c-\(i)", locatorRank: "c-\(i)",
                threadModel: "gpt-5.4", projectPath: "/proj", projectKey: "k", projectName: "proj",
                sourceKind: "main", automationID: nil, createdAtMs: 0, updatedAtMs: 10_000_000 - Int64(i) * 1000
            ))
        }
        for i in 0..<5 {
            mixed.append(DiscoveredSourceMeta(
                runtime: "claude-code", logicalID: "claude-\(i)", rawLocator: "/tmp/cl-\(i)", locatorRank: "cl-\(i)",
                threadModel: nil, projectPath: "/proj", projectKey: "k", projectName: "proj",
                sourceKind: "main", automationID: nil, createdAtMs: 0, updatedAtMs: 5_000_000 - Int64(i) * 1000
            ))
        }
        for i in 0..<5 {
            mixed.append(DiscoveredSourceMeta(
                runtime: "antigravity", logicalID: "agy-\(i)", rawLocator: "/tmp/ag-\(i)", locatorRank: "ag-\(i)",
                threadModel: nil, projectPath: "/proj", projectKey: "k", projectName: "proj",
                sourceKind: "main", automationID: nil, createdAtMs: 0, updatedAtMs: 1_000_000 - Int64(i) * 1000
            ))
        }
        let interleaved = WarehouseChangeDetector.interleaveBackfillByRuntime(mixed, seedPerRuntime: 10)
        expect(interleaved.count == mixed.count, "Interleaving must preserve exact source count")
        let firstSix = interleaved.prefix(6).map(\.runtime)
        expect(firstSix == ["codex", "claude-code", "antigravity", "codex", "claude-code", "antigravity"],
               "Seed wave must round-robin across codex, claude-code, and antigravity (got \(firstSix))")

        // 14b. WarehouseScheduler MUST still converge historical backfill even when window is hidden/unfocused
        let fm = FileManager.default
        let home = root.appendingPathComponent("home-bg-backfill", isDirectory: true)
        let cache = root.appendingPathComponent("cache-bg-backfill", isDirectory: true)
        let now = Date()
        let twoDaysAgo = now.addingTimeInterval(-2 * 86_400)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let oldTS = iso.string(from: twoDaysAgo)

        for i in 0..<6 {
            let logs = home.appendingPathComponent(".gemini/antigravity/brain/old-conv-\(i)/.system_generated/logs", isDirectory: true)
            try fm.createDirectory(at: logs, withIntermediateDirectories: true)
            let url = logs.appendingPathComponent("transcript.jsonl")
            let line = "{\"type\":\"PLANNER_RESPONSE\",\"created_at\":\"\(oldTS)\",\"model\":\"gemini-4-neon-high\",\"input_tokens\":200,\"cache_read_tokens\":50,\"output_tokens\":50}\n"
            try Data(line.utf8).write(to: url)
            try fm.setAttributes([.modificationDate: twoDaysAgo], ofItemAtPath: url.path)
        }

        let ctx = makeContext(home: home, cache: cache, now: now)
        let scheduler = WarehouseScheduler()
        let done = DispatchSemaphore(value: 0)
        var convergedTokens: Int64 = 0
        var signaled = false

        // Simulate unfocused/hidden window immediately at startup
        scheduler.subscribeBatch(context: ctx, visibleScopes: [.antigravity]) { batch in
            if batch.isFullyConverged,
               let ag = batch.perRuntime.first(where: { $0.scope == .antigravity })?.local,
               !signaled {
                convergedTokens = ag.lifetimeTokens
                signaled = true
                done.signal()
            }
        }
        scheduler.trigger(.visibilityChanged(false))

        let waitRes = done.wait(timeout: .now() + 8)
        let stopped = DispatchSemaphore(value: 0)
        scheduler.stop { stopped.signal() }
        _ = stopped.wait(timeout: .now() + 3)

        expect(waitRes == .success, "Hidden/unfocused WarehouseScheduler must still converge historical backfill instead of stalling at 0 rows")
        expect(convergedTokens == 1800, "Background-converged Antigravity backfill must yield 1800 tokens (got \(convergedTokens))")

        // 14c. HomeLoadStatus label formats remaining backfill count
        let status = HomeLoadStatus(phase: .ready, observedAt: now, hasDetails: true, isBackfilling: true, pendingBackfillSources: 123)
        expect(status.label(.zh, kind: .local).contains("123"), "Ready backfilling status label should include remaining count")
        let bgStatus = HomeLoadStatus(phase: .background, observedAt: nil, hasDetails: false, isBackfilling: true, pendingBackfillSources: 45)
        expect(bgStatus.label(.en, kind: .local).contains("45"), "Background status label should include remaining count")
    }
}
