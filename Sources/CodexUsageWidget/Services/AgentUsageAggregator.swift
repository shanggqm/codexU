import Foundation

struct AgentUsageAggregator {
    func aggregate(
        _ runtimes: [RuntimeUsageSnapshot],
        scopes: [RuntimeScope] = RuntimeScope.allCases,
        at refreshedAt: Date,
        statistics: StatisticsContext? = nil,
        precomputedWarehouseLocal: LocalUsage? = nil
    ) -> UsageSnapshot {
        let allowed = Set(scopes)
        let byScope = Dictionary(uniqueKeysWithValues: runtimes.map { ($0.scope, $0) })
        let scoped: [RuntimeUsageSnapshot] = scopes.compactMap { byScope[$0] }
            + runtimes.filter { !allowed.contains($0.scope) && scopes.isEmpty }
        let resolvedStatistics = statistics ?? StatisticsContext(preference: .default, now: refreshedAt)
        let local = precomputedWarehouseLocal ?? aggregateLocalUsage(scoped, statistics: resolvedStatistics)
        let taskBoard = aggregateTaskBoards(scoped, at: refreshedAt)
        let messages = scoped.flatMap { runtime in
            runtime.snapshot.messages.map { "\(runtime.displayName): \($0)" }
        }

        return UsageSnapshot(
            refreshedAt: refreshedAt,
            account: nil,
            limitId: "all-runtimes",
            limitName: "All runtimes",
            quotaReadSucceeded: scoped.contains(where: { $0.snapshot.quotaReadSucceeded }),
            fiveHourQuota: nil,
            sevenDayQuota: nil,
            monthlyQuota: nil,
            credits: nil,
            cloudLifetimeTokens: nil,
            local: local,
            taskBoard: taskBoard,
            messages: messages
        )
    }

    func aggregateLocalUsage(
        _ runtimes: [RuntimeUsageSnapshot],
        statistics: StatisticsContext
    ) -> LocalUsage? {
        let locals = runtimes.compactMap { $0.snapshot.local }
        guard !locals.isEmpty else { return nil }

        let allPending = locals.allSatisfy(\.isTodayPending)
        let lifetimeTokens = locals.reduce(Int64(0)) { $0 + $1.lifetimeTokens }
        let todayTokens: Int64 = allPending
            ? 0
            : locals.reduce(Int64(0)) { $0 + ($1.isTodayPending ? 0 : $1.todayTokens) }
        let sevenDayTokens = locals.reduce(Int64(0)) { $0 + $1.sevenDayTokens }
        let threadCount = locals.reduce(0) { $0 + $1.threadCount }
        let lastUpdatedAt = locals.compactMap(\.lastUpdatedAt).max()
        let dailyBuckets = aggregateDailyBuckets(locals.flatMap(\.dailyBuckets))
        let detailedUsage = aggregateDetailedUsage(locals, allTodayPending: allPending)
        let usageTrend = aggregateUsageTrends(runtimes, statistics: statistics)
        let inferencePerformance = aggregateInferencePerformance(locals)
        let projectBoard = aggregateProjectBoards(locals.compactMap(\.projectBoard))
        let toolUsages = aggregateToolUsages(locals.flatMap(\.toolUsages))
        let skillUsages = aggregateSkillUsages(locals.flatMap(\.skillUsages))
        let recentThreads = locals.flatMap(\.recentThreads)
            .sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
            .prefix(12)

        return LocalUsage(
            lifetimeTokens: lifetimeTokens,
            todayTokens: todayTokens,
            sevenDayTokens: sevenDayTokens,
            threadCount: threadCount,
            lastUpdatedAt: lastUpdatedAt,
            dailyBuckets: dailyBuckets,
            recentThreads: Array(recentThreads),
            detailedUsage: detailedUsage,
            usageTrend: usageTrend,
            inferencePerformance: inferencePerformance,
            projectBoard: projectBoard,
            toolUsages: toolUsages,
            skillUsages: skillUsages,
            isTodayPending: allPending,
            historyMissingSources: locals.reduce(0) { $0 + $1.historyMissingSources }
        )
    }

