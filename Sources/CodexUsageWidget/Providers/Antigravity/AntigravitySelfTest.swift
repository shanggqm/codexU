import Darwin
import Foundation
import SQLite3

enum AntigravitySelfTest {
    static func run() -> Bool {
        var failures: [String] = []
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            if !condition() { failures.append(message) }
        }

        // 1. Model normalizer & pricing
        expect(AntigravityModelNormalizer.normalize("gemini-4-neon-high") == "gemini-4-neon",
               "should strip -high effort suffix")
        expect(AntigravityModelNormalizer.normalize("gemini-4-carbon-medium") == "gemini-4-carbon",
               "should strip -medium effort suffix")
        expect(AntigravityModelNormalizer.normalize("gemini-4-hydrogen-low") == "gemini-4-hydrogen",
               "should strip -low effort suffix")
        expect(AntigravityModelNormalizer.normalize("claude-opus-4-6-thinking") == "claude-opus-4-6",
               "should strip -thinking effort suffix")
        expect(AntigravityModelNormalizer.normalize("claude-opus-5-5") == "claude-opus-5-5",
               "unknown models should pass through normalized")
        expect(AntigravityModelNormalizer.normalize("  ").isEmpty,
               "whitespace-only model should normalize to empty string")
        expect(!ModelPricingCatalog.shared.price(for: "gemini-4-neon").usesReferencePricing,
               "gemini-4-neon should use official finalized pricing")
        expect(!ModelPricingCatalog.shared.price(for: "gemini-4-helium").usesReferencePricing,
               "gemini-4-helium should use official finalized pricing")
        expect(!ModelPricingCatalog.shared.price(for: "claude-opus-5-5").usesReferencePricing,
               "claude-opus-5-5 should use official finalized pricing")
        expect(ModelPricingCatalog.shared.price(for: "gemini-5-unpriced").usesReferencePricing,
               "unpriced future model should fall back to reference pricing")

        // 1b. Antigravity Skill path parser (real JSON-quoted args.Path + plain path + write_file ignored)
        let quotedSkill = AntigravitySkillPathParser.extract(
            toolName: "read_file",
            args: ["Path": "\"/tmp/example/.agents/skills/my-review-design/SKILL.md\""]
        )
        expect(quotedSkill?.name == "my-review-design" && quotedSkill?.sourceLabel == "agents",
               "should unwrap JSON-quoted args.Path for real Antigravity read_file skill loads")
        let plainSkill = AntigravitySkillPathParser.extract(
            toolName: "view_file",
            args: ["AbsolutePath": "/tmp/example/.gemini/antigravity/builtin/skills/plugin/SKILL.md"]
        )
        expect(plainSkill?.name == "plugin" && plainSkill?.sourceLabel == "builtin",
               "should parse plain unquoted SKILL.md paths")
        expect(AntigravitySkillPathParser.extract(
            toolName: "write_file",
            args: ["Path": "\"/tmp/example/.agents/skills/my-review-design/SKILL.md\""]
        ) == nil, "write_file on SKILL.md must not count as a skill load")

        // 2. Date parser
        expect(AntigravityDateParser.parse("2026-12-17T08:15:30.123456Z") != nil,
               "ISO8601 fractional timestamp should parse")
        expect(AntigravityDateParser.parse("2026-12-17 08:15:30.123456+00:00") != nil,
               "SQLite fractional UTC timestamp should parse")

        // 3. Quota JSON parsing (dual-group, weekly-only, workspace no-buckets, malformed)
        let dummyCLI = AntigravityCLIInfo(executableURL: URL(fileURLWithPath: "/tmp/agy"), version: "1.5.31")
        let dualJSON = """
        {
          "status": "SUCCESS",
          "command": {
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "description": "Models within this group: Gemini 4 Neon, Gemini 4 Carbon",
                  "buckets": [
                    { "id": "gemini-5h", "window": "5h", "remaining_fraction": 0.80, "reset_time": "2026-12-17T14:00:00Z" },
                    { "id": "gemini-weekly", "window": "weekly", "remaining_fraction": 0.65, "reset_time": "2026-12-22T00:00:00Z" }
                  ]
                },
                {
                  "name": "Claude and GPT models",
                  "description": "Models within this group: Claude Sonnet, GPT-5",
                  "buckets": [
                    { "id": "3p-5h", "window": "5h", "remaining_fraction": 0.90, "reset_time": "2026-12-17T14:00:00Z" },
                    { "id": "3p-weekly", "window": "weekly", "remaining_fraction": 0.50, "reset_time": "2026-12-22T00:00:00Z" }
                  ]
                }
              ]
            }
          }
        }
        """
        if case let .available(primary, groups, _) = AntigravityQuotaReader.parseUsageJSON(Data(dualJSON.utf8), cli: dummyCLI) {
            expect(primary.isPrimary && primary.name == "Gemini Models", "primary group should be Gemini Models")
            expect(groups.count == 2, "should parse 2 quota groups")
            expect(Set(groups.map(\.id)).count == 2, "group IDs must be unique")
            expect(Int((primary.fiveHourQuota?.remainingPercent ?? -1).rounded()) == 80, "Gemini 5h remaining should be 80%")
            expect(Int((primary.sevenDayQuota?.remainingPercent ?? -1).rounded()) == 65, "Gemini 7d remaining should be 65%")
            let secondary = groups.first(where: { !$0.isPrimary })
            expect(Int((secondary?.lowestRemainingPercent ?? -1).rounded()) == 50, "secondary lowest remaining should be 50%")

            let snap = UsageSnapshot(
                refreshedAt: Date(), account: nil, limitId: primary.id, limitName: primary.name,
                quotaReadSucceeded: true, fiveHourQuota: primary.fiveHourQuota, sevenDayQuota: primary.sevenDayQuota,
                monthlyQuota: nil, credits: nil, cloudLifetimeTokens: nil, local: nil, taskBoard: nil,
                messages: [], quotaGroups: groups
            )
            let rtSnap = RuntimeUsageSnapshot(
                scope: .antigravity, snapshot: snap, status: .available,
                quotaSourceLabel: "agy", usageSourceLabel: "Local"
            )
            expect(rtSnap.summary.secondaryQuotaSummary?.contains("50%") == true,
                   "RuntimeMenuSummary should expose secondary quota summary")
        } else {
            failures.append("dual-group JSON should parse as .available")
        }

