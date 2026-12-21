import Foundation
import SQLite3

struct WarehouseCoverage: Equatable {
    let runtime: String
    let totalSources: Int
    let completedSources: Int
    let pendingSources: Int
    let missingSources: Int
    let corruptSources: Int

    var isComplete: Bool {
        pendingSources == 0 && missingSources == 0 && corruptSources == 0
    }
}

struct WarehouseViewPublication {
    let scope: RuntimeScope
    let local: LocalUsage?
    let leadership: LeadershipDashboardSnapshot?
    let coverage: WarehouseCoverage
    let leadershipMissingSources: Int
    let observedAt: Date
    let isTodayPending: Bool
    let isFullyConverged: Bool
    var pendingBackfillSources: Int = 0
}

struct WarehouseViewBatchPublication {
    let perRuntime: [WarehouseViewPublication]
    let aggregateLocal: LocalUsage?
    let aggregateScopes: [RuntimeScope]
    let leadership: LeadershipDashboardSnapshot?
    let leadershipMissingSources: Int
    let observedAt: Date
    let isTodayPending: Bool
    let isFullyConverged: Bool
    let isAggregateOnly: Bool
    var pendingBackfillSources: Int = 0
}

/// Builds complete LocalUsage + LeadershipDashboardSnapshot directly in memory from the 4 compact
/// warehouse tables (dws_source_usage_15m, dws_source_tool_skill, dwd_inference_sample_35d,
/// dwd_leadership_interval_35d) in <15ms with ZERO SQLite writes.
final class WarehouseViewBuilder {
    private let store: WarehouseStore
    private var skillStaticCache: [String: (mtimeSec: Int64, size: Int64, tokenEstimate: Int64?, byteCount: Int64?)] = [:]

    init(store: WarehouseStore) {
        self.store = store
    }

    func coverage(runtime: String) throws -> WarehouseCoverage {
        var total = 0, completed = 0, pending = 0, missing = 0, corrupt = 0
        try store.forEachRow(
            "SELECT status, COUNT(*) FROM source_cursor WHERE runtime = ? GROUP BY status",
            [.text(runtime)]
        ) { stmt in
            let status = WarehouseStore.colText(stmt, 0) ?? ""
            let cnt = Int(sqlite3_column_int64(stmt, 1))
            total += cnt
            switch status {
            case "complete": completed += cnt
            case "pending": pending += cnt
            case "missing_preserved": missing += cnt
            case "corrupt_backoff": corrupt += cnt
            default: pending += cnt
            }
        }
        return WarehouseCoverage(
            runtime: runtime, totalSources: total, completedSources: completed,
            pendingSources: pending, missingSources: missing, corruptSources: corrupt
        )
    }