    func aggregateUsageTrends(
        _ runtimes: [RuntimeUsageSnapshot],
        statistics: StatisticsContext
    ) -> UsageTrend? {
        let pairs = runtimes.compactMap { runtime -> (RuntimeScope, UsageTrend)? in
            guard let trend = runtime.snapshot.local?.usageTrend else { return nil }
            return (runtime.scope, trend)
        }
        guard !pairs.isEmpty else { return nil }

        var dailyTotals: [String: PricedTokenUsage] = [:]
        var modelDays: [String: [String: PricedTokenUsage]] = [:]
        var modelNames: [String: String] = [:]
        var anyApproximate = false
        var latestDate: Date?

        for (scope, trend) in pairs {
            if trend.sourceQuality == .approximate {
                anyApproximate = true
            }
            if let last = trend.dayBuckets.last?.date {
                latestDate = maxDate(latestDate, last)
            }
            for bucket in trend.dayBuckets where bucket.tokens > 0 || bucket.usage.estimatedCostUSD > 0 {
                var dayVal = dailyTotals[bucket.id] ?? .zero
                dayVal.add(
                    tokens: bucket.usage.tokens,
                    costUSD: bucket.usage.estimatedCostUSD,
                    usesReferencePricing: bucket.usage.usesReferencePricing
                )
                dailyTotals[bucket.id] = dayVal
            }

            if let modelTrends = trend.modelTrends {
                for mt in modelTrends {
                    let mid = modelUsageIdentifier(for: mt.model)
                    if let name = mt.model, !name.isEmpty {
                        modelNames[mid] = name
                    }
                    for bucket in mt.dayBuckets where bucket.tokens > 0 || bucket.usage.estimatedCostUSD > 0 {
                        var mDay = modelDays[mid]?[bucket.id] ?? .zero
                        mDay.add(
                            tokens: bucket.usage.tokens,
                            costUSD: bucket.usage.estimatedCostUSD,
                            usesReferencePricing: bucket.usage.usesReferencePricing
                        )
                        modelDays[mid, default: [:]][bucket.id] = mDay
                    }
                }
            } else {
                // Keep daily conservation invariant when a runtime has dayBuckets without modelTrends (e.g. T0 restored Claude Code).
                let syntheticID = "runtime-unattributed:\(scope.runtimeId)"
                modelNames[syntheticID] = scope.displayName
                for bucket in trend.dayBuckets where bucket.tokens > 0 || bucket.usage.estimatedCostUSD > 0 {
                    var mDay = modelDays[syntheticID]?[bucket.id] ?? .zero
                    mDay.add(
                        tokens: bucket.usage.tokens,
                        costUSD: bucket.usage.estimatedCostUSD,
                        usesReferencePricing: bucket.usage.usesReferencePricing
                    )
                    modelDays[syntheticID, default: [:]][bucket.id] = mDay
                }
            }
        }

        let effectiveStatistics: StatisticsContext
        if let latestDate,
           statistics.dayKey(for: latestDate) < statistics.dayKey(for: statistics.now),
           runtimes.compactMap(\.snapshot.local).allSatisfy(\.isTodayPending) {
            effectiveStatistics = StatisticsContext(preference: statistics.preference, now: latestDate)
        } else {
            effectiveStatistics = statistics
        }

        return CodexUsageReader().archivedTrend(
            days: dailyTotals,
            statistics: effectiveStatistics,
            models: modelDays,
            names: modelNames,
            sourceQuality: anyApproximate ? .approximate : .detailed
        )
    }

    func aggregateInferencePerformance(_ locals: [LocalUsage]) -> ModelInferencePerformanceHistory? {
        let histories = locals.compactMap(\.inferencePerformance)
        if histories.count == 1 {
            return histories[0]
        }
        return histories.first
    }