        let weeklyOnlyJSON = """
        {
          "status": "SUCCESS",
          "command": {
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    { "id": "gemini-weekly", "window": "weekly", "remaining_fraction": 0.42, "reset_time": "2026-12-22T00:00:00Z" }
                  ]
                }
              ]
            }
          }
        }
        """
        if case let .available(primary, groups, _) = AntigravityQuotaReader.parseUsageJSON(Data(weeklyOnlyJSON.utf8), cli: dummyCLI) {
            expect(groups.count == 1, "weekly-only plan should have 1 group")
            expect(primary.fiveHourQuota == nil && primary.sevenDayQuota != nil,
                   "weekly-only plan should only populate sevenDayQuota")
        } else {
            failures.append("weekly-only JSON should parse as .available")
        }

        let workspaceJSON = """
        { "status": "SUCCESS", "command": { "data": { "groups": [] } } }
        """
        if case .noBucketsOnPlan = AntigravityQuotaReader.parseUsageJSON(Data(workspaceJSON.utf8), cli: dummyCLI) {
            // ok
        } else {
            failures.append("empty groups should parse as .noBucketsOnPlan")
        }

        if case .failed = AntigravityQuotaReader.parseUsageJSON(Data("not-json".utf8), cli: dummyCLI) {
            // ok
        } else {
            failures.append("malformed JSON should parse as .failed")
        }

        // 4. posix_spawn execution, sidecar version, timeout + process-group kill + in-memory stale cache
        do {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("codexu-ag-test-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer {
                unsetenv("CODEXU_AGY_PATH_OVERRIDE")
                AntigravityQuotaReader.resetSessionCache()
                try? FileManager.default.removeItem(at: root)
            }

            let mockCLI = root.appendingPathComponent("agy")
            let versionFile = root.appendingPathComponent("agy.version.json")
            try Data("{\"version\":\"1.5.31\"}".utf8).write(to: versionFile)

            let pwdFile = root.appendingPathComponent("agy.pwd")
            let okScript = "#!/bin/sh\npwd > \"\(pwdFile.path)\"\ncat <<'EOF'\n\(dualJSON)\nEOF\n"
            try Data(okScript.utf8).write(to: mockCLI)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockCLI.path)

            setenv("CODEXU_AGY_PATH_OVERRIDE", mockCLI.path, 1)
            AntigravityQuotaReader.resetSessionCache()

            let ctx = RuntimeLoadContext(
                now: Date(),
                homeDirectory: root,
                cacheDirectory: root.appendingPathComponent("cache", isDirectory: true),
                statistics: StatisticsContext(preference: .default, now: Date())
            )
            let reader = AntigravityQuotaReader()
            expect(AntigravityQuotaReader.defaultTimeoutSeconds == 15.0,
                   "Antigravity default timeout should be 15s for cold-start headroom")
            let first = reader.read(context: ctx, timeout: 3.0)
            if case let .available(_, _, cli) = first {
                expect(cli.version == "1.5.31", "sidecar agy.version.json should be read")
                let expectedDir = URL(fileURLWithPath: AntigravityQuotaReader.isolatedWorkingDirectoryPath())
                    .resolvingSymlinksInPath().path
                let observedRaw = (try? String(contentsOf: pwdFile, encoding: .utf8))?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let observedDir = observedRaw.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
                expect(observedDir == expectedDir,
                       "agy subprocess should run in isolated directory \(expectedDir), got \(observedRaw ?? "nil")")
            } else {
                failures.append("mock agy CLI should succeed on first read")
            }

