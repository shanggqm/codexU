import Foundation

enum AllRuntimeSummarySelfTest {
    static func run() -> Bool {
        var failures: [String] = []
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            if !condition() {
                failures.append(message)
                fputs("[FAIL] \(message)\n", stderr)
            }
        }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("codexu-all-runtime-selftest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try testRuntimeAvailabilityDetector(root: root, expect: expect)
            testAppSettingsAutoDetectAndPersistence(expect: expect)
            testAggregateQuotaSummary(expect: expect)
            try testMemoryAggregationAndP0Invariants(root: root, expect: expect)
            try testWarehouseAggregateBuilder(root: root, expect: expect)
            testHomeStatusAndPopoverHeight(expect: expect)
            testRuntimeMembershipTierResolutionAndPersistence(expect: expect)
        } catch {
            failures.append("Unhandled test exception: \(error)")
            fputs("[FAIL] Unhandled exception: \(error)\n", stderr)
        }

        if failures.isEmpty {
            print("All-runtime summary self-test passed (7 suites).")
            return true
        }
        fputs("All-runtime summary self-test failed with \(failures.count) failure(s).\n", stderr)
        return false
    }

    // MARK: - 1. RuntimeAvailabilityDetector

    private static func testRuntimeAvailabilityDetector(
        root: URL,
        expect: (@autoclosure () -> Bool, String) -> Void
    ) throws {
        let fm = FileManager.default
        let emptyHome = root.appendingPathComponent("home-empty", isDirectory: true)
        try fm.createDirectory(at: emptyHome, withIntermediateDirectories: true)

        let emptyDetected = RuntimeAvailabilityDetector.detect(
            homeDirectory: emptyHome,
            environment: [:],
            includeSystemInstallLocations: false
        )
        expect(emptyDetected.isEmpty, "Empty home with system paths disabled should detect 0 runtimes, got \(emptyDetected)")
        expect(
            RuntimeAvailabilityDetector.effectiveScopes(from: emptyDetected) == [.codex],
            "Zero detected runtimes should fall back to [.codex]"
        )

        // CODEXU_HOME_OVERRIDE should automatically suppress system install lookups
        let overrideDetected = RuntimeAvailabilityDetector.detect(
            homeDirectory: emptyHome,
            environment: ["CODEXU_HOME_OVERRIDE": emptyHome.path]
        )
        expect(overrideDetected.isEmpty, "CODEXU_HOME_OVERRIDE must isolate detection from host system installs")

        // Single runtime: Codex only
        let singleHome = root.appendingPathComponent("home-codex-only", isDirectory: true)
        try fm.createDirectory(at: singleHome.appendingPathComponent(".codex/sessions", isDirectory: true), withIntermediateDirectories: true)
        let singleDetected = RuntimeAvailabilityDetector.detect(
            homeDirectory: singleHome,
            environment: [:],
            includeSystemInstallLocations: false
        )
        expect(singleDetected == [.codex], "Codex-only home should detect [.codex], got \(singleDetected)")
        expect(
            RuntimeViewScope.availableScopes(for: singleDetected) == [.codex],
            "Single visible runtime should hide .all from availableScopes"
        )

        // Two runtimes: Codex + Claude Code
        let twoHome = root.appendingPathComponent("home-two", isDirectory: true)
        try fm.createDirectory(at: twoHome.appendingPathComponent(".codex/sessions", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: twoHome.appendingPathComponent(".claude/projects", isDirectory: true), withIntermediateDirectories: true)
        let twoDetected = RuntimeAvailabilityDetector.detect(
            homeDirectory: twoHome,
            environment: [:],
            includeSystemInstallLocations: false
        )
        expect(twoDetected == [.codex, .claudeCode], "Two-runtime home should detect [.codex, .claudeCode], got \(twoDetected)")
        expect(
            RuntimeViewScope.availableScopes(for: twoDetected) == [.all, .codex, .claudeCode],
            "Two visible runtimes should expose .all first"
        )

        // Three runtimes + CODEXU_RUNTIME_FILTER
        let threeHome = root.appendingPathComponent("home-three", isDirectory: true)
        try fm.createDirectory(at: threeHome.appendingPathComponent(".codex/sessions", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: threeHome.appendingPathComponent(".claude/projects", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: threeHome.appendingPathComponent(".gemini/antigravity/conversations", isDirectory: true), withIntermediateDirectories: true)
        let threeDetected = RuntimeAvailabilityDetector.detect(
            homeDirectory: threeHome,
            environment: [:],
            includeSystemInstallLocations: false
        )
        expect(threeDetected == [.codex, .claudeCode, .antigravity], "Three-runtime home should detect all three, got \(threeDetected)")

        let filtered = RuntimeAvailabilityDetector.detect(
            homeDirectory: threeHome,
            environment: ["CODEXU_RUNTIME_FILTER": "claude-code, antigravity"],
            includeSystemInstallLocations: false
        )
        expect(filtered == [.claudeCode, .antigravity], "CODEXU_RUNTIME_FILTER should restrict detected scopes, got \(filtered)")
    }

    // MARK: - 2. AppSettings Auto-Detect & View Scope Persistence

    private static func testAppSettingsAutoDetectAndPersistence(
        expect: (@autoclosure () -> Bool, String) -> Void
    ) {
        func makeSuite() -> (UserDefaults, String) {
            let name = "codexU.all-runtime-selftest.\(UUID().uuidString)"
            return (UserDefaults(suiteName: name)!, name)
        }

        // 0 detected -> fallback [.codex], view .codex, does NOT write visibleRuntimeScopes key
        do {
            let (defaults, name) = makeSuite()
            defer { defaults.removePersistentDomain(forName: name) }
            let settings = AppSettings(defaults: defaults, detectedRuntimeScopes: [])
            expect(settings.isAutoDetectingRuntimes, "0 detected should remain in auto-detect mode")
            expect(settings.visibleRuntimeScopes == [.codex], "0 detected should display [.codex] fallback")
            expect(settings.selectedRuntimeViewScope == .codex, "1 visible runtime should default to .codex")
            expect(defaults.object(forKey: "codexU.visibleRuntimeScopes") == nil, "Auto-detect init must NOT persist codexU.visibleRuntimeScopes")
        }

        // 2 detected -> auto-detect mode, defaults to .all, refresh expands without persisting custom key
        do {
            let (defaults, name) = makeSuite()
            defer { defaults.removePersistentDomain(forName: name) }
            let settings = AppSettings(defaults: defaults, detectedRuntimeScopes: [.codex, .claudeCode])
            expect(settings.isAutoDetectingRuntimes, "2 detected should start in auto-detect mode")
            expect(settings.visibleRuntimeScopes == [.codex, .claudeCode], "Visible scopes should mirror detected runtimes")
            expect(settings.selectedRuntimeViewScope == .all, "Multi-runtime default without saved preference should be .all")
            expect(defaults.object(forKey: "codexU.visibleRuntimeScopes") == nil, "Auto-detect must keep custom key absent")

            settings.refreshDetectedRuntimeScopes([.codex, .claudeCode, .antigravity])
            expect(settings.visibleRuntimeScopes == [.codex, .claudeCode, .antigravity], "Auto-detect refresh should pick up newly installed Antigravity")
            expect(settings.isAutoDetectingRuntimes, "Refresh should keep auto-detect mode enabled")
            expect(defaults.object(forKey: "codexU.visibleRuntimeScopes") == nil, "Refresh must not freeze visibleRuntimeScopes into defaults")

            // Manual toggle switches to custom mode & persists
            let hidAntigravity = settings.setRuntime(.antigravity, visible: false)
            expect(hidAntigravity, "Hiding Antigravity when 3 are visible should succeed")
            expect(!settings.isAutoDetectingRuntimes, "Manual toggle should leave auto-detect mode")
            expect(settings.visibleRuntimeScopes == [.codex, .claudeCode], "Manual toggle should update visible scopes")
            expect(defaults.array(forKey: "codexU.visibleRuntimeScopes") != nil, "Manual toggle should persist custom visibleRuntimeScopes")

            // Subsequent auto-detect refresh must not override custom selection
            settings.refreshDetectedRuntimeScopes([.codex, .claudeCode, .antigravity])
            expect(settings.visibleRuntimeScopes == [.codex, .claudeCode], "Custom visible scopes must survive auto-detect refresh")

            // Persist selected view scope (.claudeCode) & reload
            settings.persistSelectedRuntimeViewScope(.claudeCode)
            let reloaded = AppSettings(defaults: defaults, detectedRuntimeScopes: [.codex, .claudeCode, .antigravity])
            expect(!reloaded.isAutoDetectingRuntimes, "Reloaded settings should remember custom mode")
            expect(reloaded.visibleRuntimeScopes == [.codex, .claudeCode], "Reloaded settings should keep custom scopes")
            expect(reloaded.selectedRuntimeViewScope == .claudeCode, "Reloaded settings should restore persisted view scope")

            // Hide .claudeCode -> only .codex remains -> view reconciles to .codex, cannot hide last runtime
            expect(reloaded.setRuntime(.claudeCode, visible: false), "Hiding second-to-last runtime should succeed")
            expect(reloaded.selectedRuntimeViewScope == .codex, "Hiding active runtime leaving 1 should reconcile to sole runtime")
            expect(!reloaded.setRuntime(.codex, visible: false), "Must refuse hiding the final visible runtime")

            // Reset back to auto-detect
            reloaded.resetVisibleRuntimesToAutoDetect()
            expect(reloaded.isAutoDetectingRuntimes, "Reset should re-enable auto-detect mode")
            expect(defaults.object(forKey: "codexU.visibleRuntimeScopes") == nil, "Reset should clear custom visibleRuntimeScopes key")
            expect(reloaded.visibleRuntimeScopes == [.codex, .claudeCode, .antigravity], "Reset should restore all detected scopes")
        }
    }

    // MARK: - 3. AggregateQuotaSummary

    private static func testAggregateQuotaSummary(
        expect: (@autoclosure () -> Bool, String) -> Void
    ) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let codexSnap = UsageSnapshot(
            refreshedAt: now,
            account: nil,
            limitId: "codex",
            limitName: "Codex",
            quotaReadSucceeded: true,
            fiveHourQuota: RateWindow(usedPercent: 28, windowDurationMins: 300, resetsAt: now.addingTimeInterval(3600)),
            sevenDayQuota: RateWindow(usedPercent: 40, windowDurationMins: 10_080, resetsAt: now.addingTimeInterval(86_400)),
            monthlyQuota: nil,
            credits: nil,
            cloudLifetimeTokens: nil,
            local: nil,
            taskBoard: nil,
            messages: []
        )
        let claudeSnap = UsageSnapshot(
            refreshedAt: now,
            account: nil,
            limitId: "claude-code",
            limitName: "Claude Code",
            quotaReadSucceeded: true,
            fiveHourQuota: RateWindow(usedPercent: 60, windowDurationMins: 300, resetsAt: now.addingTimeInterval(1800)),
            sevenDayQuota: RateWindow(usedPercent: 15, windowDurationMins: 10_080, resetsAt: now.addingTimeInterval(172_800)),
            monthlyQuota: nil,
            credits: nil,
            cloudLifetimeTokens: nil,
            local: nil,
            taskBoard: nil,
            messages: []
        )
        let agPrimary = QuotaGroupSnapshot(
            id: "primary",
            name: "Gemini",
            isPrimary: true,
            fiveHourQuota: RateWindow(usedPercent: 45, windowDurationMins: 300, resetsAt: now.addingTimeInterval(7200)),
            sevenDayQuota: nil,
            modelSummary: "Gemini 3"
        )
        let agSecondary = QuotaGroupSnapshot(
            id: "third-party",
            name: "Claude / GPT",
            isPrimary: false,
            fiveHourQuota: RateWindow(usedPercent: 82, windowDurationMins: 300, resetsAt: now.addingTimeInterval(900)),
            sevenDayQuota: nil,
            modelSummary: "Claude"
        )
        let agSnap = UsageSnapshot(
            refreshedAt: now,
            account: nil,
            limitId: "antigravity",
            limitName: "Antigravity",
            quotaReadSucceeded: true,
            fiveHourQuota: agPrimary.fiveHourQuota,
            sevenDayQuota: nil,
            monthlyQuota: nil,
            credits: nil,
            cloudLifetimeTokens: nil,
            local: nil,
            taskBoard: nil,
            messages: [],
            quotaGroups: [agPrimary, agSecondary]
        )

        let runtimes = [
            RuntimeUsageSnapshot(scope: .codex, snapshot: codexSnap, status: .available, quotaSourceLabel: "live", usageSourceLabel: "local"),
            RuntimeUsageSnapshot(scope: .claudeCode, snapshot: claudeSnap, status: .available, quotaSourceLabel: "live", usageSourceLabel: "local"),
            RuntimeUsageSnapshot(scope: .antigravity, snapshot: agSnap, status: .available, quotaSourceLabel: "live", usageSourceLabel: "local")
        ]
        let summary = AggregateQuotaSummary.build(from: runtimes, visibleScopes: [.codex, .claudeCode, .antigravity], now: now)
        expect(summary.rows.count == 3, "Summary should keep all 3 visible rows")
        expect(summary.availableQuotaCount == 3, "All 3 runtimes have available quota")
        expect(summary.lowestFiveHour?.remainingPercent == 18, "Lowest 5h remaining must include Antigravity 3P secondary group (18%)")
        expect(summary.lowestSevenDay?.remainingPercent == 60, "Lowest 7d remaining should be Codex 60%")
        expect(summary.bottleneck?.scope == .antigravity, "Bottleneck scope should be Antigravity")
        expect(summary.bottleneck?.groupName == "Claude / GPT", "Bottleneck groupName should point to secondary group")
        expect(summary.earliestResetAt == now.addingTimeInterval(900), "Earliest future reset should be +900s")
        expect(summary.rows.last?.secondaryGroupSummary == "3P 18%", "Antigravity row should expose secondary 3P summary")
        expect(!summary.allAuthoritativelyUnlimited, "Summary with limited windows must not be all-unlimited")
        expect(summary.aggregateStatus == .available, "Aggregate status should be .available")

        // Mixed authoritative unlimited + limited
        let unlimitedSnap = UsageSnapshot(
            refreshedAt: now, account: nil, limitId: "codex", limitName: "Codex",
            quotaReadSucceeded: true, fiveHourQuota: nil, sevenDayQuota: nil, monthlyQuota: nil,
            credits: nil, cloudLifetimeTokens: nil, local: nil, taskBoard: nil, messages: []
        )
        let mixed = AggregateQuotaSummary.build(
            from: [
                RuntimeUsageSnapshot(scope: .codex, snapshot: unlimitedSnap, status: .available, quotaSourceLabel: "live", usageSourceLabel: "local"),
                RuntimeUsageSnapshot(scope: .claudeCode, snapshot: claudeSnap, status: .available, quotaSourceLabel: "live", usageSourceLabel: "local")
            ],
            visibleScopes: [.codex, .claudeCode],
            now: now
        )
        expect(mixed.rows[0].isAuthoritativelyUnlimited, "Codex row with quotaReadSucceeded and no windows should be authoritatively unlimited")
        expect(mixed.availableQuotaCount == 2, "Unlimited runtime counts as quota-available")
        expect(!mixed.allAuthoritativelyUnlimited, "Mixed unlimited + limited must not mark allAuthoritativelyUnlimited")
        expect(mixed.lowestFiveHour?.remainingPercent == 40, "Unlimited runtime must not drag down bottleneck")

        // All authoritatively unlimited
        let allUnlimited = AggregateQuotaSummary.build(
            from: [
                RuntimeUsageSnapshot(scope: .codex, snapshot: unlimitedSnap, status: .available, quotaSourceLabel: "live", usageSourceLabel: "local"),
                RuntimeUsageSnapshot(scope: .claudeCode, snapshot: unlimitedSnap, status: .available, quotaSourceLabel: "live", usageSourceLabel: "local")
            ],
            visibleScopes: [.codex, .claudeCode],
            now: now
        )
        expect(allUnlimited.allAuthoritativelyUnlimited, "All unlimited runtimes should set allAuthoritativelyUnlimited = true")
        expect(allUnlimited.bottleneck == nil, "All unlimited runtimes should have nil bottleneck")

        // Compact percent formatting including <1%
        expect(formatQuotaCompactPercent(0.4) == "<1%", "0.4% should render as <1%")
        expect(formatQuotaCompactPercent(0.0) == "0%", "0.0% should render as 0%")
        expect(formatQuotaCompactPercent(99.6) == "100%", "99.6% should round to 100%")
        expect(formatQuotaCompactPercent(nil) == "--", "nil should render as --")
    }

    // MARK: - 4. Memory Aggregation, Conservation & P0-1 Regression

    private static func testMemoryAggregationAndP0Invariants(
        root: URL,
        expect: (@autoclosure () -> Bool, String) -> Void
    ) throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let stats = StatisticsContext(preference: .default, now: now)
        let todayStart = stats.startOfDay(for: now)
        let yesterdayStart = stats.calendar.date(byAdding: .day, value: -1, to: todayStart)!
        let todayKey = stats.dayKey(for: todayStart)
        let yesterdayKey = stats.dayKey(for: yesterdayStart)

        func makePriced(tokens: Int64, cost: Double, ref: Bool) -> PricedTokenUsage {
            PricedTokenUsage(
                tokens: TokenBreakdown(
                    inputTokens: tokens / 2,
                    cachedInputTokens: 0,
                    cacheWriteInputTokens: 0,
                    outputTokens: tokens - (tokens / 2),
                    reasoningOutputTokens: 0,
                    totalTokens: tokens
                ),
                estimatedCostUSD: cost,
                usesReferencePricing: ref
            )
        }

        // Real directory + symlink for Skill deduplication test
        let realSkillDir = root.appendingPathComponent("real-skill", isDirectory: true)
        try FileManager.default.createDirectory(at: realSkillDir, withIntermediateDirectories: true)
        let realSkillFile = realSkillDir.appendingPathComponent("SKILL.md")
        try "# Test Skill".write(to: realSkillFile, atomically: true, encoding: .utf8)
        let symlinkSkillDir = root.appendingPathComponent("link-skill", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkSkillDir, withDestinationURL: realSkillDir)
        let symlinkSkillFile = symlinkSkillDir.appendingPathComponent("SKILL.md")

        let codexToday = makePriced(tokens: 1_000, cost: 0.12, ref: false)
        let codexYesterday = makePriced(tokens: 2_000, cost: 0.24, ref: false)
        let codexTotal = makePriced(tokens: 3_000, cost: 0.36, ref: false)
        let codexTrend = CodexUsageReader().archivedTrend(
            days: [todayKey: codexToday, yesterdayKey: codexYesterday],
            statistics: stats,
            models: ["gpt-5.4": [todayKey: codexToday, yesterdayKey: codexYesterday]],
            names: ["gpt-5.4": "gpt-5.4"]
        )
        let codexLocal = LocalUsage(
            lifetimeTokens: 3_000,
            todayTokens: 1_000,
            sevenDayTokens: 3_000,
            threadCount: 2,
            lastUpdatedAt: now,
            dailyBuckets: [],
            recentThreads: [],
            detailedUsage: DetailedUsage(
                today: codexToday, sevenDay: codexTotal, month: codexTotal, lifetime: codexTotal,
                parsedFileCount: 2, tokenEventCount: 10
            ),
            usageTrend: codexTrend,
            inferencePerformance: nil,
            projectBoard: ProjectBoard(
                recentProjects: [
                    ProjectUsage(id: "/Users/dev/app/", name: "app", fullPath: "/Users/dev/app/", tokens: 1_000, estimatedCostUSD: 0.12, threadCount: 1, lastActiveAt: now, sourceQuality: .detailed)
                ],
                allProjects: [
                    ProjectUsage(id: "/Users/dev/app/", name: "app", fullPath: "/Users/dev/app/", tokens: 2_500, estimatedCostUSD: 0.30, threadCount: 2, lastActiveAt: now, sourceQuality: .detailed),
                    ProjectUsage(id: "/Users/dev/old", name: "old", fullPath: "/Users/dev/old", tokens: 500, estimatedCostUSD: 0.06, threadCount: 1, lastActiveAt: yesterdayStart, sourceQuality: .detailed)
                ]
            ),
            toolUsages: [ToolUsage(id: "bash", name: "bash", category: "shell", callCount: 4, estimatedTokens: 400, estimatedCostUSD: 0.04)],
            skillUsages: [SkillUsage(id: "s1", name: "demo-skill", path: realSkillFile.path, sourceLabel: "Codex", loadCount: 3, threadCount: 2, staticTokenEstimate: 120, staticByteCount: 480, lastLoadedAt: yesterdayStart)]
        )

        // Claude Code: intentionally nil modelTrends (simulates T0 restored trend without model breakdown) + catalog pricing (ref = false)
        let claudeToday = makePriced(tokens: 4_000, cost: 0.48, ref: false)
        let claudeTrendRaw = CodexUsageReader().archivedTrend(
            days: [todayKey: claudeToday],
            statistics: stats,
            models: [:],
            names: [:]
        )
        let claudeTrend = UsageTrend(
            dayBuckets: claudeTrendRaw.dayBuckets,
            heatmapWeeks: claudeTrendRaw.heatmapWeeks,
            heatmapThresholds: claudeTrendRaw.heatmapThresholds,
            summary: claudeTrendRaw.summary,
            modelTrends: nil,
            month: claudeTrendRaw.month,
            projectedMonthCostUSD: claudeTrendRaw.projectedMonthCostUSD,
            activeDayCount: claudeTrendRaw.activeDayCount,
            sourceQuality: .detailed
        )
        let claudeLocal = LocalUsage(
            lifetimeTokens: 4_000,
            todayTokens: 4_000,
            sevenDayTokens: 4_000,
            threadCount: 1,
            lastUpdatedAt: now,
            dailyBuckets: [],
            recentThreads: [],
            detailedUsage: DetailedUsage(
                today: claudeToday, sevenDay: claudeToday, month: claudeToday, lifetime: claudeToday,
                parsedFileCount: 1, tokenEventCount: 5
            ),
            usageTrend: claudeTrend,
            inferencePerformance: nil,
            projectBoard: ProjectBoard(
                recentProjects: [
                    ProjectUsage(id: "/Users/dev/app", name: "app", fullPath: "/Users/dev/app", tokens: 4_000, estimatedCostUSD: 0.48, threadCount: 3, lastActiveAt: now.addingTimeInterval(60), sourceQuality: .detailed)
                ],
                allProjects: [
                    ProjectUsage(id: "/Users/dev/app", name: "app", fullPath: "/Users/dev/app", tokens: 4_000, estimatedCostUSD: 0.48, threadCount: 3, lastActiveAt: now.addingTimeInterval(60), sourceQuality: .detailed)
                ]
            ),
            toolUsages: [ToolUsage(id: "bash", name: "bash", category: "shell", callCount: 6, estimatedTokens: 600, estimatedCostUSD: 0.06)],
            skillUsages: [SkillUsage(id: "s2", name: "demo-skill", path: symlinkSkillFile.path, sourceLabel: "Claude Code", loadCount: 2, threadCount: 1, staticTokenEstimate: 120, staticByteCount: 480, lastLoadedAt: now)]
        )

        // Antigravity: usesReferencePricing = true
        let agToday = makePriced(tokens: 500, cost: 0.05, ref: true)
        let agTrend = CodexUsageReader().archivedTrend(
            days: [todayKey: agToday],
            statistics: stats,
            models: ["gemini-3-pro-high": [todayKey: agToday]],
            names: ["gemini-3-pro-high": "gemini-3-pro-high"]
        )
        let agLocal = LocalUsage(
            lifetimeTokens: 500,
            todayTokens: 500,
            sevenDayTokens: 500,
            threadCount: 1,
            lastUpdatedAt: now,
            dailyBuckets: [],
            recentThreads: [],
            detailedUsage: DetailedUsage(
                today: agToday, sevenDay: agToday, month: agToday, lifetime: agToday,
                parsedFileCount: 1, tokenEventCount: 2
            ),
            usageTrend: agTrend,
            inferencePerformance: nil,
            projectBoard: nil,
            toolUsages: [],
            skillUsages: []
        )

        func makeTask(_ id: String, source: TaskSourceKind, updated: Date) -> TaskItem {
            TaskItem(
                id: id, code: id, title: id, detail: "detail", chip: "chip",
                updatedAt: updated, tokens: 100, kind: .active,
                sourceKind: source, displayState: .running, stateBasis: .explicit
            )
        }
        let codexTasks = TaskBoard(refreshedAt: now, columns: [
            TaskColumn(id: .active, title: "active", count: 5, items: (0..<5).map { makeTask("c-\($0)", source: .codexThread, updated: now.addingTimeInterval(Double(-$0 * 10))) }),
            TaskColumn(id: .pending, title: "pending", count: 1, items: []),
            TaskColumn(id: .scheduled, title: "scheduled", count: 0, items: []),
            TaskColumn(id: .done, title: "done", count: 2, items: [])
        ])
        let claudeTasks = TaskBoard(refreshedAt: now, columns: [
            TaskColumn(id: .active, title: "active", count: 4, items: (0..<4).map { makeTask("cl-\($0)", source: .claudeTask, updated: now.addingTimeInterval(Double(-$0 * 10 - 5))) }),
            TaskColumn(id: .pending, title: "pending", count: 2, items: []),
            TaskColumn(id: .scheduled, title: "scheduled", count: 0, items: []),
            TaskColumn(id: .done, title: "done", count: 1, items: [])
        ])

        let codexRT = RuntimeUsageSnapshot(
            scope: .codex,
            snapshot: UsageSnapshot(refreshedAt: now, account: nil, limitId: nil, limitName: nil, quotaReadSucceeded: false, fiveHourQuota: nil, sevenDayQuota: nil, monthlyQuota: nil, credits: nil, cloudLifetimeTokens: nil, local: codexLocal, taskBoard: codexTasks, messages: []),
            status: .localOnly, quotaSourceLabel: "", usageSourceLabel: ""
        )
        let claudeRT = RuntimeUsageSnapshot(
            scope: .claudeCode,
            snapshot: UsageSnapshot(refreshedAt: now, account: nil, limitId: nil, limitName: nil, quotaReadSucceeded: false, fiveHourQuota: nil, sevenDayQuota: nil, monthlyQuota: nil, credits: nil, cloudLifetimeTokens: nil, local: claudeLocal, taskBoard: claudeTasks, messages: []),
            status: .localOnly, quotaSourceLabel: "", usageSourceLabel: ""
        )
        let agRT = RuntimeUsageSnapshot(
            scope: .antigravity,
            snapshot: UsageSnapshot(refreshedAt: now, account: nil, limitId: nil, limitName: nil, quotaReadSucceeded: false, fiveHourQuota: nil, sevenDayQuota: nil, monthlyQuota: nil, credits: nil, cloudLifetimeTokens: nil, local: agLocal, taskBoard: nil, messages: []),
            status: .localOnly, quotaSourceLabel: "", usageSourceLabel: ""
        )

        let aggregator = AgentUsageAggregator()

        // A. Catalog-only (Codex + Claude) P0-1 regression + conservation
        let twoAgg = aggregator.aggregate([codexRT, claudeRT, agRT], scopes: [.codex, .claudeCode], at: now, statistics: stats)
        expect(twoAgg.local?.todayTokens == 5_000, "Codex+Claude todayTokens should be 5000, got \(String(describing: twoAgg.local?.todayTokens))")
        expect(twoAgg.local?.lifetimeTokens == 7_000, "Codex+Claude lifetimeTokens should be 7000")
        expect(twoAgg.local?.detailedUsage?.today.usesReferencePricing == false, "Catalog-only aggregate must keep usesReferencePricing == false")
        expect(abs((twoAgg.local?.detailedUsage?.today.estimatedCostUSD ?? 0) - 0.60) < 0.0001, "Exact cost sum should be $0.60")

        if let trend = twoAgg.local?.usageTrend {
            let modelSeries = ModelUsageAreaSeriesBuilder.build(from: trend)
            expect(modelSeries.contains(where: { $0.id == "runtime-unattributed:claude-code" }), "T0 nil-modelTrends runtime should emit synthetic unattributed series")
            expect(modelSeries.allSatisfy { !$0.usesReferencePricing }, "P0-1 regression: synthetic unattributed series for catalog-priced Claude must NOT flip usesReferencePricing to true")

            let totalToday: Int64 = trend.dayBuckets.first(where: { $0.id == todayKey })?.tokens ?? 0
            var sumModelToday: Int64 = 0
            for series in modelSeries {
                sumModelToday += series.dayBuckets.first(where: { $0.id == todayKey })?.tokens ?? 0
            }
            expect(sumModelToday == totalToday && totalToday == 5_000, "Daily conservation invariant failed for model view: sum=\(sumModelToday), total=\(totalToday)")

            // By-runtime comparison series P0-1 regression & conservation
            let runtimeComparisonTrends: [ModelUsageTrend] = [codexRT, claudeRT].compactMap { rt in
                guard let t = rt.snapshot.local?.usageTrend else { return nil }
                return ModelUsageTrend(
                    id: "runtime:\(rt.scope.runtimeId)",
                    model: rt.scope.displayName,
                    dayBuckets: t.dayBuckets,
                    summary: t.summary,
                    activeDayCount: t.activeDayCount
                )
            }
            let runtimeSeries = ModelUsageAreaSeriesBuilder.build(
                modelTrends: runtimeComparisonTrends,
                dateBuckets: trend.dayBuckets,
                sourceQuality: trend.sourceQuality
            )
            expect(runtimeSeries.count == 2, "By-runtime mode should produce 2 series for Codex+Claude")
            expect(runtimeSeries.allSatisfy { !$0.usesReferencePricing }, "P0-1 regression: by-runtime series ('Codex', 'Claude Code') must NOT trigger false reference-pricing warning")
            var sumRuntimeToday: Int64 = 0
            for series in runtimeSeries {
                sumRuntimeToday += series.dayBuckets.first(where: { $0.id == todayKey })?.tokens ?? 0
            }
            expect(sumRuntimeToday == totalToday, "Daily conservation invariant failed for runtime view: sum=\(sumRuntimeToday), total=\(totalToday)")
        } else {
            expect(false, "Aggregate usageTrend must not be nil")
        }

        // B. Reference pricing propagates when Antigravity included
        let threeAgg = aggregator.aggregate([codexRT, claudeRT, agRT], scopes: [.codex, .claudeCode, .antigravity], at: now, statistics: stats)
        expect(threeAgg.local?.todayTokens == 5_500, "3-runtime todayTokens should be 5500")
        expect(threeAgg.local?.detailedUsage?.today.usesReferencePricing == true, "Reference-priced Antigravity should propagate usesReferencePricing == true")

        // C. Project board independent recent vs all + canonical path merge
        if let pb = twoAgg.local?.projectBoard {
            expect(pb.recentProjects.count == 1, "Recent projects should merge trailing-slash '/Users/dev/app/' and '/Users/dev/app' into 1 item")
            expect(pb.recentProjects.first?.tokens == 5_000, "Merged recent project tokens should be 5000")
            expect(pb.recentProjects.first?.threadCount == 4, "Merged recent project threadCount should sum to 4")
            expect(pb.allProjects.count == 2, "All projects should independently keep historical '/Users/dev/old' alongside '/Users/dev/app'")
            expect(pb.allProjects.first(where: { $0.id == "/Users/dev/app" })?.tokens == 6_500, "All-time merged project tokens should be 6500")
        } else {
            expect(false, "Aggregate projectBoard must not be nil")
        }

        // D. Skill symlink deduplication + Tool sum
        expect(twoAgg.local?.toolUsages.first(where: { $0.id == "bash" })?.callCount == 10, "Merged bash tool callCount should be 10")
        expect(twoAgg.local?.skillUsages.count == 1, "Symlinked skill paths should deduplicate into 1 SkillUsage, got \(twoAgg.local?.skillUsages.count ?? 0)")
        if let skill = twoAgg.local?.skillUsages.first {
            expect(skill.loadCount == 5, "Merged skill loadCount should be 5")
            expect(skill.threadCount == 3, "Merged skill threadCount should be 3")
            expect(skill.sourceLabel.contains("Codex") && skill.sourceLabel.contains("Claude Code"), "Merged skill sourceLabel should combine both runtimes, got '\(skill.sourceLabel)'")
        }

        // E. TaskBoard merge across runtimes
        if let tb = twoAgg.taskBoard {
            let active = tb.columns.first(where: { $0.id == TaskColumnKind.active })
            let pending = tb.columns.first(where: { $0.id == TaskColumnKind.pending })
            expect(active?.count == 9, "Active column count should sum 5+4=9, got \(String(describing: active?.count))")
            expect(active?.items.count == 6, "Active column items should cap at 6")
            expect(active?.items.first?.sourceKind.runtimeScope == .codex, "Most recent active item should be c-0 from Codex")
            expect(active?.items.dropFirst().first?.sourceKind.runtimeScope == .claudeCode, "Second most recent active item should be cl-0 from Claude Code")
            expect(pending?.count == 3, "Pending column count should sum 1+2=3")
        } else {
            expect(false, "Aggregate taskBoard must not be nil")
        }
    }

    // MARK: - 5. WarehouseViewBuilder.buildAggregateLocalUsage

    private static func testWarehouseAggregateBuilder(
        root: URL,
        expect: (@autoclosure () -> Bool, String) -> Void
    ) throws {
        let whDir = root.appendingPathComponent("warehouse-agg-test", isDirectory: true)
        let store = try WarehouseStore(directory: whDir)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let stats = StatisticsContext(preference: .default, now: now)
        let bucket = Int64(now.timeIntervalSince1970) / 900
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)

        try store.transaction {
            func insertSource(pk: Int64, runtime: String, logicalID: String, model: String, projectKey: String, input: Int64, output: Int64) throws {
                try store.execute("""
                INSERT INTO source_cursor (source_pk, runtime, logical_id, file_format, status, saw_token_event, raw_token_event_count, last_parsed_at_ms)
                VALUES (?, ?, ?, 'jsonl', 'complete', 1, 1, ?)
                """, [.integer(pk), .text(runtime), .text(logicalID), .integer(nowMs)])
                try store.execute("""
                INSERT INTO dws_source_usage_15m (
                    source_pk, runtime, utc_15m_bucket, model, service_tier, is_long_context,
                    project_key, project_name,
                    input_tokens, cached_input_tokens, cache_write_tokens,
                    output_tokens, reasoning_output_tokens, total_tokens,
                    billable_cached_tokens, billable_cache_write_tokens,
                    event_count, last_active_ms
                ) VALUES (?, ?, ?, ?, 'default', 0, ?, 'codexU', ?, 0, 0, ?, 0, ?, 0, 0, 1, ?)
                """, [
                    .integer(pk), .text(runtime), .integer(bucket), .text(model), .text(projectKey),
                    .integer(input), .integer(output), .integer(input + output), .integer(nowMs)
                ])
            }

            try insertSource(pk: 1, runtime: "codex", logicalID: "c1", model: "gpt-5.4", projectKey: "/repo/codexU/", input: 1000, output: 500)
            try insertSource(pk: 2, runtime: "claude-code", logicalID: "cl1", model: "claude-sonnet-4-6", projectKey: "/repo/codexU", input: 2000, output: 1000)
            try insertSource(pk: 3, runtime: "antigravity", logicalID: "ag1", model: "gemini-3-pro-high", projectKey: "/repo/other", input: 400, output: 100)
        }

        let context = RuntimeLoadContext(
            now: now,
            homeDirectory: root,
            cacheDirectory: root.appendingPathComponent("cache", isDirectory: true),
            statistics: stats
        )
        let builder = WarehouseViewBuilder(store: store)
        let codex = try builder.buildLocalUsage(scope: .codex, context: context, projectPathByKey: [:], isTodayPending: false).local
        let claude = try builder.buildLocalUsage(scope: .claudeCode, context: context, projectPathByKey: [:], isTodayPending: false).local
        let ag = try builder.buildLocalUsage(scope: .antigravity, context: context, projectPathByKey: [:], isTodayPending: false).local

        var perRuntime: [RuntimeScope: LocalUsage] = [:]
        if let codex { perRuntime[.codex] = codex }
        if let claude { perRuntime[.claudeCode] = claude }
        if let ag { perRuntime[.antigravity] = ag }

        let aggAll = try builder.buildAggregateLocalUsage(
            scopes: [.codex, .claudeCode, .antigravity],
            perRuntimeLocals: perRuntime,
            context: context,
            projectPathByKey: [:],
            isTodayPending: false
        )
        expect(aggAll != nil, "Warehouse aggregate build must return non-nil LocalUsage")
        expect(aggAll?.todayTokens == 5_000, "Warehouse 3-runtime todayTokens should be 1500+3000+500=5000, got \(String(describing: aggAll?.todayTokens))")
        expect(aggAll?.usageTrend?.sourceQuality == .detailed, "P1-1: DB-backed runtimes must keep sourceQuality == .detailed")

        let models = Set(aggAll?.usageTrend?.modelTrends?.compactMap(\.model) ?? [])
        expect(models.contains("gpt-5.4") && models.contains("claude-sonnet-4-6") && models.contains("gemini-3-pro-high"),
               "Warehouse aggregate modelTrends must include all 3 runtimes including Claude Code; got \(models)")
        expect(aggAll?.projectBoard?.recentProjects.first(where: { $0.id == "/repo/codexU" })?.tokens == 4_500,
               "Warehouse aggregate must canonicalize '/repo/codexU/' and '/repo/codexU' into 4500 tokens")

        // Subset scopes [.codex, .claudeCode] excludes Antigravity
        let aggTwo = try builder.buildAggregateLocalUsage(
            scopes: [.codex, .claudeCode],
            perRuntimeLocals: perRuntime,
            context: context,
            projectPathByKey: [:],
            isTodayPending: false
        )
        expect(aggTwo?.todayTokens == 4_500, "2-scope warehouse aggregate must exclude hidden Antigravity")

        // isTodayPending zeroes today symmetrically
        let aggPending = try builder.buildAggregateLocalUsage(
            scopes: [.codex, .claudeCode],
            perRuntimeLocals: perRuntime,
            context: context,
            projectPathByKey: [:],
            isTodayPending: true
        )
        expect(aggPending?.todayTokens == 0 && aggPending?.detailedUsage?.today.tokens.visibleTotalTokens == 0,
               "isTodayPending == true must zero aggregate todayTokens symmetrically")
        expect(aggPending?.isTodayPending == true, "isTodayPending flag should propagate")
    }

    // MARK: - 6. HomeLoadStatus.aggregate & Popover Height

    private static func testHomeStatusAndPopoverHeight(
        expect: (@autoclosure () -> Bool, String) -> Void
    ) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let ready = HomeLoadStatus(phase: .ready, observedAt: now, hasDetails: true)
        let unavailable = HomeLoadStatus(phase: .unavailable)
        let refreshing = HomeLoadStatus(phase: .refreshing, observedAt: now)

        let aggReady = HomeLoadStatus.aggregate([ready, unavailable])
        expect(aggReady.phase == .ready, "Ready + unavailable must resolve to .ready (never blocked by unavailable runtime)")
        expect(aggReady.hasDetails, "hasDetails should be true if any runtime has details")

        let aggRefreshing = HomeLoadStatus.aggregate([ready, refreshing])
        expect(aggRefreshing.phase == .refreshing, "Ready + refreshing should resolve to .refreshing")

        let aggUnavailable = HomeLoadStatus.aggregate([unavailable, unavailable])
        expect(aggUnavailable.phase == .unavailable, "All unavailable must resolve to .unavailable")

        let baseTwo = runtimeStatusPopoverHeight(for: 2, hasAttention: false)
        let withAllTwo = runtimeStatusPopoverHeight(for: 2, hasAttention: false, showsAllSummaryStrip: true)
        expect(withAllTwo - baseTwo == 65, "showsAllSummaryStrip should add exactly 65pt to popover height")
    }

    // MARK: - 7. RuntimeMembershipTier Resolution & Persistence

    private static func testRuntimeMembershipTierResolutionAndPersistence(
        expect: (@autoclosure () -> Bool, String) -> Void
    ) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func makeRuntime(
            scope: RuntimeScope,
            account: AccountInfo?,
            quotaReadSucceeded: Bool = true,
            fiveHour: RateWindow? = nil,
            sevenDay: RateWindow? = nil
        ) -> RuntimeUsageSnapshot {
            RuntimeUsageSnapshot(
                scope: scope,
                snapshot: UsageSnapshot(
                    refreshedAt: now,
                    account: account,
                    limitId: scope.runtimeId,
                    limitName: scope.displayName,
                    quotaReadSucceeded: quotaReadSucceeded,
                    fiveHourQuota: fiveHour,
                    sevenDayQuota: sevenDay,
                    monthlyQuota: nil,
                    credits: nil,
                    cloudLifetimeTokens: nil,
                    local: nil,
                    taskBoard: nil,
                    messages: []
                ),
                status: .available,
                quotaSourceLabel: "test",
                usageSourceLabel: "test"
            )
        }

        // Cross-platform tier level separation: Codex "pro" ($200 flagship) vs Claude "pro" ($20 standard)
        let codexProSnap = makeRuntime(scope: .codex, account: AccountInfo(type: "chatgpt", planType: "pro", emailPresent: true))
        let codexPro = RuntimeMembershipTierResolver.resolve(
            scope: .codex,
            runtimeSnapshot: codexProSnap,
            manualOverride: nil,
            language: .zh
        )
        expect(codexPro.visualLevel == .flagship && codexPro.shortLabel == "PRO" && codexPro.source == .official,
               "Codex official 'pro' must resolve to .flagship PRO")

        let codexApiSnap = makeRuntime(scope: .codex, account: AccountInfo(type: "apiKey", planType: nil, emailPresent: false))
        let codexApi = RuntimeMembershipTierResolver.resolve(
            scope: .codex,
            runtimeSnapshot: codexApiSnap,
            manualOverride: nil,
            language: .en
        )
        expect(codexApi.visualLevel == .metered && codexApi.shortLabel == "API" && codexApi.source == .official,
               "Codex apiKey must resolve to .metered API")

        let claudePlaceholder = makeRuntime(scope: .claudeCode, account: AccountInfo(type: "local", planType: "Claude Code", emailPresent: false))
        let claudeAuto = RuntimeMembershipTierResolver.resolve(
            scope: .claudeCode,
            runtimeSnapshot: claudePlaceholder,
            manualOverride: nil,
            language: .zh
        )
        expect(claudeAuto.visualLevel == .unclassified && !claudeAuto.hasVisibleBadge && claudeAuto.source == .unavailable,
               "Claude Code legacy placeholder must stay unclassified rather than fabricating a tier")

        let claudeProManual = RuntimeMembershipTierResolver.resolve(
            scope: .claudeCode,
            runtimeSnapshot: claudePlaceholder,
            manualOverride: .claudePro,
            language: .zh
        )
        expect(claudeProManual.visualLevel == .standard && claudeProManual.shortLabel == "PRO" && claudeProManual.source == .manual,
               "Claude Pro ($20) must map to .standard rather than .flagship")

        let agyPaidSnap = makeRuntime(
            scope: .antigravity,
            account: AccountInfo(type: "google", planType: "Antigravity", emailPresent: false),
            quotaReadSucceeded: true,
            fiveHour: RateWindow(usedPercent: 10, windowDurationMins: 300, resetsAt: nil),
            sevenDay: RateWindow(usedPercent: 5, windowDurationMins: 10_080, resetsAt: nil)
        )
        let agyInferred = RuntimeMembershipTierResolver.resolve(
            scope: .antigravity,
            runtimeSnapshot: agyPaidSnap,
            manualOverride: nil,
            language: .en
        )
        expect(agyInferred.visualLevel == .standard && agyInferred.shortLabel == "PAID" && agyInferred.source == .inferred,
               "Antigravity 5h+7d consumer quota should infer paid tier honestly")

        let agyWorkspaceSnap = makeRuntime(
            scope: .antigravity,
            account: AccountInfo(type: "workspace_or_no_buckets", planType: "workspace_or_no_buckets", emailPresent: false),
            quotaReadSucceeded: true
        )
        let agyWs = RuntimeMembershipTierResolver.resolve(
            scope: .antigravity,
            runtimeSnapshot: agyWorkspaceSnap,
            manualOverride: nil,
            language: .zh
        )
        expect(agyWs.visualLevel == .organization && agyWs.shortLabel == "WS" && agyWs.source == .inferred,
               "Antigravity workspace_or_no_buckets should infer .organization WS")

        // AppSettings override persistence + cross-scope guard
        let suiteName = "codexU.test.membershipTier.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let s1 = AppSettings(defaults: defaults, detectedRuntimeScopes: RuntimeScope.allCases)
        s1.setMembershipTierOverride(.claudeMax20x, for: .claudeCode)
        s1.setMembershipTierOverride(.antigravityUltra20x, for: .antigravity)
        s1.setMembershipTierOverride(.codexPlus, for: .claudeCode) // mismatched scope must clear/ignore
        expect(s1.membershipTierOverride(for: .claudeCode) == nil, "Mismatched scope override must not stick")
        s1.setMembershipTierOverride(.claudeMax20x, for: .claudeCode)

        let s2 = AppSettings(defaults: defaults, detectedRuntimeScopes: RuntimeScope.allCases)
        expect(s2.membershipTierOverride(for: .claudeCode) == .claudeMax20x, "Claude override must persist across launches")
        expect(s2.membershipTierOverride(for: .antigravity) == .antigravityUltra20x, "Antigravity override must persist across launches")
        s2.setMembershipTierOverride(nil, for: .claudeCode)
        let s3 = AppSettings(defaults: defaults, detectedRuntimeScopes: RuntimeScope.allCases)
        expect(s3.membershipTierOverride(for: .claudeCode) == nil, "Clearing override must persist")
    }
}