    func aggregateTaskBoards(
        _ runtimes: [RuntimeUsageSnapshot],
        scopes: [RuntimeScope]? = nil,
        at refreshedAt: Date
    ) -> TaskBoard? {
        let filtered: [RuntimeUsageSnapshot]
        if let scopes {
            let allowed = Set(scopes)
            filtered = runtimes.filter { allowed.contains($0.scope) }
        } else {
            filtered = runtimes
        }
        let boards = filtered.compactMap(\.snapshot.taskBoard)
        guard !boards.isEmpty else { return nil }

        let columnOrder: [TaskColumnKind] = [.active, .pending, .scheduled, .done]
        let columns: [TaskColumn] = columnOrder.map { kind in
            var totalCount = 0
            var mergedItems: [TaskItem] = []
            var seenKeys = Set<String>()

            for board in boards {
                guard let column = board.columns.first(where: { $0.id == kind }) else { continue }
                totalCount += column.count
                for item in column.items {
                    let uniqueKey = "\(item.sourceKind.rawValue):\(item.id)"
                    if seenKeys.insert(uniqueKey).inserted {
                        mergedItems.append(item)
                    }
                }
            }

            let sorted = sortTaskItems(mergedItems, kind: kind)
            return TaskColumn(
                id: kind,
                title: kind.rawValue,
                count: max(totalCount, sorted.count),
                items: Array(sorted.prefix(6))
            )
        }

        return TaskBoard(
            refreshedAt: boards.map(\.refreshedAt).max() ?? refreshedAt,
            columns: columns
        )
    }

    func aggregateProjectBoards(_ boards: [ProjectBoard]) -> ProjectBoard? {
        guard !boards.isEmpty else { return nil }
        let recent = mergeProjectList(boards.flatMap(\.recentProjects))
        let all = mergeProjectList(boards.flatMap(\.allProjects))
        guard !recent.isEmpty || !all.isEmpty else { return nil }
        return ProjectBoard(
            recentProjects: Array(recent.prefix(24)),
            allProjects: Array(all.prefix(24))
        )
    }

    func aggregateToolUsages(_ tools: [ToolUsage]) -> [ToolUsage] {
        var map: [String: ToolUsage] = [:]
        for tool in tools {
            if let existing = map[tool.id] {
                map[tool.id] = ToolUsage(
                    id: existing.id,
                    name: existing.name,
                    category: existing.category,
                    callCount: existing.callCount + tool.callCount,
                    estimatedTokens: addOptional(existing.estimatedTokens, tool.estimatedTokens),
                    estimatedCostUSD: addOptional(existing.estimatedCostUSD, tool.estimatedCostUSD)
                )
            } else {
                map[tool.id] = tool
            }
        }
        return map.values.sorted { lhs, rhs in
            if lhs.callCount != rhs.callCount { return lhs.callCount > rhs.callCount }
            return lhs.name < rhs.name
        }
    }