            // Timeout with child process + verify process-group kill and in-memory .stale fallback
            let pidFile = root.appendingPathComponent("child.pid")
            let hangScript = "#!/bin/sh\nsleep 30 &\necho $! > \"\(pidFile.path)\"\nwait\n"
            try Data(hangScript.utf8).write(to: mockCLI)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockCLI.path)

            let t0 = ProcessInfo.processInfo.systemUptime
            let timed = reader.read(context: ctx, timeout: 0.4, allowSessionStaleFallback: true)
            let elapsed = ProcessInfo.processInfo.systemUptime - t0
            expect(elapsed < 2.0, "timed out agy invocation must return promptly (got \(elapsed)s)")
            if case let .stale(primary, groups, _, _) = timed {
                expect(primary.name == "Gemini Models" && groups.count == 2,
                       "timeout after prior success should return in-memory .stale cache")
            } else {
                failures.append("timeout after prior success should return .stale, got \(timed)")
            }
            if let pidText = try? String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
               let childPID = Int32(pidText), childPID > 0 {
                // Allow brief kernel reap settling
                usleep(50_000)
                let alive = (Darwin.kill(childPID, 0) == 0)
                expect(!alive, "child process \(childPID) in spawned process group must be terminated on timeout")
            }

            // Explicit CLI failure should clear session cache so subsequent timeout is NOT stale
            let failScript = "#!/bin/sh\nexit 1\n"
            try Data(failScript.utf8).write(to: mockCLI)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockCLI.path)
            if case .failed = reader.read(context: ctx, timeout: 2.0) {
                // ok
            } else {
                failures.append("non-zero exit should return .failed")
            }

            try Data(hangScript.utf8).write(to: mockCLI)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockCLI.path)
            if case .failed = reader.read(context: ctx, timeout: 0.3, allowSessionStaleFallback: true) {
                // ok: cache was cleared
            } else {
                failures.append("timeout after cleared cache must not return stale data")
            }
        } catch {
            failures.append("mock CLI test threw: \(error)")
        }

        // 5. WarehouseStore v1 -> v2 lossless migration
        do {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("codexu-ag-v1mig-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }

            let dbPath = dir.appendingPathComponent("mart.sqlite").path
            var rawDB: OpaquePointer?
            guard sqlite3_open_v2(dbPath, &rawDB, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK,
                  let db = rawDB else {
                failures.append("failed to create synthetic v1 sqlite DB")
                return false
            }
            let v1DDL = """
            PRAGMA foreign_keys = ON;
            CREATE TABLE warehouse_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
            INSERT INTO warehouse_meta(key, value) VALUES ('pricing_threshold_hash', 'legacy-hash');
            CREATE TABLE source_cursor (
                source_pk INTEGER PRIMARY KEY AUTOINCREMENT,
                runtime TEXT NOT NULL CHECK(runtime IN ('codex', 'claude-code')),
                logical_id TEXT NOT NULL,
                locator_rank TEXT NOT NULL DEFAULT '',
                parent_logical_id TEXT,
                file_format TEXT NOT NULL DEFAULT 'unknown' CHECK(file_format IN ('jsonl', 'zst', 'unknown')),
                stamp_json TEXT NOT NULL DEFAULT '{}',
                logical_offset INTEGER NOT NULL DEFAULT 0,
                parser_state_json TEXT NOT NULL DEFAULT '{}',
                source_updated_ms INTEGER NOT NULL DEFAULT 0,
                created_at_ms INTEGER NOT NULL DEFAULT 0,
                source_kind TEXT NOT NULL DEFAULT 'main' CHECK(source_kind IN ('main', 'subagent', 'automation')),
                project_key TEXT NOT NULL DEFAULT '',
                project_name TEXT NOT NULL DEFAULT '',
                automation_id TEXT,
                thread_model TEXT,
                saw_token_event INTEGER NOT NULL DEFAULT 0,
                raw_token_event_count INTEGER NOT NULL DEFAULT 0,
                raw_inference_event_count INTEGER NOT NULL DEFAULT 0,
                fork_prefix_tokens INTEGER NOT NULL DEFAULT 0,
                fork_prefix_inferences INTEGER NOT NULL DEFAULT 0,
                token_prefix_locked INTEGER NOT NULL DEFAULT 0,
                inference_prefix_locked INTEGER NOT NULL DEFAULT 0,
                sig_epoch INTEGER NOT NULL DEFAULT 0,
                status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending', 'complete', 'missing_preserved', 'corrupt_backoff')),
                needs_rebuild INTEGER NOT NULL DEFAULT 0,
                fail_count INTEGER NOT NULL DEFAULT 0,
                retry_after_ms INTEGER NOT NULL DEFAULT 0,
                last_error_code TEXT,
                last_parsed_at_ms INTEGER NOT NULL DEFAULT 0,
                UNIQUE(runtime, logical_id)
            );
            CREATE TABLE source_sig_chunk (
                source_pk INTEGER NOT NULL REFERENCES source_cursor(source_pk) ON DELETE CASCADE,
                kind TEXT NOT NULL CHECK(kind IN ('token', 'inference')),
                chunk_idx INTEGER NOT NULL,
                item_count INTEGER NOT NULL,
                hashes BLOB NOT NULL,
                PRIMARY KEY(source_pk, kind, chunk_idx)
            );
            CREATE TABLE claude_msg_ref (
                message_key TEXT PRIMARY KEY,
                source_pk INTEGER NOT NULL REFERENCES source_cursor(source_pk) ON DELETE CASCADE,
                locator_rank TEXT NOT NULL,
                utc_15m_bucket INTEGER NOT NULL,
                model TEXT NOT NULL,
                service_tier TEXT NOT NULL,
                is_long_context INTEGER NOT NULL CHECK(is_long_context IN (0, 1)),
                project_key TEXT NOT NULL,
                input_tokens INTEGER NOT NULL,
                cached_input_tokens INTEGER NOT NULL,
                cache_write_tokens INTEGER NOT NULL,
                output_tokens INTEGER NOT NULL,
                reasoning_output_tokens INTEGER NOT NULL,
                total_tokens INTEGER NOT NULL,
                billable_cached_tokens INTEGER NOT NULL,
                billable_cache_write_tokens INTEGER NOT NULL
            );
            CREATE TABLE dws_source_usage_15m (
                source_pk INTEGER NOT NULL REFERENCES source_cursor(source_pk) ON DELETE CASCADE,
                runtime TEXT NOT NULL CHECK(runtime IN ('codex', 'claude-code')),
                utc_15m_bucket INTEGER NOT NULL,
                model TEXT NOT NULL,
                service_tier TEXT NOT NULL,
                is_long_context INTEGER NOT NULL CHECK(is_long_context IN (0, 1)),
                project_key TEXT NOT NULL,
                project_name TEXT NOT NULL,
                input_tokens INTEGER NOT NULL DEFAULT 0,
                cached_input_tokens INTEGER NOT NULL DEFAULT 0,
                cache_write_tokens INTEGER NOT NULL DEFAULT 0,
                output_tokens INTEGER NOT NULL DEFAULT 0,
                reasoning_output_tokens INTEGER NOT NULL DEFAULT 0,
                total_tokens INTEGER NOT NULL DEFAULT 0,
                billable_cached_tokens INTEGER NOT NULL DEFAULT 0,
                billable_cache_write_tokens INTEGER NOT NULL DEFAULT 0,
                event_count INTEGER NOT NULL DEFAULT 0,
                last_active_ms INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY(source_pk, utc_15m_bucket, model, service_tier, is_long_context, project_key)
            );
            CREATE TABLE dws_source_tool_skill (
                source_pk INTEGER NOT NULL REFERENCES source_cursor(source_pk) ON DELETE CASCADE,
                runtime TEXT NOT NULL CHECK(runtime IN ('codex', 'claude-code')),
                item_kind TEXT NOT NULL CHECK(item_kind IN ('tool', 'skill')),
                item_key TEXT NOT NULL,
                display_name TEXT NOT NULL,
                source_label TEXT NOT NULL,
                skill_path TEXT,
                call_count INTEGER NOT NULL DEFAULT 0,
                last_seen_ms INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY(source_pk, item_kind, item_key)
            );
            CREATE TABLE dwd_inference_sample_35d (
                source_pk INTEGER NOT NULL REFERENCES source_cursor(source_pk) ON DELETE CASCADE,
                seq INTEGER NOT NULL,
                completed_at_ms INTEGER NOT NULL,
                model TEXT NOT NULL,
                effort TEXT NOT NULL,
                duration_ms INTEGER NOT NULL,
                output_tokens INTEGER NOT NULL,
                reasoning_tokens INTEGER NOT NULL,
                PRIMARY KEY(source_pk, seq)
            );
            CREATE TABLE dwd_leadership_interval_35d (
                source_pk INTEGER NOT NULL REFERENCES source_cursor(source_pk) ON DELETE CASCADE,
                interval_uid TEXT NOT NULL,
                runtime TEXT NOT NULL CHECK(runtime IN ('codex', 'claude-code')),
                worker_id TEXT NOT NULL,
                worker_kind TEXT NOT NULL CHECK(worker_kind IN ('main', 'subagent', 'automation')),
                project_key TEXT NOT NULL,
                project_name TEXT NOT NULL,
                start_ms INTEGER NOT NULL,
                end_ms INTEGER NOT NULL CHECK(end_ms > start_ms),
                quality TEXT NOT NULL CHECK(quality IN ('fact', 'derived')),
                is_autonomous INTEGER NOT NULL CHECK(is_autonomous IN (0, 1)),
                PRIMARY KEY(source_pk, interval_uid)
            );
            INSERT INTO source_cursor(source_pk, runtime, logical_id, status) VALUES (5, 'codex', 'codex-legacy-1', 'complete');
            INSERT INTO dws_source_usage_15m(source_pk, runtime, utc_15m_bucket, model, service_tier, is_long_context, project_key, project_name, input_tokens, output_tokens, total_tokens, event_count, last_active_ms)
            VALUES (5, 'codex', 1900000, 'gpt-5.4', 'default', 0, 'p1', 'Proj', 1000, 200, 1200, 1, 1700000000000);
            INSERT INTO dws_source_tool_skill(source_pk, runtime, item_kind, item_key, display_name, source_label, call_count, last_seen_ms)
            VALUES (5, 'codex', 'tool', 'exec_command', 'exec_command', 'terminal', 3, 1700000000000);
            INSERT INTO dwd_leadership_interval_35d(source_pk, interval_uid, runtime, worker_id, worker_kind, project_key, project_name, start_ms, end_ms, quality, is_autonomous)
            VALUES (5, 'codex:5:0', 'codex', 'codex:legacy', 'main', 'p1', 'Proj', 1700000000000, 1700000060000, 'fact', 0);
            PRAGMA user_version = 1;
            """
            let rc = sqlite3_exec(db, v1DDL, nil, nil, nil)
            sqlite3_close(db)
            expect(rc == SQLITE_OK, "v1 fixture creation must succeed")

            let store = try WarehouseStore(directory: dir)
            let userVersion = try store.scalar("PRAGMA user_version")
            let foreignKeys = try store.scalar("PRAGMA foreign_keys")
            let preservedTokens = try store.scalar("SELECT total_tokens FROM dws_source_usage_15m WHERE source_pk = 5")
            let preserved1hWrite = try store.scalar("SELECT billable_cache_write_1h_tokens FROM dws_source_usage_15m WHERE source_pk = 5")
            let thresholdHash = try store.meta("pricing_threshold_hash")
            expect(userVersion == WarehouseSchema.version, "migration should bump user_version to \(WarehouseSchema.version)")
            expect(foreignKeys == 1, "foreign_keys must be ON after migration")
            expect(preservedTokens == 1200 && preserved1hWrite == 0,
                   "existing codex usage row must survive v1->v3 migration")
            expect(thresholdHash == ModelPricingCatalog.shared.thresholdSignature,
                   "migration should update pricing_threshold_hash")
            let newPK = try store.transaction {
                try store.upsertDiscoveredSource(DiscoveredSourceMeta(
                    runtime: "antigravity", logicalID: "ag-1", rawLocator: "/tmp/ag-1", locatorRank: "0",
                    threadModel: nil, projectPath: "/tmp/p", projectKey: "p", projectName: "P",
                    sourceKind: "main", automationID: nil, createdAtMs: 1000, updatedAtMs: 1000,
                    parentLogicalID: nil
                ))
            }
            expect(newPK > 5, "sqlite_sequence must be preserved across v1->v2 migration (got \(newPK))")
        } catch {
            failures.append("v1->v2 migration test threw: \(error)")
        }

        // 6 & 7. End-to-end Warehouse Antigravity ingest + 3-dir dedup + disjoint tokens + CHECKPOINT + privacy + tasks
        do {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("codexu-ag-e2e-\(UUID().uuidString)", isDirectory: true)
            let agDir = root.appendingPathComponent(".gemini/antigravity", isDirectory: true)
            let cliDir = root.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true)
            let skillFile = root.appendingPathComponent(".agents/skills/demo-skill/SKILL.md")
            try FileManager.default.createDirectory(at: agDir.appendingPathComponent("brain/conv-main/.system_generated/logs", isDirectory: true), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: agDir.appendingPathComponent("brain/conv-sub/.system_generated/logs", isDirectory: true), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: cliDir.appendingPathComponent("brain/conv-main/.system_generated/logs", isDirectory: true), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: skillFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("# Demo Skill\n".utf8).write(to: skillFile)
            defer { try? FileManager.default.removeItem(at: root) }

            let now = Date()
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let t0 = iso.string(from: now.addingTimeInterval(-1_545))
            let t1 = iso.string(from: now.addingTimeInterval(-1_500))
            let t2 = iso.string(from: now.addingTimeInterval(-300)) // 20 min later -> forces interval split
            let t3 = iso.string(from: now.addingTimeInterval(-240))
            let tSubEnd = iso.string(from: now.addingTimeInterval(-255))

            let sqlFormatter = DateFormatter()
            sqlFormatter.locale = Locale(identifier: "en_US_POSIX")
            sqlFormatter.timeZone = TimeZone(secondsFromGMT: 0)
            sqlFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSS'+00:00'"
            let sqlNow = sqlFormatter.string(from: now.addingTimeInterval(-60))

            func writeSummaryDB(at dir: URL, extraRunningCount: Int) throws {
                let dbURL = dir.appendingPathComponent("conversation_summaries.db")
                var handle: OpaquePointer?
                guard sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK,
                      let db = handle else {
                    throw CocoaError(.fileWriteUnknown)
                }
                defer { sqlite3_close(db) }
                let ddl = """
                CREATE TABLE conversation_summaries (
                    conversation_id TEXT PRIMARY KEY,
                    title TEXT,
                    workspace_uris TEXT,
                    status TEXT,
                    not_fully_idle INTEGER DEFAULT 0,
                    killed INTEGER DEFAULT 0,
                    last_modified_time TEXT,
                    created_time TEXT,
                    parent_conversation_id TEXT,
                    agent_name TEXT
                );
                CREATE TABLE conversations_fts (
                    conversation_id TEXT,
                    archived INTEGER DEFAULT 0
                );
                INSERT INTO conversation_summaries VALUES
                  ('conv-main', 'Build Antigravity Feature', '["file:///workspace/alpha-proj"]', 'CASCADE_RUN_STATUS_RUNNING', 0, 0, '\(sqlNow)', '\(sqlNow)', '', 'main'),
                  ('conv-sub', 'Subagent Worker', '["file:///workspace/alpha-proj"]', 'CASCADE_RUN_STATUS_RUNNING', 0, 0, '\(sqlNow)', '\(sqlNow)', 'conv-main', 'research'),
                  ('conv-idle', 'Pending Idle Conversation', '["file:///workspace/alpha-proj"]', 'CASCADE_RUN_STATUS_IDLE', 0, 0, '\(sqlNow)', '\(sqlNow)', NULL, 'main'),
                  ('conv-arch', 'Archived Today Conv', '["file:///workspace/alpha-proj"]', 'CASCADE_RUN_STATUS_IDLE', 0, 0, '\(sqlNow)', '\(sqlNow)', NULL, 'main');
                INSERT INTO conversations_fts VALUES ('conv-arch', 1);
                """
                guard sqlite3_exec(db, ddl, nil, nil, nil) == SQLITE_OK else {
                    throw CocoaError(.fileWriteUnknown)
                }
                for idx in 0..<extraRunningCount {
                    let sql = """
                    INSERT INTO conversation_summaries VALUES
                      ('conv-extra-\(idx)', 'Running Task \(idx)', '["file:///workspace/alpha-proj"]', 'CASCADE_RUN_STATUS_RUNNING', 0, 0, '\(sqlNow)', '\(sqlNow)', NULL, 'main');
                    """
                    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                }
            }

            try writeSummaryDB(at: agDir, extraRunningCount: 7)
            try writeSummaryDB(at: cliDir, extraRunningCount: 0)

            let mainTranscript = [
                "{\"type\":\"USER_INPUT\",\"created_at\":\"\(t0)\",\"text\":\"TOP_SECRET_PROMPT_DO_NOT_PERSIST\"}",
                "{\"type\":\"PLANNER_RESPONSE\",\"created_at\":\"\(t1)\",\"model\":\"gemini-4-neon-high\",\"input_tokens\":2000,\"cache_read_tokens\":8000,\"output_tokens\":500,\"tool_calls\":[{\"name\":\"run_command\",\"args\":{\"CommandLine\":\"TOP_SECRET_CMD_ARG\"}},{\"name\":\"read_file\",\"args\":{\"Path\":\"\\\"\("\(skillFile.path)")\\\"\"}}]}",
                "{\"type\":\"PLANNER_RESPONSE\",\"created_at\":\"\(t2)\",\"model\":\"gemini-4-carbon-medium\",\"input_tokens\":1000,\"cache_read_tokens\":3000,\"output_tokens\":400,\"tool_calls\":[{\"name\":\"read_file\",\"args\":{\"Path\":\"\\\"/tmp/regular.swift\\\"\"}}]}",
                "{\"type\":\"CHECKPOINT\",\"created_at\":\"\(t3)\",\"model\":null,\"input_tokens\":1000,\"cache_read_tokens\":0,\"output_tokens\":200}"
            ].joined(separator: "\n") + "\n"
            let subTranscript = [
                "{\"type\":\"PLANNER_RESPONSE\",\"created_at\":\"\(t2)\",\"model\":\"gemini-4-hydrogen-low\",\"input_tokens\":500,\"cache_read_tokens\":500,\"output_tokens\":100}",
                "{\"type\":\"GENERIC\",\"created_at\":\"\(tSubEnd)\"}"
            ].joined(separator: "\n") + "\n"
            try Data(mainTranscript.utf8).write(to: agDir.appendingPathComponent("brain/conv-main/.system_generated/logs/transcript.jsonl"))
            // Duplicate in antigravity-cli must be deduplicated by conversation_id
            try Data(mainTranscript.utf8).write(to: cliDir.appendingPathComponent("brain/conv-main/.system_generated/logs/transcript.jsonl"))
            try Data(subTranscript.utf8).write(to: agDir.appendingPathComponent("brain/conv-sub/.system_generated/logs/transcript.jsonl"))

            let ctx = RuntimeLoadContext(
                now: now,
                homeDirectory: root,
                cacheDirectory: root.appendingPathComponent("cache", isDirectory: true),
                statistics: StatisticsContext(preference: .default, now: now)
            )

            let synced = try WarehouseScheduler.runBoundedSync(context: ctx, deadlineSeconds: 8, mode: .dailyReconcile)
            guard let agLocal = synced.antigravity else {
                failures.append("runBoundedSync should return Antigravity LocalUsage")
                return false
            }

            // Expected disjoint tokens:
            // main ev1: totalInput=2000+8000=10000, output=500 -> 10500
            // main ev2: totalInput=1000+3000=4000, output=400 -> 4400
            // main ckpt: totalInput=1000, output=200 -> 1200
            // sub ev1: totalInput=500+500=1000, output=100 -> 1100
            // Total = 17200 (NOT doubled by antigravity-cli!)
            expect(agLocal.lifetimeTokens == 17_200,
                   "Antigravity lifetime tokens should be 17200 with disjoint formula & dedup (got \(agLocal.lifetimeTokens))")
            expect(agLocal.detailedUsage?.lifetime.tokens.uncachedInputTokens == 4_500,
                   "uncached input should be 4500 (got \(agLocal.detailedUsage?.lifetime.tokens.uncachedInputTokens ?? -1))")
            expect(agLocal.detailedUsage?.lifetime.tokens.cachedInputTokens == 11_500,
                   "cached input should be 11500 (got \(agLocal.detailedUsage?.lifetime.tokens.cachedInputTokens ?? -1))")
            expect(agLocal.detailedUsage?.lifetime.usesReferencePricing == true,
                   "Gemini + CHECKPOINT usage should be marked reference pricing")
            expect(agLocal.usageTrend?.modelTrends?.contains(where: { $0.model == "gemini-4-neon" }) == true,
                   "usageTrend should include normalized gemini-4-neon model")
            expect(agLocal.projectBoard?.allProjects.first?.name == "alpha-proj",
                   "projectBoard should attribute alpha-proj from workspace_uris")
            expect(agLocal.toolUsages.contains(where: { $0.name == "run_command" }),
                   "toolUsages should record run_command")
            expect(agLocal.skillUsages.contains(where: { $0.name == "demo-skill" }),
                   "skillUsages should extract demo-skill from read_file SKILL.md")
            expect(agLocal.inferencePerformance == nil,
                   "Antigravity inferencePerformance must remain nil")

            // Privacy check: raw DB must NOT contain prompt or non-skill command args
            let martDir = WarehouseStore.warehouseDirectory(context: ctx)
            let martBytes = (try? Data(contentsOf: martDir.appendingPathComponent("mart.sqlite"))) ?? Data()
            expect(martBytes.range(of: Data("TOP_SECRET_PROMPT_DO_NOT_PERSIST".utf8)) == nil,
                   "warehouse DB must never persist user prompt text")
            expect(martBytes.range(of: Data("TOP_SECRET_CMD_ARG".utf8)) == nil,
                   "warehouse DB must never persist non-skill tool args")

            // Leadership check: Antigravity intervals should appear in leadership dashboard
            let leadStore = try WarehouseStore(directory: martDir)
            let agIntervalCount = (try? leadStore.scalar("SELECT COUNT(*) FROM dwd_leadership_interval_35d WHERE runtime = 'antigravity'")) ?? 0
            expect(agIntervalCount >= 3,
                   "Antigravity should emit >= 3 leadership intervals (2 split main + 1 subagent, got \(agIntervalCount))")

            // Task board check
            guard let board = AntigravityTaskReader().loadTaskBoard(context: ctx) else {
                failures.append("AntigravityTaskReader should return a TaskBoard")
                return false
            }
            let activeCol = board.columns.first(where: { $0.id == .active })
            let pendingCol = board.columns.first(where: { $0.id == .pending })
            let doneCol = board.columns.first(where: { $0.id == .done })
            expect(activeCol?.count == 8, "running column should count 8 main conversations (excluding subagent), got \(activeCol?.count ?? -1)")
            expect(activeCol?.items.count == 6, "running column should cap materialized cards at 6")
            expect(pendingCol?.count == 1, "pending column should count 1 idle today conversation")
            expect(doneCol?.count == 1, "done column should count 1 archived today conversation")
            let allItems = board.columns.flatMap(\.items)
            expect(!allItems.contains(where: { $0.id.contains("conv-sub") }), "subagent must be excluded from task board")
            expect(allItems.allSatisfy { $0.threadID == nil && $0.sourceKind == .antigravityConversation },
                   "Antigravity task cards must have threadID == nil and sourceKind == .antigravityConversation")
        } catch {
            failures.append("end-to-end Antigravity warehouse/task test threw: \(error)")
        }

        // 8. Popover height & AppSettings 3-runtime visibility
        expect(runtimeStatusPopoverHeight(for: 1, hasAttention: false) == 246, "1 runtime height mismatch")
        expect(runtimeStatusPopoverHeight(for: 2, hasAttention: false) == 374, "2 runtimes height mismatch")
        expect(runtimeStatusPopoverHeight(for: 3, hasAttention: false) == 502, "3 runtimes height mismatch")
        expect(runtimeStatusPopoverHeight(for: 3, hasAttention: true, showsCodexLauncherStrip: true) == 612,
               "3 runtimes + attention + codex strip height mismatch")

        let suite = "codexU.antigravity-settings-test.\(UUID().uuidString)"
        if let defaults = UserDefaults(suiteName: suite) {
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = AppSettings(defaults: defaults, detectedRuntimeScopes: RuntimeScope.allCases)
            expect(settings.visibleRuntimeScopes.count == 3 && settings.visibleRuntimeScopes.contains(.antigravity),
                   "default visibleRuntimeScopes should include all 3 runtimes")
            expect(settings.setRuntime(.codex, visible: false) == true, "should allow hiding codex")
            expect(settings.setRuntime(.claudeCode, visible: false) == true, "should allow hiding claudeCode")
            expect(settings.setRuntime(.antigravity, visible: false) == false,
                   "must refuse hiding the last remaining runtime")
            expect(settings.visibleRuntimeScopes == [.antigravity], "antigravity should remain visible")
        }

        // 9. External SSD symlinked Antigravity sessions + missing agy CLI
        do {
            let fm = FileManager.default
            let root = fm.temporaryDirectory
                .appendingPathComponent("codexu-ag-ssd-\(UUID().uuidString)", isDirectory: true)
            defer {
                unsetenv("CODEXU_AGY_PATH_OVERRIDE")
                AntigravityQuotaReader.resetSessionCache()
                try? fm.removeItem(at: root)
            }

            let home = root.appendingPathComponent("home", isDirectory: true)
            let ssd = root.appendingPathComponent("ssd-volume", isDirectory: true)
            let ssdAG = ssd.appendingPathComponent("antigravity", isDirectory: true)
            let ssdBrain = ssd.appendingPathComponent("ag-brain", isDirectory: true)
            let ssdConvExtra = ssd.appendingPathComponent("ag-extra-conv", isDirectory: true)
            let ssdRawTranscript = ssd.appendingPathComponent("raw-transcript.jsonl")
            let ssdSummaryDB = ssd.appendingPathComponent("summary-target.db")

            try fm.createDirectory(at: home.appendingPathComponent(".gemini", isDirectory: true), withIntermediateDirectories: true)
            try fm.createDirectory(at: ssdAG, withIntermediateDirectories: true)
            try fm.createDirectory(at: ssdBrain.appendingPathComponent("conv-direct/.system_generated/logs", isDirectory: true), withIntermediateDirectories: true)
            try fm.createDirectory(at: ssdConvExtra.appendingPathComponent(".system_generated/logs", isDirectory: true), withIntermediateDirectories: true)

            // Symlink ~/.gemini/antigravity -> ssd/antigravity
            try fm.createSymbolicLink(
                at: home.appendingPathComponent(".gemini/antigravity", isDirectory: true),
                withDestinationURL: ssdAG
            )
            // Symlink brain -> ssd/ag-brain, brain/conv-linked -> ssd/ag-extra-conv, transcript.jsonl -> ssd/raw-transcript.jsonl
            try fm.createSymbolicLink(at: ssdAG.appendingPathComponent("brain", isDirectory: true), withDestinationURL: ssdBrain)
            try fm.createSymbolicLink(at: ssdBrain.appendingPathComponent("conv-linked", isDirectory: true), withDestinationURL: ssdConvExtra)

            let now = Date()
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let t1 = iso.string(from: now.addingTimeInterval(-120))
            let sqlFormatter = DateFormatter()
            sqlFormatter.locale = Locale(identifier: "en_US_POSIX")
            sqlFormatter.timeZone = TimeZone(secondsFromGMT: 0)
            sqlFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSS'+00:00'"
            let sqlNow = sqlFormatter.string(from: now.addingTimeInterval(-60))

            var rawDB: OpaquePointer?
            guard sqlite3_open_v2(ssdSummaryDB.path, &rawDB, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK,
                  let db = rawDB else {
                throw CocoaError(.fileWriteUnknown)
            }
            let ddl = """
            CREATE TABLE conversation_summaries (
                conversation_id TEXT PRIMARY KEY,
                title TEXT,
                workspace_uris TEXT,
                status TEXT,
                not_fully_idle INTEGER DEFAULT 0,
                killed INTEGER DEFAULT 0,
                last_modified_time TEXT,
                created_time TEXT,
                parent_conversation_id TEXT,
                agent_name TEXT
            );
            CREATE TABLE conversations_fts (conversation_id TEXT, archived INTEGER DEFAULT 0);
            INSERT INTO conversation_summaries VALUES
              ('conv-direct', 'SSD Direct Conv', '["file:///Volumes/SSD/proj-direct"]', 'CASCADE_RUN_STATUS_RUNNING', 0, 0, '\(sqlNow)', '\(sqlNow)', '', 'main'),
              ('conv-linked', 'SSD Linked Conv', '["file:///Volumes/SSD/proj-linked"]', 'CASCADE_RUN_STATUS_IDLE', 0, 0, '\(sqlNow)', '\(sqlNow)', '', 'main');
            """
            let rc = sqlite3_exec(db, ddl, nil, nil, nil)
            sqlite3_close(db)
            expect(rc == SQLITE_OK, "SSD summary DB creation must succeed")
            try fm.createSymbolicLink(at: ssdAG.appendingPathComponent("conversation_summaries.db"), withDestinationURL: ssdSummaryDB)

            let directTranscript = "{\"type\":\"PLANNER_RESPONSE\",\"created_at\":\"\(t1)\",\"model\":\"gemini-4-neon-high\",\"input_tokens\":1000,\"cache_read_tokens\":500,\"output_tokens\":250}\n"
            let linkedTranscript = "{\"type\":\"PLANNER_RESPONSE\",\"created_at\":\"\(t1)\",\"model\":\"gemini-4-carbon-medium\",\"input_tokens\":600,\"cache_read_tokens\":200,\"output_tokens\":150}\n"
            try Data(directTranscript.utf8).write(to: ssdBrain.appendingPathComponent("conv-direct/.system_generated/logs/transcript.jsonl"))
            try Data(linkedTranscript.utf8).write(to: ssdRawTranscript)
            try fm.createSymbolicLink(
                at: ssdConvExtra.appendingPathComponent(".system_generated/logs/transcript.jsonl"),
                withDestinationURL: ssdRawTranscript
            )

            // Detect Antigravity even without agy CLI installed
            let detected = RuntimeAvailabilityDetector.detect(
                homeDirectory: home,
                environment: ["PATH": ""],
                includeSystemInstallLocations: false,
                codexExecutableResolved: { false },
                antigravityExecutableResolved: { false }
            )
            expect(detected.contains(.antigravity), "RuntimeAvailabilityDetector must detect symlinked SSD Antigravity root without agy CLI")

            let ctx = RuntimeLoadContext(
                now: now,
                homeDirectory: home,
                cacheDirectory: root.appendingPathComponent("cache", isDirectory: true),
                statistics: StatisticsContext(preference: .default, now: now)
            )
            let synced = try WarehouseScheduler.runBoundedSync(context: ctx, deadlineSeconds: 8, mode: .dailyReconcile)
            expect(
                synced.antigravity?.lifetimeTokens == 2_700,
                "Symlinked SSD Antigravity transcripts (root+brain+convDir+file symlinks) should yield 2700 tokens (got \(synced.antigravity?.lifetimeTokens ?? -1))"
            )
            let board = AntigravityTaskReader().loadTaskBoard(context: ctx)
            let activeCount = board?.columns.first(where: { $0.id == .active })?.count ?? -1
            let pendingCount = board?.columns.first(where: { $0.id == .pending })?.count ?? -1
            expect(
                activeCount == 1 && pendingCount == 1,
                "Symlinked SSD conversation_summaries.db should populate task board (active=\(activeCount), pending=\(pendingCount))"
            )
        } catch {
            failures.append("SSD symlink Antigravity self-test threw: \(error)")
        }

        // 10. transcript_full.jsonl fallback, dangling symlink / EPERM access diagnostics, and AppSupport detection
        do {
            let fm = FileManager.default
            let root = fm.temporaryDirectory
                .appendingPathComponent("codexu-ag-access-\(UUID().uuidString)", isDirectory: true)
            let lockedTarget = root.appendingPathComponent("locked-ssd-brain", isDirectory: true)
            defer {
                _ = Darwin.chmod(lockedTarget.path, 0o700)
                try? fm.removeItem(at: root)
            }

            // 10a. Conversation with ONLY transcript_full.jsonl (no transcript.jsonl) must still aggregate
            let fullHome = root.appendingPathComponent("full-only-home", isDirectory: true)
            let fullLogs = fullHome.appendingPathComponent(
                ".gemini/antigravity/brain/conv-full-only/.system_generated/logs",
                isDirectory: true
            )
            try fm.createDirectory(at: fullLogs, withIntermediateDirectories: true)
            let now = Date()
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let ts = iso.string(from: now.addingTimeInterval(-90))
            let fullLine = "{\"type\":\"PLANNER_RESPONSE\",\"created_at\":\"\(ts)\",\"model\":\"gemini-4-neon-high\",\"input_tokens\":400,\"cache_read_tokens\":100,\"output_tokens\":50}\n"
            try Data(fullLine.utf8).write(to: fullLogs.appendingPathComponent("transcript_full.jsonl"))
            let fullCtx = RuntimeLoadContext(
                now: now,
                homeDirectory: fullHome,
                cacheDirectory: root.appendingPathComponent("cache-full", isDirectory: true),
                statistics: StatisticsContext(preference: .default, now: now)
            )
            let fullSynced = try WarehouseScheduler.runBoundedSync(context: fullCtx, deadlineSeconds: 8, mode: .dailyReconcile)
            expect(
                fullSynced.antigravity?.lifetimeTokens == 550,
                "transcript_full.jsonl fallback must yield 550 tokens (got \(fullSynced.antigravity?.lifetimeTokens ?? -1))"
            )

            // 10b. Dangling ~/.gemini/antigravity symlink must report .danglingSymlink and still detect Antigravity
            let danglingHome = root.appendingPathComponent("dangling-home", isDirectory: true)
            try fm.createDirectory(at: danglingHome.appendingPathComponent(".gemini", isDirectory: true), withIntermediateDirectories: true)
            let unmountedTarget = root.appendingPathComponent("Volumes/UnmountedSSD/antigravity", isDirectory: true)
            try fm.createSymbolicLink(
                at: danglingHome.appendingPathComponent(".gemini/antigravity", isDirectory: true),
                withDestinationURL: unmountedTarget
            )
            let danglingState = AntigravitySourceRoots.inspectPrimaryAccess(home: danglingHome)
            if case .danglingSymlink(let target) = danglingState {
                expect(target.hasSuffix("Volumes/UnmountedSSD/antigravity"), "Dangling target path should match symlink target, got \(target)")
            } else {
                failures.append("Expected .danglingSymlink for unmounted symlink target, got \(danglingState)")
            }
            let danglingDetected = RuntimeAvailabilityDetector.detect(
                homeDirectory: danglingHome,
                environment: ["PATH": ""],
                includeSystemInstallLocations: false,
                codexExecutableResolved: { false },
                antigravityExecutableResolved: { false }
            )
            expect(danglingDetected.contains(.antigravity), "RuntimeAvailabilityDetector must detect Antigravity when ~/.gemini/antigravity is a dangling symlink")

            // 10c. ~/Library/Application Support/Antigravity detects Antigravity without CLI or ~/.gemini
            let appSupportHome = root.appendingPathComponent("appsupport-home", isDirectory: true)
            try fm.createDirectory(
                at: appSupportHome.appendingPathComponent("Library/Application Support/Antigravity", isDirectory: true),
                withIntermediateDirectories: true
            )
            let appSupportDetected = RuntimeAvailabilityDetector.detect(
                homeDirectory: appSupportHome,
                environment: ["PATH": ""],
                includeSystemInstallLocations: false,
                codexExecutableResolved: { false },
                antigravityExecutableResolved: { false }
            )
            expect(appSupportDetected.contains(.antigravity), "RuntimeAvailabilityDetector must detect Antigravity via ~/Library/Application Support/Antigravity")

            // 10d. Permission-denied brain directory reports .permissionDenied and preserves existing cursors
            if Darwin.geteuid() != 0 {
                let deniedHome = root.appendingPathComponent("denied-home", isDirectory: true)
                let deniedAG = deniedHome.appendingPathComponent(".gemini/antigravity", isDirectory: true)
                try fm.createDirectory(at: deniedAG, withIntermediateDirectories: true)
                try fm.createDirectory(at: lockedTarget.appendingPathComponent("conv-1/.system_generated/logs", isDirectory: true), withIntermediateDirectories: true)
                try Data(fullLine.utf8).write(to: lockedTarget.appendingPathComponent("conv-1/.system_generated/logs/transcript.jsonl"))
                try fm.createSymbolicLink(at: deniedAG.appendingPathComponent("brain", isDirectory: true), withDestinationURL: lockedTarget)

                let deniedCtx = RuntimeLoadContext(
                    now: now,
                    homeDirectory: deniedHome,
                    cacheDirectory: root.appendingPathComponent("cache-denied", isDirectory: true),
                    statistics: StatisticsContext(preference: .default, now: now)
                )
                let initialSynced = try WarehouseScheduler.runBoundedSync(context: deniedCtx, deadlineSeconds: 8, mode: .dailyReconcile)
                expect(initialSynced.antigravity?.lifetimeTokens == 550, "Pre-lock Antigravity sync should ingest 550 tokens")

                // Lock directory (000) to simulate EACCES/EPERM from macOS TCC
                guard Darwin.chmod(lockedTarget.path, 0o000) == 0 else {
                    throw CocoaError(.fileWriteNoPermission)
                }
                let deniedState = AntigravitySourceRoots.inspectPrimaryAccess(home: deniedHome)
                if case .permissionDenied = deniedState {
                    // Expected
                } else {
                    failures.append("Expected .permissionDenied when brain target is chmod 000, got \(deniedState)")
                }

                // Re-running detect while brain is unreadable must NOT mark existing cursors disappeared
                let store = try WarehouseStore(directory: WarehouseStore.warehouseDirectory(context: deniedCtx))
                let known = try store.allCursorDigests()
                let det = try WarehouseChangeDetector().detect(
                    context: deniedCtx,
                    previous: WarehouseStatFingerprint(),
                    knownCursors: known,
                    mode: .dailyReconcile
                )
                expect(!det.scanComplete, "Scan must report incomplete when brain directory is unreadable")
                expect(det.disappearedPKs.isEmpty, "Unreadable brain directory must never mark existing cursors missing_preserved")
                _ = Darwin.chmod(lockedTarget.path, 0o700)
            }
        } catch {
            failures.append("Antigravity access/fallback self-test threw: \(error)")
        }

        if failures.isEmpty {
            print("antigravity self-test passed")
            return true
        }
        failures.forEach { print("antigravity self-test failed: \($0)") }
        return false
    }
}