    /// Ensures `warehouse_meta.inference_recording_start` preserves legacy ModelInferenceHistoryStore start date (R2-P2-3).
    func migrateLegacyInferenceRecordingStart(home: URL) throws {
        guard try store.meta("inference_recording_start_migrated") == nil else { return }
        let legacyURL = home.appendingPathComponent("Library/Application Support/codexU/inference-performance-v1.json")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: legacyURL.path),
           let sz = (attrs[.size] as? NSNumber)?.intValue, sz > 0, sz <= 16 * 1024 * 1024,
           let handle = try? FileHandle(forReadingFrom: legacyURL) {
            defer { try? handle.close() }
            if let data = try? handle.read(upToCount: sz),
               let archive = try? JSONDecoder().decode(ModelInferenceHistoryArchive.self, from: data),
               archive.recordingStartedAt.timeIntervalSince1970.isFinite {
                let legacySec = archive.recordingStartedAt.timeIntervalSince1970
                let existing = try store.meta("inference_recording_start").flatMap(Double.init)
                if existing == nil || legacySec < existing! {
                    try store.setMeta("inference_recording_start", value: String(legacySec))
                }
            }
        }
        try store.setMeta("inference_recording_start_migrated", value: "1")
    }

    func buildLocalUsage(
        scope: RuntimeScope,
        context: RuntimeLoadContext,
        projectPathByKey: [String: String],
        isTodayPending: Bool,
        baselineDate: Date? = nil,
        precomputedInference: (valid: Bool, value: ModelInferencePerformanceHistory?)? = nil
    ) throws -> (local: LocalUsage?, coverage: WarehouseCoverage) {
        let runtime = scope.runtimeId
        let cov = try coverage(runtime: runtime)

        // Use baselineDate when building cross-day T0.5 pre-P0 views so trend 7d/month align cleanly with yesterday (R2-P1-1, R2-P1-4).
        let effectiveNow = (isTodayPending ? baselineDate : nil) ?? context.now
        let statistics = StatisticsContext(preference: context.statistics.preference, now: effectiveNow)
        let calendar = statistics.calendar
        let dayStart = statistics.startOfDay(for: statistics.now)
        let sevenStart = calendar.date(byAdding: .day, value: -6, to: dayStart) ?? dayStart
        let trendStart = calendar.date(byAdding: .day, value: -190, to: dayStart) ?? dayStart
        let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: dayStart)) ?? dayStart

        let todayKey = statistics.dayKey(for: dayStart)
        let sevenKey = statistics.dayKey(for: sevenStart)
        let trendKey = statistics.dayKey(for: trendStart)
        let monthKey = statistics.dayKey(for: monthStart)

        let pricing = ModelPricingCatalog.shared
        var priceCache: [String: ModelTokenPrice] = [:]
        var bucketDayCache: [Int64: String] = [:]
        func dayKey(forBucket b: Int64) -> String {
            if let cached = bucketDayCache[b] { return cached }
            let d = statistics.dayKey(for: Date(timeIntervalSince1970: Double(b * 900)))
            bucketDayCache[b] = d
            return d
        }

        var today = PricedTokenUsage.zero
        var seven = PricedTokenUsage.zero
        var month = PricedTokenUsage.zero
        var lifetime = PricedTokenUsage.zero
        var dailyTotals: [String: PricedTokenUsage] = [:]
        var modelDays: [String: [String: PricedTokenUsage]] = [:]
        var modelNames: [String: String] = [:]
        var sourceTotals: [Int64: (tokens: Int64, cost: Double)] = [:]

        struct ProjectAccum {
            var name: String
            var tokens: Int64 = 0
            var cost: Double = 0
            var sources = Set<Int64>()
            var lastActiveMs: Int64 = 0
        }
        var recentProjects: [String: ProjectAccum] = [:]
        var allProjects: [String: ProjectAccum] = [:]
        var hasAnyUsageRow = false
        var dedupedUsageEventCount = 0

        try store.withDeadline(milliseconds: 2_000) {
            try store.forEachRow("""
            SELECT source_pk, utc_15m_bucket, model, service_tier, is_long_context,
                   project_key, project_name,
                   input_tokens, cached_input_tokens, cache_write_tokens,
                   output_tokens, reasoning_output_tokens, total_tokens,
                   billable_cached_tokens, billable_cache_write_tokens,
                   billable_cache_write_1h_tokens,
                   event_count, last_active_ms
            FROM dws_source_usage_15m
            WHERE runtime = ?
            """, [.text(runtime)]) { stmt in
                hasAnyUsageRow = true
                let pk = sqlite3_column_int64(stmt, 0)
                let bucket = sqlite3_column_int64(stmt, 1)
                let model = WarehouseStore.colText(stmt, 2) ?? ""
                let tier = WarehouseStore.colText(stmt, 3) ?? "default"
                let isLong = sqlite3_column_int64(stmt, 4) != 0
                let projKey = WarehouseStore.colText(stmt, 5) ?? ""
                let projName = WarehouseStore.colText(stmt, 6) ?? ""
                let input = sqlite3_column_int64(stmt, 7)
                let cached = sqlite3_column_int64(stmt, 8)
                let write = sqlite3_column_int64(stmt, 9)
                let output = sqlite3_column_int64(stmt, 10)
                let reasoning = sqlite3_column_int64(stmt, 11)
                let total = sqlite3_column_int64(stmt, 12)
                let billCached = sqlite3_column_int64(stmt, 13)
                let billWrite = sqlite3_column_int64(stmt, 14)
                let billWrite1h = sqlite3_column_int64(stmt, 15)
                let evCount = Int(sqlite3_column_int64(stmt, 16))
                let lastMs = sqlite3_column_int64(stmt, 17)
                dedupedUsageEventCount += max(evCount, 0)

                let price: ModelTokenPrice
                if let cachedPrice = priceCache[model] {
                    price = cachedPrice
                } else {
                    let resolved = pricing.price(for: model.isEmpty ? nil : model)
                    priceCache[model] = resolved
                    price = resolved
                }
                let cost = price.estimatePreClamped(
                    input: input, billableCached: billCached, billableWrite: billWrite,
                    billableWrite1h: billWrite1h,
                    output: output, serviceTier: tier, isLongContext: isLong
                )
                let usesRef = price.isReference(serviceTier: tier)
                let breakdown = TokenBreakdown(
                    inputTokens: input, cachedInputTokens: cached, cacheWriteInputTokens: write,
                    cacheWrite1hInputTokens: billWrite1h,
                    outputTokens: output, reasoningOutputTokens: reasoning, totalTokens: total
                )
                let visibleTok = breakdown.visibleTotalTokens

                let dk = dayKey(forBucket: bucket)
                lifetime.add(tokens: breakdown, costUSD: cost, usesReferencePricing: usesRef)
                if dk >= todayKey && dk <= todayKey { today.add(tokens: breakdown, costUSD: cost, usesReferencePricing: usesRef) }
                if dk >= sevenKey && dk <= todayKey { seven.add(tokens: breakdown, costUSD: cost, usesReferencePricing: usesRef) }
                if dk >= monthKey && dk <= todayKey { month.add(tokens: breakdown, costUSD: cost, usesReferencePricing: usesRef) }

                if dk >= trendKey && dk <= todayKey {
                    var dayVal = dailyTotals[dk] ?? .zero
                    dayVal.add(tokens: breakdown, costUSD: cost, usesReferencePricing: usesRef)
                    dailyTotals[dk] = dayVal

                    if scope == .codex || scope == .antigravity {
                        let modelOpt: String? = model.isEmpty ? nil : model
                        let mid = modelUsageIdentifier(for: modelOpt)
                        var mDay = modelDays[mid]?[dk] ?? .zero
                        mDay.add(tokens: breakdown, costUSD: cost, usesReferencePricing: usesRef)
                        modelDays[mid, default: [:]][dk] = mDay
                        if let modelOpt { modelNames[mid] = modelOpt }
                    }
                }

                var st = sourceTotals[pk] ?? (0, 0)
                st.tokens += visibleTok
                st.cost += cost
                sourceTotals[pk] = st

                let fallbackName: String
                switch scope {
                case .codex: fallbackName = "未归类"
                case .claudeCode: fallbackName = "Claude Code"
                case .antigravity: fallbackName = "Antigravity"
                }
                let displayName = projName.isEmpty ? fallbackName : projName
                var ap = allProjects[projKey] ?? ProjectAccum(name: displayName)
                ap.tokens += visibleTok
                ap.cost += cost
                ap.sources.insert(pk)
                ap.lastActiveMs = max(ap.lastActiveMs, lastMs)
                allProjects[projKey] = ap

                if dk >= sevenKey && dk <= todayKey {
                    var rp = recentProjects[projKey] ?? ProjectAccum(name: displayName)
                    rp.tokens += visibleTok
                    rp.cost += cost
                    rp.sources.insert(pk)
                    rp.lastActiveMs = max(rp.lastActiveMs, lastMs)
                    recentProjects[projKey] = rp
                }
            }
        }

        // Source-level counts (`parsedFileCount` & `tokenEventCount`) matching UsageSummaryBuilder
        var parsedFileCount = 0
        var codexTokenEventCount = 0
        var lastParsedMs: Int64 = 0
        try store.forEachRow("""
            SELECT saw_token_event, raw_token_event_count, fork_prefix_tokens, last_parsed_at_ms
            FROM source_cursor
            WHERE runtime = ? AND status IN ('complete', 'missing_preserved')
            """, [.text(runtime)]) { stmt in
            if sqlite3_column_int64(stmt, 0) != 0 { parsedFileCount += 1 }
            let raw = Int(sqlite3_column_int64(stmt, 1))
            let prefix = Int(sqlite3_column_int64(stmt, 2))
            codexTokenEventCount += max(raw - prefix, 0)
            lastParsedMs = max(lastParsedMs, sqlite3_column_int64(stmt, 3))
        }
        let tokenEventCount = (scope == .codex) ? codexTokenEventCount : dedupedUsageEventCount

        // Tools & Skills
        let (tools, skills) = try buildToolsAndSkills(
            runtime: runtime, scope: scope, sourceTotals: sourceTotals,
            lifetimeTokens: lifetime.tokens.visibleTotalTokens, lifetimeCost: lifetime.estimatedCostUSD
        )

        // If no warehouse records exist for Claude, transparently apply native stats-cache + .claude.json fallback
        if scope == .claudeCode && !hasAnyUsageRow && tools.isEmpty && skills.isEmpty {
            var msgs: [String] = []
            let fallback = ClaudeCodeRuntimeProvider.applyNativeFallbacks(to: nil, context: context, messages: &msgs)
            return (isTodayPending ? fallback?.sanitizedForCrossDayBaseline() : fallback, cov)
        }

        guard hasAnyUsageRow || parsedFileCount > 0 || !tools.isEmpty || !skills.isEmpty else {
            return (nil, cov)
        }

        func makeProjectList(_ map: [String: ProjectAccum]) -> [ProjectUsage] {
            map.map { key, acc in
                let fullPath = projectPathByKey[key] ?? ""
                return ProjectUsage(
                    id: fullPath.isEmpty ? (key.isEmpty ? "uncategorized" : key) : fullPath,
                    name: acc.name,
                    fullPath: fullPath,
                    tokens: acc.tokens,
                    estimatedCostUSD: acc.cost > 0 ? acc.cost : nil,
                    threadCount: max(acc.sources.count, 1),
                    lastActiveAt: acc.lastActiveMs > 0 ? Date(timeIntervalSince1970: Double(acc.lastActiveMs) / 1000.0) : nil,
                    sourceQuality: .detailed
                )
            }
            .sorted {
                if $0.tokens != $1.tokens { return $0.tokens > $1.tokens }
                return $0.id < $1.id
            }
            .prefix(24)
            .map { $0 }
        }

        let projectBoard = ProjectBoard(
            recentProjects: makeProjectList(recentProjects),
            allProjects: makeProjectList(allProjects)
        )

        let supportsModels = (scope == .codex || scope == .antigravity)
        let rawTrend = CodexUsageReader().archivedTrend(
            days: dailyTotals, statistics: statistics,
            models: supportsModels ? modelDays : [:],
            names: supportsModels ? modelNames : [:]
        )
        let usageTrend: UsageTrend
        if scope == .claudeCode {
            // Preserve Claude `modelTrends == nil` contract (R2-P1-4)
            usageTrend = UsageTrend(
                dayBuckets: rawTrend.dayBuckets,
                heatmapWeeks: rawTrend.heatmapWeeks,
                heatmapThresholds: rawTrend.heatmapThresholds,
                summary: rawTrend.summary,
                modelTrends: nil,
                month: rawTrend.month,
                projectedMonthCostUSD: rawTrend.projectedMonthCostUSD,
                activeDayCount: rawTrend.activeDayCount,
                sourceQuality: rawTrend.sourceQuality
            )
        } else {
            usageTrend = rawTrend
        }

        let inference: ModelInferencePerformanceHistory?
        if scope == .codex {
            if let precomputedInference, precomputedInference.valid {
                inference = precomputedInference.value
            } else {
                inference = try buildInferencePerformance(statistics: statistics, clearToday: isTodayPending)
            }
        } else {
            inference = nil
        }

        let observedAt = lastParsedMs > 0
            ? Date(timeIntervalSince1970: Double(lastParsedMs) / 1000.0)
            : effectiveNow

        let detailed = DetailedUsage(
            today: isTodayPending ? .zero : today,
            sevenDay: seven,
            month: month,
            lifetime: lifetime,
            parsedFileCount: parsedFileCount,
            tokenEventCount: tokenEventCount
        )

        var local = LocalUsage(
            lifetimeTokens: lifetime.tokens.visibleTotalTokens,
            todayTokens: isTodayPending ? 0 : today.tokens.visibleTotalTokens,
            sevenDayTokens: seven.tokens.visibleTotalTokens,
            threadCount: max(cov.completedSources + cov.missingSources, parsedFileCount),
            lastUpdatedAt: observedAt,
            dailyBuckets: [],
            recentThreads: [],
            detailedUsage: detailed,
            usageTrend: usageTrend,
            inferencePerformance: inference,
            projectBoard: projectBoard,
            toolUsages: tools,
            skillUsages: skills,
            isTodayPending: isTodayPending,
            historyMissingSources: cov.missingSources + cov.corruptSources
        )

        if scope == .claudeCode {
            var msgs: [String] = []
            if let merged = ClaudeCodeRuntimeProvider.applyNativeFallbacks(to: local, context: context, messages: &msgs) {
                local = merged
            }
        }
        return (local, cov)
    }

    func buildAggregateLocalUsage(
        scopes: [RuntimeScope],
        perRuntimeLocals: [RuntimeScope: LocalUsage],
        context: RuntimeLoadContext,
        projectPathByKey: [String: String],
        isTodayPending: Bool,
        baselineDate: Date? = nil
    ) throws -> LocalUsage? {
        let orderedScopes = scopes.isEmpty ? RuntimeScope.allCases : scopes
        if orderedScopes.count == 1, let sole = orderedScopes.first {
            return perRuntimeLocals[sole]
        }

        let runtimeIDs = orderedScopes.map(\.runtimeId)
        let placeholders = runtimeIDs.map { _ in "?" }.joined(separator: ",")
        let sqlArgs = runtimeIDs.map(WarehouseSQLValue.text)

        let effectiveNow = (isTodayPending ? baselineDate : nil) ?? context.now
        let statistics = StatisticsContext(preference: context.statistics.preference, now: effectiveNow)
        let calendar = statistics.calendar
        let dayStart = statistics.startOfDay(for: statistics.now)
        let sevenStart = calendar.date(byAdding: .day, value: -6, to: dayStart) ?? dayStart
        let trendStart = calendar.date(byAdding: .day, value: -190, to: dayStart) ?? dayStart
        let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: dayStart)) ?? dayStart

        let todayKey = statistics.dayKey(for: dayStart)
        let sevenKey = statistics.dayKey(for: sevenStart)
        let trendKey = statistics.dayKey(for: trendStart)
        let monthKey = statistics.dayKey(for: monthStart)

        let pricing = ModelPricingCatalog.shared
        var priceCache: [String: ModelTokenPrice] = [:]
        var bucketDayCache: [Int64: String] = [:]
        func dayKey(forBucket b: Int64) -> String {
            if let cached = bucketDayCache[b] { return cached }
            let d = statistics.dayKey(for: Date(timeIntervalSince1970: Double(b * 900)))
            bucketDayCache[b] = d
            return d
        }

        var today = PricedTokenUsage.zero
        var seven = PricedTokenUsage.zero
        var month = PricedTokenUsage.zero
        var lifetime = PricedTokenUsage.zero
        var dailyTotals: [String: PricedTokenUsage] = [:]
        var modelDays: [String: [String: PricedTokenUsage]] = [:]
        var modelNames: [String: String] = [:]

        struct ProjectAccum {
            var name: String
            var fullPath: String
            var tokens: Int64 = 0
            var cost: Double = 0
            var sources = Set<String>()
            var lastActiveMs: Int64 = 0
        }
        var recentProjects: [String: ProjectAccum] = [:]
        var allProjects: [String: ProjectAccum] = [:]
        var runtimesSeenInDB = Set<String>()
        var dedupedEventCountByRuntime: [String: Int] = [:]

        try store.withDeadline(milliseconds: 2_000) {
            try store.forEachRow("""
            SELECT source_pk, runtime, utc_15m_bucket, model, service_tier, is_long_context,
                   project_key, project_name,
                   input_tokens, cached_input_tokens, cache_write_tokens,
                   output_tokens, reasoning_output_tokens, total_tokens,
                   billable_cached_tokens, billable_cache_write_tokens,
                   billable_cache_write_1h_tokens,
                   event_count, last_active_ms
            FROM dws_source_usage_15m
            WHERE runtime IN (\(placeholders))
            """, sqlArgs) { stmt in
                let pk = sqlite3_column_int64(stmt, 0)
                let rt = WarehouseStore.colText(stmt, 1) ?? ""
                let bucket = sqlite3_column_int64(stmt, 2)
                let model = WarehouseStore.colText(stmt, 3) ?? ""
                let tier = WarehouseStore.colText(stmt, 4) ?? "default"
                let isLong = sqlite3_column_int64(stmt, 5) != 0
                let projKey = WarehouseStore.colText(stmt, 6) ?? ""
                let projName = WarehouseStore.colText(stmt, 7) ?? ""
                let input = sqlite3_column_int64(stmt, 8)
                let cached = sqlite3_column_int64(stmt, 9)
                let write = sqlite3_column_int64(stmt, 10)
                let output = sqlite3_column_int64(stmt, 11)
                let reasoning = sqlite3_column_int64(stmt, 12)
                let total = sqlite3_column_int64(stmt, 13)
                let billCached = sqlite3_column_int64(stmt, 14)
                let billWrite = sqlite3_column_int64(stmt, 15)
                let billWrite1h = sqlite3_column_int64(stmt, 16)
                let evCount = Int(sqlite3_column_int64(stmt, 17))
                let lastMs = sqlite3_column_int64(stmt, 18)

                runtimesSeenInDB.insert(rt)
                dedupedEventCountByRuntime[rt, default: 0] += max(evCount, 0)

                let price: ModelTokenPrice
                if let cachedPrice = priceCache[model] {
                    price = cachedPrice
                } else {
                    let resolved = pricing.price(for: model.isEmpty ? nil : model)
                    priceCache[model] = resolved
                    price = resolved
                }
                let cost = price.estimatePreClamped(
                    input: input, billableCached: billCached, billableWrite: billWrite,
                    billableWrite1h: billWrite1h,
                    output: output, serviceTier: tier, isLongContext: isLong
                )
                let usesRef = price.isReference(serviceTier: tier)
                let breakdown = TokenBreakdown(
                    inputTokens: input, cachedInputTokens: cached, cacheWriteInputTokens: write,
                    cacheWrite1hInputTokens: billWrite1h,
                    outputTokens: output, reasoningOutputTokens: reasoning, totalTokens: total
                )
                let visibleTok = breakdown.visibleTotalTokens
                let dk = dayKey(forBucket: bucket)

                lifetime.add(tokens: breakdown, costUSD: cost, usesReferencePricing: usesRef)
                if dk == todayKey {
                    today.add(tokens: breakdown, costUSD: cost, usesReferencePricing: usesRef)
                }
                if dk >= sevenKey && dk <= todayKey {
                    seven.add(tokens: breakdown, costUSD: cost, usesReferencePricing: usesRef)
                }
                if dk >= monthKey && dk <= todayKey {
                    month.add(tokens: breakdown, costUSD: cost, usesReferencePricing: usesRef)
                }

                if dk >= trendKey && dk <= todayKey {
                    var dayVal = dailyTotals[dk] ?? .zero
                    dayVal.add(tokens: breakdown, costUSD: cost, usesReferencePricing: usesRef)
                    dailyTotals[dk] = dayVal

                    // Include all visible runtimes' models (Codex + Claude Code + Antigravity) so series sums equal total.
                    let modelOpt: String? = model.isEmpty ? nil : model
                    let mid = modelUsageIdentifier(for: modelOpt)
                    var mDay = modelDays[mid]?[dk] ?? .zero
                    mDay.add(tokens: breakdown, costUSD: cost, usesReferencePricing: usesRef)
                    modelDays[mid, default: [:]][dk] = mDay
                    if let modelOpt { modelNames[mid] = modelOpt }
                }

                let resolvedPath = projectPathByKey[projKey] ?? ""
                let canonical = canonicalAggregateProjectKey(
                    rawKey: projKey,
                    rawName: projName,
                    fullPath: resolvedPath
                )
                let sourceRef = "\(rt):\(pk)"
                var ap = allProjects[canonical.key] ?? ProjectAccum(name: canonical.displayName, fullPath: canonical.fullPath)
                ap.tokens += visibleTok
                ap.cost += cost
                ap.sources.insert(sourceRef)
                ap.lastActiveMs = max(ap.lastActiveMs, lastMs)
                allProjects[canonical.key] = ap

                if dk >= sevenKey && dk <= todayKey {
                    var rp = recentProjects[canonical.key] ?? ProjectAccum(name: canonical.displayName, fullPath: canonical.fullPath)
                    rp.tokens += visibleTok
                    rp.cost += cost
                    rp.sources.insert(sourceRef)
                    rp.lastActiveMs = max(rp.lastActiveMs, lastMs)
                    recentProjects[canonical.key] = rp
                }
            }
        }

        var parsedFileCount = 0
        var codexTokenEventCount = 0
        var lastParsedMs: Int64 = 0
        var completedSources = 0
        var missingSources = 0
        var corruptSources = 0

        try store.forEachRow("""
            SELECT runtime, status, saw_token_event, raw_token_event_count, fork_prefix_tokens, last_parsed_at_ms
            FROM source_cursor
            WHERE runtime IN (\(placeholders))
            """, sqlArgs) { stmt in
            let rt = WarehouseStore.colText(stmt, 0) ?? ""
            let status = WarehouseStore.colText(stmt, 1) ?? ""
            if status == "complete" {
                completedSources += 1
            } else if status == "missing_preserved" {
                missingSources += 1
            } else if status == "corrupt_backoff" {
                corruptSources += 1
            }
            if status == "complete" || status == "missing_preserved" {
                if sqlite3_column_int64(stmt, 2) != 0 {
                    parsedFileCount += 1
                }
                if rt == RuntimeScope.codex.runtimeId {
                    let raw = Int(sqlite3_column_int64(stmt, 3))
                    let prefix = Int(sqlite3_column_int64(stmt, 4))
                    codexTokenEventCount += max(raw - prefix, 0)
                }
                lastParsedMs = max(lastParsedMs, sqlite3_column_int64(stmt, 5))
            }
        }

        var tokenEventCount = 0
        for scope in orderedScopes {
            if scope == .codex {
                tokenEventCount += codexTokenEventCount
            } else {
                tokenEventCount += dedupedEventCountByRuntime[scope.runtimeId] ?? 0
            }
        }

        // Only downgrade sourceQuality when a visible runtime has NO DB rows yet contributes native fallback tokens (e.g. stats-cache.json).
        var hasApproximateTokenFallback = false
        for scope in orderedScopes where !runtimesSeenInDB.contains(scope.runtimeId) {
            guard let fallbackLocal = perRuntimeLocals[scope] else { continue }
            if fallbackLocal.lifetimeTokens > 0 {
                if let fd = fallbackLocal.detailedUsage {
                    if !isTodayPending && !fallbackLocal.isTodayPending {
                        today.add(tokens: fd.today.tokens, costUSD: fd.today.estimatedCostUSD, usesReferencePricing: fd.today.usesReferencePricing)
                    }
                    seven.add(tokens: fd.sevenDay.tokens, costUSD: fd.sevenDay.estimatedCostUSD, usesReferencePricing: fd.sevenDay.usesReferencePricing)
                    month.add(tokens: fd.month.tokens, costUSD: fd.month.estimatedCostUSD, usesReferencePricing: fd.month.usesReferencePricing)
                    lifetime.add(tokens: fd.lifetime.tokens, costUSD: fd.lifetime.estimatedCostUSD, usesReferencePricing: fd.lifetime.usesReferencePricing)
                    parsedFileCount += fd.parsedFileCount
                    tokenEventCount += fd.tokenEventCount
                }
                if fallbackLocal.usageTrend == nil || fallbackLocal.usageTrend?.sourceQuality == .approximate {
                    hasApproximateTokenFallback = true
                }
            }
        }

        let scopedLocals = orderedScopes.compactMap { perRuntimeLocals[$0] }
        let aggregator = AgentUsageAggregator()
        let mergedTools = aggregator.aggregateToolUsages(scopedLocals.flatMap(\.toolUsages))
        let mergedSkills = aggregator.aggregateSkillUsages(scopedLocals.flatMap(\.skillUsages))

        guard !runtimesSeenInDB.isEmpty || parsedFileCount > 0 || !mergedTools.isEmpty || !mergedSkills.isEmpty || lifetime.tokens.visibleTotalTokens > 0 else {
            return nil
        }

        func makeProjectList(_ map: [String: ProjectAccum]) -> [ProjectUsage] {
            map.map { key, acc in
                ProjectUsage(
                    id: key,
                    name: acc.name,
                    fullPath: acc.fullPath,
                    tokens: acc.tokens,
                    estimatedCostUSD: acc.cost > 0 ? acc.cost : nil,
                    threadCount: max(acc.sources.count, 1),
                    lastActiveAt: acc.lastActiveMs > 0 ? Date(timeIntervalSince1970: Double(acc.lastActiveMs) / 1000.0) : nil,
                    sourceQuality: .detailed
                )
            }
            .sorted { lhs, rhs in
                if lhs.tokens != rhs.tokens { return lhs.tokens > rhs.tokens }
                let leftDate = lhs.lastActiveAt ?? .distantPast
                let rightDate = rhs.lastActiveAt ?? .distantPast
                if leftDate != rightDate { return leftDate > rightDate }
                return lhs.id < rhs.id
            }
            .prefix(24)
            .map { $0 }
        }

        let projectBoard = ProjectBoard(
            recentProjects: makeProjectList(recentProjects),
            allProjects: makeProjectList(allProjects)
        )

        let usageTrend = CodexUsageReader().archivedTrend(
            days: dailyTotals,
            statistics: statistics,
            models: modelDays,
            names: modelNames,
            sourceQuality: hasApproximateTokenFallback ? .approximate : .detailed
        )

        let inference: ModelInferencePerformanceHistory?
        if orderedScopes.contains(.codex) {
            if let existing = perRuntimeLocals[.codex]?.inferencePerformance {
                inference = existing
            } else {
                inference = try buildInferencePerformance(statistics: statistics, clearToday: isTodayPending)
            }
        } else {
            inference = nil
        }

        let observedAt = lastParsedMs > 0
            ? Date(timeIntervalSince1970: Double(lastParsedMs) / 1000.0)
            : (scopedLocals.compactMap(\.lastUpdatedAt).max() ?? effectiveNow)

        let detailed = DetailedUsage(
            today: isTodayPending ? .zero : today,
            sevenDay: seven,
            month: month,
            lifetime: lifetime,
            parsedFileCount: parsedFileCount,
            tokenEventCount: tokenEventCount
        )

        return LocalUsage(
            lifetimeTokens: lifetime.tokens.visibleTotalTokens,
            todayTokens: isTodayPending ? 0 : today.tokens.visibleTotalTokens,
            sevenDayTokens: seven.tokens.visibleTotalTokens,
            threadCount: max(completedSources + missingSources, parsedFileCount),
            lastUpdatedAt: observedAt,
            dailyBuckets: [],
            recentThreads: [],
            detailedUsage: detailed,
            usageTrend: usageTrend,
            inferencePerformance: inference,
            projectBoard: projectBoard,
            toolUsages: mergedTools,
            skillUsages: mergedSkills,
            isTodayPending: isTodayPending,
            historyMissingSources: missingSources + corruptSources
        )
    }

    func buildLeadership(
        context: RuntimeLoadContext,
        isTodayPending: Bool,
        baselineDate: Date? = nil
    ) throws -> (snapshot: LeadershipDashboardSnapshot?, missingSources: Int) {
        let effectiveNow = (isTodayPending ? baselineDate : nil) ?? context.now
        let statistics = StatisticsContext(preference: context.statistics.preference, now: effectiveNow)

        var intervalsByUID: [String: LeadershipInterval] = [:]
        var workersByID: [String: LeadershipWorker] = [:]

        try store.withDeadline(milliseconds: 2_000) {
            try store.forEachRow("""
            SELECT interval_uid, runtime, worker_id, worker_kind, project_key, project_name,
                   start_ms, end_ms, quality, is_autonomous
            FROM dwd_leadership_interval_35d
            ORDER BY interval_uid ASC, source_pk ASC
            """) { stmt in
                guard let uid = WarehouseStore.colText(stmt, 0), !uid.isEmpty else { return }
                if intervalsByUID[uid] != nil { return } // Cross-source interval_uid deduplication
                let rtRaw = WarehouseStore.colText(stmt, 1) ?? "codex"
                let runtime = RuntimeScope.storedIdentifier(rtRaw) ?? .codex
                let workerID = WarehouseStore.colText(stmt, 2) ?? ""
                let kindRaw = WarehouseStore.colText(stmt, 3) ?? "main"
                let kind = LeadershipWorkerKind(rawValue: kindRaw) ?? .main
                let projKey = WarehouseStore.colText(stmt, 4) ?? ""
                let fallbackProjName: String
                switch runtime {
                case .codex: fallbackProjName = "未归类"
                case .claudeCode: fallbackProjName = "Claude Code"
                case .antigravity: fallbackProjName = "Antigravity"
                }
                let projName = WarehouseStore.colText(stmt, 5) ?? fallbackProjName
                let startMs = sqlite3_column_int64(stmt, 6)
                let endMs = sqlite3_column_int64(stmt, 7)
                guard endMs > startMs else { return }
                let qualRaw = WarehouseStore.colText(stmt, 8) ?? "fact"
                let quality: LeadershipEvidenceQuality = (qualRaw == "derived") ? .derived : .fact
                let autonomous = sqlite3_column_int64(stmt, 9) != 0

                let interval = LeadershipInterval(
                    id: uid, workerID: workerID, runtime: runtime, workerKind: kind,
                    projectID: projKey,
                    startAt: Date(timeIntervalSince1970: Double(startMs) / 1000.0),
                    endAt: Date(timeIntervalSince1970: Double(endMs) / 1000.0),
                    quality: quality, isAutonomous: autonomous
                )
                intervalsByUID[uid] = interval

                if workersByID[workerID] == nil {
                    workersByID[workerID] = LeadershipWorker(
                        id: workerID, runtime: runtime, kind: kind,
                        projectID: projKey, projectName: projName, parentID: nil
                    )
                }
            }
        }

        let codexCov = try coverage(runtime: "codex")
        let claudeCov = try coverage(runtime: "claude-code")
        let agCov = try coverage(runtime: "antigravity")
        let missing = codexCov.missingSources + codexCov.corruptSources
            + claudeCov.missingSources + claudeCov.corruptSources
            + agCov.missingSources + agCov.corruptSources

        guard !intervalsByUID.isEmpty else {
            return (nil, missing)
        }

        var dashboard = LeadershipAggregator().makeDashboard(
            workers: Array(workersByID.values),
            intervals: Array(intervalsByUID.values),
            now: statistics.now,
            calendar: statistics.calendar
        )
        if isTodayPending {
            dashboard = LeadershipDashboardSnapshot(
                modelVersion: dashboard.modelVersion,
                refreshedAt: dashboard.refreshedAt,
                reports: dashboard.reports.filter { $0.period != .today }
            )
        }
        return (dashboard, missing)
    }

    // MARK: - Private Builders

    private func buildToolsAndSkills(
        runtime: String,
        scope: RuntimeScope,
        sourceTotals: [Int64: (tokens: Int64, cost: Double)],
        lifetimeTokens: Int64,
        lifetimeCost: Double
    ) throws -> ([ToolUsage], [SkillUsage]) {
        struct ToolRaw {
            let sourcePK: Int64
            let name: String
            let category: String
            let calls: Int
        }
        var toolEntries: [ToolRaw] = []
        var callsPerSource: [Int64: Int] = [:]

        struct SkillAccum {
            var name: String
            var path: String
            var sourceLabel: String
            var loadCount: Int = 0
            var sources = Set<Int64>()
            var lastSeenMs: Int64 = 0
        }
        var skillMap: [String: SkillAccum] = [:]

        try store.forEachRow("""
            SELECT source_pk, item_kind, item_key, display_name, source_label, skill_path, call_count, last_seen_ms
            FROM dws_source_tool_skill
            WHERE runtime = ?
            """, [.text(runtime)]) { stmt in
            let pk = sqlite3_column_int64(stmt, 0)
            let kind = WarehouseStore.colText(stmt, 1) ?? ""
            let key = WarehouseStore.colText(stmt, 2) ?? ""
            let name = WarehouseStore.colText(stmt, 3) ?? key
            let label = WarehouseStore.colText(stmt, 4) ?? ""
            let skillPath = WarehouseStore.colText(stmt, 5)
            let count = Int(sqlite3_column_int64(stmt, 6))
            let lastMs = sqlite3_column_int64(stmt, 7)
            guard count > 0 else { return }

            if kind == "tool" {
                toolEntries.append(ToolRaw(sourcePK: pk, name: name, category: label, calls: count))
                callsPerSource[pk, default: 0] += count
            } else if kind == "skill" {
                let effectivePath = skillPath ?? key
                var acc = skillMap[key] ?? SkillAccum(name: name, path: effectivePath, sourceLabel: label)
                acc.loadCount += count
                acc.sources.insert(pk)
                acc.lastSeenMs = max(acc.lastSeenMs, lastMs)
                skillMap[key] = acc
            }
        }

        // Preserve exact per-source attribution for Codex vs runtime-global attribution for Claude (UsageArchiveDetails.swift:53-56)
        struct ToolAgg {
            var category: String
            var calls: Int = 0
            var tokens: Double = 0
            var cost: Double = 0
        }
        var toolAgg: [String: ToolAgg] = [:]
        var totalClaudeCalls = 0
        for entry in toolEntries {
            totalClaudeCalls += entry.calls
            var agg = toolAgg[entry.name] ?? ToolAgg(category: entry.category)
            agg.calls += entry.calls
            if scope == .codex || scope == .antigravity {
                let srcCalls = max(callsPerSource[entry.sourcePK] ?? entry.calls, 1)
                let srcTot = sourceTotals[entry.sourcePK] ?? (0, 0)
                let ratio = Double(entry.calls) / Double(srcCalls)
                agg.tokens += (Double(srcTot.tokens) * ratio).rounded()
                agg.cost += srcTot.cost * ratio
            }
            toolAgg[entry.name] = agg
        }

        let tools: [ToolUsage] = toolAgg.map { name, agg in
            let estTokens: Int64
            let estCost: Double
            if scope == .claudeCode {
                estTokens = lifetimeTokens / Int64(max(totalClaudeCalls, 1)) * Int64(agg.calls)
                estCost = lifetimeCost / Double(max(totalClaudeCalls, 1)) * Double(agg.calls)
            } else {
                estTokens = Int64(agg.tokens)
                estCost = agg.cost
            }
            let fallbackCategory: String
            switch scope {
            case .codex: fallbackCategory = toolCategory(for: name)
            case .claudeCode: fallbackCategory = claudeToolCategory(for: name)
            case .antigravity: fallbackCategory = antigravityToolCategory(for: name)
            }
            return ToolUsage(
                id: name, name: name,
                category: agg.category.isEmpty ? fallbackCategory : agg.category,
                callCount: agg.calls,
                estimatedTokens: estTokens > 0 ? estTokens : nil,
                estimatedCostUSD: estCost > 0 ? estCost : nil
            )
        }
        .sorted { lhs, rhs in
            if lhs.callCount != rhs.callCount { return lhs.callCount > rhs.callCount }
            return lhs.name < rhs.name
        }

        let skills: [SkillUsage] = skillMap.map { key, acc in
            let staticInfo = readCachedSkillStaticInfo(path: acc.path)
            return SkillUsage(
                id: key, name: acc.name, path: acc.path,
                sourceLabel: acc.sourceLabel,
                loadCount: acc.loadCount,
                threadCount: acc.sources.count,
                staticTokenEstimate: staticInfo.tokenEstimate,
                staticByteCount: staticInfo.byteCount,
                lastLoadedAt: acc.lastSeenMs > 0 ? Date(timeIntervalSince1970: Double(acc.lastSeenMs) / 1000.0) : nil
            )
        }
        .sorted { lhs, rhs in
            if lhs.loadCount != rhs.loadCount { return lhs.loadCount > rhs.loadCount }
            return lhs.name < rhs.name
        }

        return (tools, skills)
    }

    private func buildInferencePerformance(
        statistics: StatisticsContext,
        clearToday: Bool
    ) throws -> ModelInferencePerformanceHistory? {
        let dayStart = statistics.startOfDay(for: statistics.now)
        let dayEnd = statistics.calendar.date(byAdding: .day, value: 1, to: dayStart)
            ?? dayStart.addingTimeInterval(24 * 60 * 60)
        let referenceStart = statistics.calendar.date(byAdding: .day, value: -28, to: dayStart) ?? dayStart
        let startMs = Int64(floor(referenceStart.timeIntervalSince1970 * 1000.0))
        let endMs = Int64(ceil(dayEnd.timeIntervalSince1970 * 1000.0))

        var rows: [ModelInferenceSampleRow] = []
        var earliestMs: Int64 = .max
        var modelIntern: [String: String] = [:]
        var effortIntern: [String: String] = [:]
        var sourceIDIntern: [Int64: String] = [:]

        try store.forEachRow("""
            SELECT completed_at_ms, model, effort, duration_ms, output_tokens, reasoning_tokens,
                   input_tokens, cached_input_tokens, source_pk
            FROM dwd_inference_sample_35d
            WHERE completed_at_ms >= ? AND completed_at_ms < ?
              AND duration_ms >= 100 AND output_tokens > 0
            """, [.integer(startMs), .integer(endMs)]) { stmt in
            let completed = sqlite3_column_int64(stmt, 0)
            let rawModel = WarehouseStore.colText(stmt, 1) ?? ""
            let model: String
            if let cached = modelIntern[rawModel] {
                model = cached
            } else {
                modelIntern[rawModel] = rawModel
                model = rawModel
            }
            let rawEffort = WarehouseStore.colText(stmt, 2) ?? "default"
            let effort: String
            if let cached = effortIntern[rawEffort] {
                effort = cached
            } else {
                effortIntern[rawEffort] = rawEffort
                effort = rawEffort
            }
            let durMs = sqlite3_column_int64(stmt, 3)
            let output = sqlite3_column_int64(stmt, 4)
            let reasoning = sqlite3_column_int64(stmt, 5)
            let input = max(sqlite3_column_int64(stmt, 6), 0)
            let cached = min(max(sqlite3_column_int64(stmt, 7), 0), input)
            let sourcePK = sqlite3_column_int64(stmt, 8)
            let sourceID: String
            if let cachedSource = sourceIDIntern[sourcePK] {
                sourceID = cachedSource
            } else {
                let created = "pk:\(sourcePK)"
                sourceIDIntern[sourcePK] = created
                sourceID = created
            }
            earliestMs = min(earliestMs, completed)
            rows.append(ModelInferenceSampleRow(
                completedAt: Date(timeIntervalSince1970: Double(completed) / 1000.0),
                durationSeconds: Double(durMs) / 1000.0,
                outputTokens: output,
                reasoningOutputTokens: reasoning,
                inputTokens: input,
                cachedInputTokens: cached,
                model: model,
                effort: effort,
                sourceID: sourceID
            ))
        }
        guard !rows.isEmpty else { return nil }

        if let globalEarliest = try store.scalar("""
            SELECT completed_at_ms
            FROM dwd_inference_sample_35d
            WHERE duration_ms >= 100 AND output_tokens > 0
            ORDER BY completed_at_ms ASC
            LIMIT 1
            """) {
            earliestMs = min(earliestMs, globalEarliest)
        }

        let recordedSec = try store.meta("inference_recording_start").flatMap(Double.init)
        let earliestSec = Double(earliestMs) / 1000.0
        let startSec = recordedSec.map { min($0, earliestSec) } ?? earliestSec
        let recordingStartedAt = Date(timeIntervalSince1970: startSec)

        return ModelInferencePerformanceBuilder.makeHistory(
            rows: rows,
            recordingStartedAt: recordingStartedAt,
            dayStart: dayStart,
            calendar: statistics.calendar,
            clearToday: clearToday
        )
    }

    private func readCachedSkillStaticInfo(path: String) -> (tokenEstimate: Int64?, byteCount: Int64?) {
        guard path.hasPrefix("/") else { return (nil, nil) }
        guard let st = SymlinkSafeFileSystem.statRegularFile(atPath: path),
              st.st_size > 0, st.st_size <= 4 * 1024 * 1024 else {
            skillStaticCache.removeValue(forKey: path)
            return (nil, nil)
        }
        let mtimeSec = Int64(st.st_mtimespec.tv_sec)
        let size = Int64(st.st_size)
        if let cached = skillStaticCache[path], cached.mtimeSec == mtimeSec, cached.size == size {
            return (cached.tokenEstimate, cached.byteCount)
        }
        let fresh = Self.readBoundedSkillStaticInfo(path: path)
        if skillStaticCache.count >= 512 { skillStaticCache.removeAll(keepingCapacity: true) }
        skillStaticCache[path] = (mtimeSec, size, fresh.tokenEstimate, fresh.byteCount)
        return fresh
    }

    private static func readBoundedSkillStaticInfo(path: String) -> (tokenEstimate: Int64?, byteCount: Int64?) {
        guard path.hasPrefix("/") else { return (nil, nil) }
        let fd = Darwin.open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return (nil, nil) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size > 0, st.st_size <= 4 * 1024 * 1024 else {
            return (nil, nil)
        }
        let size = Int(st.st_size)
        guard let data = try? handle.read(upToCount: size), data.count == size else { return (nil, nil) }
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        let cjk = text.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
        let nonCJK = max(0, text.unicodeScalars.count - cjk)
        let est = max(1, Int64((Double(nonCJK) / 3.8 + Double(cjk)).rounded(.up)))
        return (est, Int64(data.count))
    }
}