    func aggregateSkillUsages(_ skills: [SkillUsage]) -> [SkillUsage] {
        let fm = FileManager.default
        var resolvedPathCache: [String: String] = [:]

        func canonicalSkillKey(_ skill: SkillUsage) -> (key: String, canonicalPath: String) {
            let trimmed = skill.path.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("/") {
                if let cached = resolvedPathCache[trimmed] {
                    return (cached, cached)
                }
                let std = URL(fileURLWithPath: trimmed).standardizedFileURL
                let canonical = fm.fileExists(atPath: std.path)
                    ? std.resolvingSymlinksInPath().path
                    : std.path
                resolvedPathCache[trimmed] = canonical
                return (canonical, canonical)
            }
            return (skill.id, skill.path)
        }

        struct SkillAccum {
            var id: String
            var name: String
            var path: String
            var sourceLabels: [String]
            var loadCount: Int
            var threadCount: Int
            var staticTokenEstimate: Int64?
            var staticByteCount: Int64?
            var lastLoadedAt: Date?
        }

        var map: [String: SkillAccum] = [:]
        for skill in skills {
            let (key, canonicalPath) = canonicalSkillKey(skill)
            if var existing = map[key] {
                existing.loadCount += skill.loadCount
                existing.threadCount += skill.threadCount
                existing.staticTokenEstimate = existing.staticTokenEstimate ?? skill.staticTokenEstimate
                existing.staticByteCount = existing.staticByteCount ?? skill.staticByteCount
                existing.lastLoadedAt = maxDate(existing.lastLoadedAt, skill.lastLoadedAt)
                for part in skill.sourceLabel.components(separatedBy: " · ") {
                    let clean = part.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty, !existing.sourceLabels.contains(clean) {
                        existing.sourceLabels.append(clean)
                    }
                }
                map[key] = existing
            } else {
                let parts = skill.sourceLabel
                    .components(separatedBy: " · ")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                map[key] = SkillAccum(
                    id: key,
                    name: skill.name,
                    path: canonicalPath,
                    sourceLabels: parts,
                    loadCount: skill.loadCount,
                    threadCount: skill.threadCount,
                    staticTokenEstimate: skill.staticTokenEstimate,
                    staticByteCount: skill.staticByteCount,
                    lastLoadedAt: skill.lastLoadedAt
                )
            }
        }

        return map.values.map { acc in
            SkillUsage(
                id: acc.id,
                name: acc.name,
                path: acc.path,
                sourceLabel: acc.sourceLabels.joined(separator: " · "),
                loadCount: acc.loadCount,
                threadCount: acc.threadCount,
                staticTokenEstimate: acc.staticTokenEstimate,
                staticByteCount: acc.staticByteCount,
                lastLoadedAt: acc.lastLoadedAt
            )
        }
        .sorted { lhs, rhs in
            if lhs.loadCount != rhs.loadCount { return lhs.loadCount > rhs.loadCount }
            return lhs.name < rhs.name
        }
    }

    private func mergeProjectList(_ projects: [ProjectUsage]) -> [ProjectUsage] {
        guard !projects.isEmpty else { return [] }
        var map: [String: AggregatedProject] = [:]
        for project in projects {
            let canonical = canonicalAggregateProjectKey(
                rawKey: project.id,
                rawName: project.name,
                fullPath: project.fullPath
            )
            var current = map[canonical.key] ?? AggregatedProject(
                id: canonical.key,
                name: canonical.displayName,
                fullPath: canonical.fullPath
            )
            current.add(project)
            map[canonical.key] = current
        }

        return map.values.map { $0.makeProject() }
            .sorted { lhs, rhs in
                if lhs.tokens != rhs.tokens { return lhs.tokens > rhs.tokens }
                let leftDate = lhs.lastActiveAt ?? .distantPast
                let rightDate = rhs.lastActiveAt ?? .distantPast
                if leftDate != rightDate { return leftDate > rightDate }
                return lhs.id < rhs.id
            }
    }

    private func sortTaskItems(_ items: [TaskItem], kind: TaskColumnKind) -> [TaskItem] {
        if kind == .scheduled {
            return items.sorted { lhs, rhs in
                switch (lhs.nextRunAt, rhs.nextRunAt) {
                case let (left?, right?) where left != right:
                    return left < right
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    if lhs.title != rhs.title { return lhs.title < rhs.title }
                    return lhs.id < rhs.id
                }
            }
        }
        return items.sorted { lhs, rhs in
            switch (lhs.updatedAt, rhs.updatedAt) {
            case let (left?, right?) where left != right:
                return left > right
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                return lhs.id < rhs.id
            }
        }
    }

    private func aggregateDailyBuckets(_ buckets: [DailyTokenBucket]) -> [DailyTokenBucket] {
        var totals: [String: (label: String, tokens: Int64)] = [:]
        for bucket in buckets {
            var current = totals[bucket.id] ?? (bucket.label, 0)
            current.tokens += bucket.tokens
            totals[bucket.id] = current
        }
        return totals
            .map { DailyTokenBucket(id: $0.key, label: $0.value.label, tokens: $0.value.tokens) }
            .sorted { $0.id < $1.id }
    }

    private func aggregateDetailedUsage(_ locals: [LocalUsage], allTodayPending: Bool) -> DetailedUsage? {
        let pairs = locals.compactMap { local -> (LocalUsage, DetailedUsage)? in
            guard let detailed = local.detailedUsage else { return nil }
            return (local, detailed)
        }
        guard !pairs.isEmpty else { return nil }
        var today = PricedTokenUsage.zero
        var sevenDay = PricedTokenUsage.zero
        var month = PricedTokenUsage.zero
        var lifetime = PricedTokenUsage.zero
        var parsedFileCount = 0
        var tokenEventCount = 0

        for (local, value) in pairs {
            if !allTodayPending && !local.isTodayPending {
                today.add(
                    tokens: value.today.tokens,
                    costUSD: value.today.estimatedCostUSD,
                    usesReferencePricing: value.today.usesReferencePricing
                )
            }
            sevenDay.add(
                tokens: value.sevenDay.tokens,
                costUSD: value.sevenDay.estimatedCostUSD,
                usesReferencePricing: value.sevenDay.usesReferencePricing
            )
            month.add(
                tokens: value.month.tokens,
                costUSD: value.month.estimatedCostUSD,
                usesReferencePricing: value.month.usesReferencePricing
            )
            lifetime.add(
                tokens: value.lifetime.tokens,
                costUSD: value.lifetime.estimatedCostUSD,
                usesReferencePricing: value.lifetime.usesReferencePricing
            )
            parsedFileCount += value.parsedFileCount
            tokenEventCount += value.tokenEventCount
        }

        return DetailedUsage(
            today: allTodayPending ? .zero : today,
            sevenDay: sevenDay,
            month: month,
            lifetime: lifetime,
            parsedFileCount: parsedFileCount,
            tokenEventCount: tokenEventCount
        )
    }
}

private struct AggregatedProject {
    let id: String
    let name: String
    let fullPath: String
    var tokens: Int64 = 0
    var estimatedCostUSD: Double?
    var threadCount: Int = 0
    var lastActiveAt: Date?
    var sourceQuality: UsageSourceQuality = .detailed

    init(id: String, name: String, fullPath: String) {
        self.id = id
        self.name = name
        self.fullPath = fullPath
    }

    mutating func add(_ project: ProjectUsage) {
        tokens += project.tokens
        estimatedCostUSD = addOptional(estimatedCostUSD, project.estimatedCostUSD)
        threadCount += project.threadCount
        lastActiveAt = maxDate(lastActiveAt, project.lastActiveAt)
        if project.sourceQuality == .approximate {
            sourceQuality = .approximate
        }
    }

    func makeProject() -> ProjectUsage {
        ProjectUsage(
            id: id,
            name: name,
            fullPath: fullPath,
            tokens: tokens,
            estimatedCostUSD: estimatedCostUSD,
            threadCount: max(threadCount, 1),
            lastActiveAt: lastActiveAt,
            sourceQuality: sourceQuality
        )
    }
}

private func addOptional(_ lhs: Int64?, _ rhs: Int64?) -> Int64? {
    switch (lhs, rhs) {
    case let (left?, right?):
        return left + right
    case let (left?, nil):
        return left
    case let (nil, right?):
        return right
    case (nil, nil):
        return nil
    }
}

private func addOptional(_ lhs: Double?, _ rhs: Double?) -> Double? {
    switch (lhs, rhs) {
    case let (left?, right?):
        return left + right
    case let (left?, nil):
        return left
    case let (nil, right?):
        return right
    case (nil, nil):
        return nil
    }
}

private func maxDate(_ lhs: Date?, _ rhs: Date?) -> Date? {
    switch (lhs, rhs) {
    case let (left?, right?):
        return max(left, right)
    case let (left?, nil):
        return left
    case let (nil, right?):
        return right
    case (nil, nil):
        return nil
    }
}
