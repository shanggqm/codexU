import Foundation

struct ClaudeCodeRuntimeProvider: RuntimeUsageProvider {
    let scope: RuntimeScope = .claudeCode

    func loadSnapshot(context: RuntimeLoadContext) -> RuntimeUsageSnapshot {
        var messages: [String] = []
        let local = loadLocalUsage(context: context, messages: &messages)
        let statusLine = ClaudeCodeStatusLineSnapshotReader().load(context: context, messages: &messages)
        let taskBoard = ClaudeCodeTaskReader().loadTaskBoard(context: context, messages: &messages)
        return makeSnapshot(context: context, local: local, statusLine: statusLine, taskBoard: taskBoard, messages: messages)
    }

    func loadQuotaSnapshot(context: RuntimeLoadContext) -> RuntimeUsageSnapshot {
        var messages: [String] = []
        let statusLine = ClaudeCodeStatusLineSnapshotReader().load(context: context, messages: &messages)
        return makeSnapshot(context: context, local: nil, statusLine: statusLine, taskBoard: nil, messages: messages)
    }

    func loadLocalSnapshot(context: RuntimeLoadContext) -> RuntimeUsageSnapshot {
        var messages: [String] = []
        let local = loadLocalUsage(context: context, messages: &messages)
        let statusLine = ClaudeStatusLineSnapshot(exists: false, capturedAt: nil, primary: nil, secondary: nil, isStale: false)
        return makeSnapshot(context: context, local: local, statusLine: statusLine, taskBoard: nil, messages: messages)
    }

    private func loadLocalUsage(context: RuntimeLoadContext, messages: inout [String]) -> LocalUsage? {
        let transcriptLocal = ClaudeCodeTranscriptReader().loadLocalUsage(context: context, messages: &messages)
        return Self.applyNativeFallbacks(to: transcriptLocal, context: context, messages: &messages)
    }

    static func applyNativeFallbacks(
        to transcriptLocal: LocalUsage?,
        context: RuntimeLoadContext,
        messages: inout [String]
    ) -> LocalUsage? {
        let statsFallback = ClaudeCodeStatsCacheReader().loadFallbackLocalUsage(context: context, messages: &messages)
        let globalSkills = ClaudeCodeGlobalStateReader().loadSkillUsages(context: context, messages: &messages)
        let local = mergeClaudeLocalUsage(transcriptLocal ?? statsFallback, globalSkills: globalSkills)
        if local == nil {
            messages.append("暂无 Claude Code 本机用量记录")
        }
        return local
    }

    private func makeSnapshot(
        context: RuntimeLoadContext,
        local: LocalUsage?,
        statusLine: ClaudeStatusLineSnapshot,
        taskBoard: TaskBoard?,
        messages: [String]
    ) -> RuntimeUsageSnapshot {
        let status = makeStatus(local: local, statusLine: statusLine)
        let snapshot = UsageSnapshot(
            refreshedAt: local == nil ? (statusLine.capturedAt ?? context.now) : context.now,
            account: AccountInfo(type: "local", planType: "Claude Code", emailPresent: false),
            limitId: scope.runtimeId,
            limitName: "Claude Code local",
            quotaReadSucceeded: statusLine.hasQuota,
            fiveHourQuota: statusLine.primary,
            sevenDayQuota: statusLine.secondary,
            monthlyQuota: nil,
            credits: nil,
            cloudLifetimeTokens: nil,
            local: local,
            taskBoard: taskBoard,
            messages: messages
        )

        return RuntimeUsageSnapshot(
            scope: scope,
            snapshot: snapshot,
            status: status,
            quotaSourceLabel: statusLine.hasQuota ? "Claude statusLine + local records" : "Local records; quota needs statusLine",
            usageSourceLabel: "Claude Code local transcripts"
        )
    }

    func loadTaskBoard(context: RuntimeLoadContext) -> TaskBoard? {
        var messages: [String] = []
        return ClaudeCodeTaskReader().loadTaskBoard(context: context, messages: &messages)
    }

    private func makeStatus(local: LocalUsage?, statusLine: ClaudeStatusLineSnapshot) -> RuntimeMenuStatus {
        if statusLine.isStale {
            return .stale
        }
        if statusLine.hasQuota {
            return .available
        }
        if local != nil {
            return statusLine.exists ? .localOnly : .snapshotNeeded
        }
        return statusLine.exists ? .localOnly : .unavailable
    }
}

private final class ClaudeCodeTranscriptReader {
    private let fileManager = FileManager.default
    private let cacheVersion = 3
    private let maximumCacheBytes: Int64 = 128 * 1_024 * 1_024

    func loadLocalUsage(context: RuntimeLoadContext, messages: inout [String]) -> LocalUsage? {
        let projectsRoot = context.homeDirectory
            .appendingPathComponent(".claude", isDirectory: true)
            .appendingPathComponent("projects", isDirectory: true)

        guard fileManager.fileExists(atPath: projectsRoot.path) else {
            messages.append("未找到 ~/.claude/projects")
            return nil
        }

        let transcriptFiles = enumerateJSONLFiles(under: projectsRoot)
        guard !transcriptFiles.isEmpty else {
            messages.append("未找到 Claude Code transcript JSONL")
            return nil
        }

        let cacheState = readCache(context: context)
        var cache = cacheState.cache
        var summaries: [ClaudeTranscriptSummary] = []
        var cacheChanged = cacheState.usesLegacySecondPrecision
        let livePaths = Set(transcriptFiles.map(\.path))

        if cache.entries.keys.contains(where: { !livePaths.contains($0) }) {
            cache.entries = cache.entries.filter { livePaths.contains($0.key) }
            cacheChanged = true
        }

        for file in transcriptFiles {
            guard let fingerprint = fingerprint(for: file) else { continue }
            let key = file.path
            if let entry = cache.entries[key],
               entry.matches(fingerprint)
                || (cacheState.usesLegacySecondPrecision && entry.matchesLegacySecond(fingerprint)) {
                if !entry.matches(fingerprint) {
                    cache.entries[key] = entry.updatingFingerprint(fingerprint)
                    cacheChanged = true
                }
                summaries.append(entry.summary)
                continue
            }

            let summary = parseTranscript(file: file, fingerprint: fingerprint)
            cache.entries[key] = ClaudeSessionCacheEntry(
                fileSize: fingerprint.fileSize,
                modificationTimeNanoseconds: fingerprint.modificationTimeNanoseconds,
                summary: summary
            )
            cacheChanged = true
            summaries.append(summary)
        }

        if cacheChanged, !writeCache(cache, context: context) {
            messages.append("Claude Code 本地缓存写入失败")
        }

        return makeLocalUsage(from: summaries, context: context, messages: &messages)
    }

    private func enumerateJSONLFiles(under root: URL) -> [URL] {
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return enumerator.compactMap { item in
            guard let url = item as? URL, url.pathExtension == "jsonl" else { return nil }
            return url
        }.sorted { $0.path < $1.path }
    }

    fileprivate func parseTranscript(file: URL, fingerprint: ClaudeFileFingerprint) -> ClaudeTranscriptSummary {
        let sessionId = file.deletingPathExtension().lastPathComponent
        var summary = ClaudeTranscriptSummary(
            filePath: file.path,
            sessionId: sessionId,
            projectPath: inferClaudeProjectPath(from: file),
            model: nil,
            lastActiveAt: fingerprint.modificationDate,
            deltas: [],
            toolCalls: [:],
            skillLoads: []
        )
        var seenMessageIds = Set<String>()

        guard let handle = try? FileHandle(forReadingFrom: file) else {
            return summary
        }
        defer { try? handle.close() }

        func parseLine(_ lineData: Data) {
            guard let line = String(data: lineData, encoding: .utf8) else { return }
            guard line.contains("\"usage\"") || line.contains("\"tool_use\"") || line.contains("attribution") else {
                return
            }
            guard let object = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                return
            }

            let message = object["message"] as? [String: Any]
            let timestamp = claudeDateValue(object["timestamp"]) ?? fingerprint.modificationDate ?? Date()
            let projectPath = claudeStringValue(object["cwd"])
                ?? claudeStringValue(object["projectPath"])
                ?? summary.projectPath
            let model = claudeStringValue(message?["model"]) ?? claudeStringValue(object["model"]) ?? summary.model
            summary.projectPath = projectPath
            summary.model = model
            summary.lastActiveAt = maxDate(summary.lastActiveAt, timestamp)

            if let skillName = claudeStringValue(object["attributionSkill"])
                ?? claudeStringValue(object["attribution_skill"])
                ?? claudeStringValue(message?["attributionSkill"])
                ?? claudeStringValue(message?["attribution_skill"]) {
                summary.skillLoads.append(ClaudeSkillLoad(name: skillName, path: nil, date: timestamp))
            }

            parseToolCalls(from: message?["content"], at: timestamp, summary: &summary)

            guard let usage = message?["usage"] as? [String: Any],
                  let parsedUsage = try? parseClaudeUsageAndTier(usage, message: message),
                  !parsedUsage.tokens.isZero else {
                return
            }

            let messageId = claudeStringValue(message?["id"])
                ?? claudeStringValue(object["uuid"])
                ?? claudeStringValue(object["id"])
            if let messageId, seenMessageIds.contains(messageId) {
                return
            }
            if let messageId {
                seenMessageIds.insert(messageId)
            }

            summary.deltas.append(ClaudeUsageDelta(
                messageId: messageId,
                date: timestamp,
                tokens: parsedUsage.tokens,
                model: model,
                projectPath: projectPath,
                sessionId: sessionId,
                serviceTier: parsedUsage.serviceTier
            ))
        }

        let maximumLineBytes = 4 * 1_024 * 1_024
        var buffer = Data()
        var droppingOversizedLine = false
        while true {
            let chunk = try? handle.read(upToCount: 64 * 1_024)
            guard let chunk, !chunk.isEmpty else { break }
            buffer.append(chunk)

            while let newline = buffer.firstIndex(of: 10) {
                let lineData = buffer.subdata(in: buffer.startIndex..<newline)
                buffer.removeSubrange(buffer.startIndex...newline)
                if !droppingOversizedLine, lineData.count <= maximumLineBytes, !lineData.isEmpty {
                    parseLine(lineData)
                }
                droppingOversizedLine = false
            }
            if buffer.count > maximumLineBytes {
                buffer.removeAll(keepingCapacity: false)
                droppingOversizedLine = true
            }
        }
        if !droppingOversizedLine, !buffer.isEmpty, buffer.count <= maximumLineBytes {
            parseLine(buffer)
        }

        return summary
    }

    private func parseToolCalls(from content: Any?, at date: Date, summary: inout ClaudeTranscriptSummary) {
        guard let items = content as? [Any] else { return }
        for item in items {
            guard let itemObject = item as? [String: Any],
                  claudeStringValue(itemObject["type"]) == "tool_use",
                  let name = claudeStringValue(itemObject["name"]),
                  !name.isEmpty else {
                continue
            }

            summary.toolCalls[name, default: 0] += 1
            if name.lowercased().contains("skill") {
                summary.skillLoads.append(ClaudeSkillLoad(name: name, path: nil, date: date))
            }
        }
    }

    private func parseUsage(_ usage: [String: Any]) -> TokenBreakdown? {
        try? parseClaudeUsageAndTier(usage, message: nil).tokens
    }

    private func makeLocalUsage(
        from summaries: [ClaudeTranscriptSummary],
        context: RuntimeLoadContext,
        messages: inout [String]
    ) -> LocalUsage? {
        let statistics = context.statistics
        let now = statistics.now
        var uniqueDeltas: [ClaudeUsageDelta] = []
        var seenMessageIds = Set<String>()
        for delta in summaries.flatMap(\.deltas) {
            if let messageId = delta.messageId {
                if seenMessageIds.contains(messageId) {
                    continue
                }
                seenMessageIds.insert(messageId)
            }
            uniqueDeltas.append(delta)
        }

        guard !uniqueDeltas.isEmpty else {
            messages.append("Claude Code transcript 中未找到 usage 事件")
            return nil
        }

        uniqueDeltas.sort { $0.date < $1.date }

        let calendar = statistics.calendar
        let dayStart = calendar.startOfDay(for: now)
        let sevenDayStart = calendar.date(byAdding: .day, value: -6, to: dayStart) ?? dayStart
        let previousSevenDayStart = calendar.date(byAdding: .day, value: -13, to: dayStart) ?? dayStart
        let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? dayStart

        var today = PricedTokenUsage.zero
        var sevenDay = PricedTokenUsage.zero
        var previousSevenDay = PricedTokenUsage.zero
        var month = PricedTokenUsage.zero
        var lifetime = PricedTokenUsage.zero
        var dailyUsage: [String: (date: Date, usage: PricedTokenUsage)] = [:]
        var projects: [String: ClaudeProjectAccumulator] = [:]

        for delta in uniqueDeltas {
            let price = claudeModelPrice(for: delta.model)
            let cost = claudeEstimatedCostUSD(tokens: delta.tokens, model: delta.model, serviceTier: delta.serviceTier)
            let usesRef = price.isReference(serviceTier: delta.serviceTier)
            lifetime.add(tokens: delta.tokens, costUSD: cost, usesReferencePricing: usesRef)
            if delta.date >= monthStart {
                month.add(tokens: delta.tokens, costUSD: cost, usesReferencePricing: usesRef)
            }
            if delta.date >= sevenDayStart {
                sevenDay.add(tokens: delta.tokens, costUSD: cost, usesReferencePricing: usesRef)
            }
            if delta.date >= previousSevenDayStart && delta.date < sevenDayStart {
                previousSevenDay.add(tokens: delta.tokens, costUSD: cost, usesReferencePricing: usesRef)
            }
            if delta.date >= dayStart {
                today.add(tokens: delta.tokens, costUSD: cost, usesReferencePricing: usesRef)
            }

            let bucketDate = calendar.startOfDay(for: delta.date)
            let key = statistics.dayKey(for: bucketDate)
            var dayUsage = dailyUsage[key]?.usage ?? .zero
            dayUsage.add(tokens: delta.tokens, costUSD: cost, usesReferencePricing: usesRef)
            dailyUsage[key] = (bucketDate, dayUsage)

            let projectPath = delta.projectPath.isEmpty ? "Claude Code" : delta.projectPath
            var project = projects[projectPath] ?? ClaudeProjectAccumulator(path: projectPath)
            project.add(delta: delta, costUSD: cost)
            projects[projectPath] = project
        }

        let detailed = DetailedUsage(
            today: today,
            sevenDay: sevenDay,
            month: month,
            lifetime: lifetime,
            parsedFileCount: summaries.count,
            tokenEventCount: uniqueDeltas.count
        )
        let dailyBuckets = makeSevenDayBuckets(dailyUsage: dailyUsage, now: now, calendar: calendar)
        let usageTrend = makeUsageTrend(
            dailyUsage: dailyUsage,
            sevenDay: sevenDay,
            previousSevenDay: previousSevenDay,
            month: month,
            now: now,
            calendar: calendar
        )
        let projectUsages = projects.values
            .map { $0.makeProject() }
            .sorted {
                if $0.tokens == $1.tokens {
                    return ($0.lastActiveAt ?? .distantPast) > ($1.lastActiveAt ?? .distantPast)
                }
                return $0.tokens > $1.tokens
            }
        let recentThreads = makeRecentThreads(from: summaries)
        let toolUsages = makeToolUsages(from: summaries, lifetime: lifetime)
        let skillUsages = makeSkillUsages(from: summaries, context: context)

        let unknownModelCount = uniqueDeltas.filter { claudeModelPrice(for: $0.model).isReference(serviceTier: $0.serviceTier) }.count
        if unknownModelCount > 0 {
            messages.append("部分 Claude Code 用量按参考费率折算，估算不代表实际账单")
        }

        return LocalUsage(
            lifetimeTokens: lifetime.tokens.visibleTotalTokens,
            todayTokens: today.tokens.visibleTotalTokens,
            sevenDayTokens: sevenDay.tokens.visibleTotalTokens,
            threadCount: max(summaries.count, 1),
            lastUpdatedAt: summaries.compactMap(\.lastActiveAt).max(),
            dailyBuckets: dailyBuckets,
            recentThreads: recentThreads,
            detailedUsage: detailed,
            usageTrend: usageTrend,
            inferencePerformance: nil,
            projectBoard: ProjectBoard(recentProjects: Array(projectUsages.prefix(8)), allProjects: projectUsages),
            toolUsages: toolUsages,
            skillUsages: skillUsages
        )
    }

    private func makeSevenDayBuckets(
        dailyUsage: [String: (date: Date, usage: PricedTokenUsage)],
        now: Date,
        calendar: Calendar
    ) -> [DailyTokenBucket] {
        let labelFormatter = DateFormatter()
        labelFormatter.calendar = calendar
        labelFormatter.timeZone = calendar.timeZone
        labelFormatter.locale = Locale(identifier: "zh_CN")
        labelFormatter.dateFormat = "E"
        let start = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)) ?? now

        return (0..<7).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            let key = claudeDayKey(date, calendar: calendar)
            return DailyTokenBucket(
                id: key,
                label: labelFormatter.string(from: date),
                tokens: dailyUsage[key]?.usage.tokens.visibleTotalTokens ?? 0
            )
        }
    }

    private func makeUsageTrend(
        dailyUsage: [String: (date: Date, usage: PricedTokenUsage)],
        sevenDay: PricedTokenUsage,
        previousSevenDay: PricedTokenUsage,
        month: PricedTokenUsage,
        now: Date,
        calendar: Calendar
    ) -> UsageTrend {
        let start = calendar.date(byAdding: .day, value: -179, to: calendar.startOfDay(for: now)) ?? now
        var buckets: [UsageDayBucket] = []
        var heatmapDays: [UsageHeatmapDay] = []

        for offset in 0..<180 {
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { continue }
            let key = claudeDayKey(date, calendar: calendar)
            let usage = dailyUsage[key]?.usage ?? .zero
            buckets.append(UsageDayBucket(id: key, date: date, usage: usage, sourceQuality: .detailed))
            heatmapDays.append(UsageHeatmapDay(id: key, date: date, usage: usage, isFuture: date > now))
        }

        let activeBuckets = buckets.filter { $0.tokens > 0 }
        let peak = activeBuckets.max { $0.tokens < $1.tokens }
        let previousTokens = previousSevenDay.tokens.visibleTotalTokens
        let currentTokens = sevenDay.tokens.visibleTotalTokens
        let changePercent: Double?
        if previousTokens > 0 {
            changePercent = (Double(currentTokens - previousTokens) / Double(previousTokens)) * 100
        } else {
            changePercent = nil
        }

        let summary = UsageTrendSummary(
            sevenDay: sevenDay,
            dailyAverageTokens: currentTokens / 7,
            peakDay: peak,
            changePercent: changePercent,
            isNewActivity: previousTokens == 0 && currentTokens > 0
        )
        let thresholds = makeHeatmapThresholds(activeBuckets.map(\.tokens))
        let heatmapWeeks = stride(from: 0, to: heatmapDays.count, by: 7).map { start in
            Array(heatmapDays[start..<min(start + 7, heatmapDays.count)])
        }

        return UsageTrend(
            dayBuckets: buckets,
            heatmapWeeks: heatmapWeeks,
            heatmapThresholds: thresholds,
            summary: summary,
            modelTrends: nil,
            month: month,
            projectedMonthCostUSD: projectedMonthCost(monthCost: month.estimatedCostUSD, now: now, calendar: calendar),
            activeDayCount: activeBuckets.count,
            sourceQuality: .detailed
        )
    }

    private func makeHeatmapThresholds(_ tokens: [Int64]) -> [Int64] {
        let sorted = tokens.filter { $0 > 0 }.sorted()
        guard !sorted.isEmpty else { return [1, 10, 100, 1000] }
        func percentile(_ value: Double) -> Int64 {
            let index = min(sorted.count - 1, max(0, Int((Double(sorted.count - 1) * value).rounded())))
            return max(sorted[index], 1)
        }
        return [percentile(0.25), percentile(0.5), percentile(0.75), percentile(0.95)]
    }

    private func projectedMonthCost(monthCost: Double, now: Date, calendar: Calendar) -> Double? {
        let day = calendar.component(.day, from: now)
        guard day > 0,
              let range = calendar.range(of: .day, in: .month, for: now) else {
            return nil
        }
        return monthCost / Double(day) * Double(range.count)
    }

    private func makeRecentThreads(from summaries: [ClaudeTranscriptSummary]) -> [LocalThread] {
        summaries.map { summary in
            let tokens = summary.deltas.reduce(Int64(0)) { $0 + $1.tokens.visibleTotalTokens }
            return LocalThread(
                id: summary.sessionId,
                title: claudeShortWorkspaceName(summary.projectPath),
                tokens: tokens,
                updatedAt: summary.lastActiveAt,
                model: summary.model,
                cwd: summary.projectPath,
                archived: false
            )
        }
        .sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
        .prefix(12)
        .map { $0 }
    }

    private func makeToolUsages(from summaries: [ClaudeTranscriptSummary], lifetime: PricedTokenUsage) -> [ToolUsage] {
        var calls: [String: Int] = [:]
        for summary in summaries {
            for (name, count) in summary.toolCalls {
                calls[name, default: 0] += count
            }
        }

        let totalCalls = max(calls.values.reduce(0, +), 1)
        let tokensPerCall = lifetime.tokens.visibleTotalTokens / Int64(totalCalls)
        let costPerCall = lifetime.estimatedCostUSD / Double(totalCalls)

        return calls.map { name, count in
            ToolUsage(
                id: name,
                name: name,
                category: claudeToolCategory(for: name),
                callCount: count,
                estimatedTokens: tokensPerCall > 0 ? tokensPerCall * Int64(count) : nil,
                estimatedCostUSD: costPerCall > 0 ? costPerCall * Double(count) : nil
            )
        }
        .sorted { $0.callCount > $1.callCount }
    }

    private func makeSkillUsages(
        from summaries: [ClaudeTranscriptSummary],
        context: RuntimeLoadContext
    ) -> [SkillUsage] {
        let resolver = ClaudeSkillPathResolver()
        var resolutionCache: [String: ClaudeSkillFileResolution?] = [:]
        var map: [String: ClaudeSkillAccumulator] = [:]
        for summary in summaries {
            for skill in summary.skillLoads {
                let resolutionKey = "\(summary.projectPath)|\(skill.path ?? "")|\(skill.name)"
                let resolution: ClaudeSkillFileResolution?
                if let cached = resolutionCache[resolutionKey] {
                    resolution = cached
                } else {
                    let resolved = resolver.resolve(
                        name: skill.name,
                        explicitPath: skill.path,
                        projectPath: summary.projectPath,
                        homeDirectory: context.homeDirectory
                    )
                    resolutionCache[resolutionKey] = resolved
                    resolution = resolved
                }

                let key = resolution?.path ?? "claude-skill:\(skill.name)"
                var current = map[key] ?? ClaudeSkillAccumulator(
                    id: key,
                    name: skill.name,
                    path: resolution?.path ?? skill.name,
                    sourceLabel: resolution == nil
                        ? "Claude Code transcript"
                        : "Claude Code transcript · inferred path",
                    staticTokenEstimate: resolution?.staticTokenEstimate,
                    staticByteCount: resolution?.staticByteCount
                )
                current.add(sessionId: summary.sessionId, at: skill.date)
                map[key] = current
            }
        }
        return map.values.map { $0.makeSkillUsage() }
            .sorted { $0.loadCount > $1.loadCount }
    }

    private func readCache(
        context: RuntimeLoadContext
    ) -> (cache: ClaudeSessionDiskCache, usesLegacySecondPrecision: Bool) {
        let url = cacheURL(context: context)
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              Int64(values.fileSize ?? 0) <= maximumCacheBytes,
              let data = try? Data(contentsOf: url) else {
            return (ClaudeSessionDiskCache(version: cacheVersion, entries: [:]), false)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        guard let cache = try? decoder.decode(ClaudeSessionDiskCache.self, from: data),
              cache.version == cacheVersion else {
            let legacyDecoder = JSONDecoder()
            legacyDecoder.dateDecodingStrategy = .iso8601
            guard let legacy = try? legacyDecoder.decode(LegacyClaudeSessionDiskCache.self, from: data),
                  legacy.version == 1 else {
                return (ClaudeSessionDiskCache(version: cacheVersion, entries: [:]), false)
            }
            let migrated = legacy.entries.mapValues { entry in
                ClaudeSessionCacheEntry(
                    fileSize: entry.fileSize,
                    modificationTimeNanoseconds: entry.modificationDate.map(epochNanoseconds),
                    summary: entry.summary
                )
            }
            return (ClaudeSessionDiskCache(version: cacheVersion, entries: migrated), true)
        }
        return (cache, false)
    }

    private func writeCache(_ cache: ClaudeSessionDiskCache, context: RuntimeLoadContext) -> Bool {
        let url = cacheURL(context: context)
        do {
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .millisecondsSince1970
            let data = try encoder.encode(cache)
            guard Int64(data.count) <= maximumCacheBytes else { return false }
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func cacheURL(context: RuntimeLoadContext) -> URL {
        context.cacheDirectory
            .appendingPathComponent("claude-code", isDirectory: true)
            .appendingPathComponent("session-usage-v1.json")
    }

    fileprivate func fingerprint(for file: URL) -> ClaudeFileFingerprint? {
        guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else {
            return nil
        }
        return ClaudeFileFingerprint(
            fileSize: Int64(values.fileSize ?? 0),
            modificationDate: values.contentModificationDate,
            modificationTimeNanoseconds: values.contentModificationDate.map(epochNanoseconds)
        )
    }
}

private final class ClaudeCodeStatsCacheReader {
    func loadFallbackLocalUsage(context: RuntimeLoadContext, messages: inout [String]) -> LocalUsage? {
        let url = context.homeDirectory
            .appendingPathComponent(".claude", isDirectory: true)
            .appendingPathComponent("stats-cache.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let todayTokens = claudeInt64Value(object["todayTokens"]) ?? claudeInt64Value(object["today_tokens"]) ?? 0
        let sevenDayTokens = claudeInt64Value(object["sevenDayTokens"]) ?? claudeInt64Value(object["seven_day_tokens"]) ?? 0
        let lifetimeTokens = claudeInt64Value(object["totalTokens"]) ?? claudeInt64Value(object["total_tokens"]) ?? max(todayTokens, sevenDayTokens)
        guard lifetimeTokens > 0 else { return nil }

        let tokens = TokenBreakdown(
            inputTokens: lifetimeTokens,
            cachedInputTokens: 0,
            outputTokens: 0,
            reasoningOutputTokens: 0,
            totalTokens: lifetimeTokens
        )
        let usage = PricedTokenUsage(tokens: tokens, estimatedCostUSD: claudeDoubleValue(object["totalCostUSD"]) ?? claudeDoubleValue(object["total_cost_usd"]) ?? 0)
        let detailed = DetailedUsage(
            today: PricedTokenUsage(tokens: TokenBreakdown(inputTokens: todayTokens, cachedInputTokens: 0, outputTokens: 0, reasoningOutputTokens: 0, totalTokens: todayTokens), estimatedCostUSD: 0),
            sevenDay: PricedTokenUsage(tokens: TokenBreakdown(inputTokens: sevenDayTokens, cachedInputTokens: 0, outputTokens: 0, reasoningOutputTokens: 0, totalTokens: sevenDayTokens), estimatedCostUSD: 0),
            month: usage,
            lifetime: usage,
            parsedFileCount: 1,
            tokenEventCount: 0
        )
        messages.append("Claude Code 使用 stats-cache fallback；详细拆分不可用")

        return LocalUsage(
            lifetimeTokens: lifetimeTokens,
            todayTokens: todayTokens,
            sevenDayTokens: sevenDayTokens,
            threadCount: 0,
            lastUpdatedAt: claudeDateValue(object["updatedAt"]) ?? claudeDateValue(object["updated_at"]),
            dailyBuckets: [],
            recentThreads: [],
            detailedUsage: detailed,
            usageTrend: nil,
            inferencePerformance: nil,
            projectBoard: nil,
            toolUsages: [],
            skillUsages: []
        )
    }
}

private final class ClaudeCodeGlobalStateReader {
    func loadSkillUsages(context: RuntimeLoadContext, messages: inout [String]) -> [SkillUsage] {
        let url = context.homeDirectory.appendingPathComponent(".claude.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        guard let skillUsage = object["skillUsage"] as? [String: Any]
            ?? object["skill_usage"] as? [String: Any] else {
            return []
        }

        let resolver = ClaudeSkillPathResolver()
        return skillUsage.compactMap { name, rawValue in
            let count: Int
            let lastLoadedAt: Date?
            if let number = rawValue as? NSNumber {
                count = number.intValue
                lastLoadedAt = nil
            } else if let item = rawValue as? [String: Any] {
                count = Int(claudeInt64Value(item["loadCount"]) ?? claudeInt64Value(item["load_count"]) ?? 1)
                lastLoadedAt = claudeDateValue(item["lastLoadedAt"]) ?? claudeDateValue(item["last_loaded_at"])
            } else {
                return nil
            }
            let resolution = resolver.resolve(
                name: name,
                projectPath: nil,
                homeDirectory: context.homeDirectory
            )
            return SkillUsage(
                id: resolution?.path ?? "claude-skill:\(name)",
                name: name,
                path: resolution?.path ?? name,
                sourceLabel: resolution == nil
                    ? "Claude Code global state"
                    : "Claude Code global state · inferred path",
                loadCount: max(count, 1),
                threadCount: 0,
                staticTokenEstimate: resolution?.staticTokenEstimate,
                staticByteCount: resolution?.staticByteCount,
                lastLoadedAt: lastLoadedAt
            )
        }
    }
}

private final class ClaudeCodeStatusLineSnapshotReader {
    private let maximumSnapshotBytes = 256 * 1_024

    func load(context: RuntimeLoadContext, messages: inout [String]) -> ClaudeStatusLineSnapshot {
        let url = context.cacheDirectory
            .appendingPathComponent("claude-code", isDirectory: true)
            .appendingPathComponent("statusline-snapshot.json")
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]) else {
            messages.append("额度需要 Claude Code active session 快照")
            return ClaudeStatusLineSnapshot(exists: false, capturedAt: nil, primary: nil, secondary: nil, isStale: false)
        }
        guard values.isRegularFile == true,
              let size = values.fileSize,
              size <= maximumSnapshotBytes,
              let handle = try? FileHandle(forReadingFrom: url) else {
            messages.append("Claude Code statusLine 快照不可读取或超过大小上限")
            return ClaudeStatusLineSnapshot(exists: true, capturedAt: nil, primary: nil, secondary: nil, isStale: false)
        }
        defer { try? handle.close() }
        // Bound the read as well as metadata to handle growth between stat and read.
        guard let data = try? handle.read(upToCount: maximumSnapshotBytes + 1),
              data.count <= maximumSnapshotBytes else {
            messages.append("Claude Code statusLine 快照不可读取或超过大小上限")
            return ClaudeStatusLineSnapshot(exists: true, capturedAt: nil, primary: nil, secondary: nil, isStale: false)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            messages.append("Claude Code statusLine 快照无法解析")
            return ClaudeStatusLineSnapshot(exists: true, capturedAt: nil, primary: nil, secondary: nil, isStale: false)
        }

        let capturedAt = claudeDateValue(object["capturedAt"]) ?? claudeDateValue(object["captured_at"])
        let isStale = capturedAt.map { context.now.timeIntervalSince($0) > 900 } ?? true
        if isStale {
            messages.append("Claude Code 快照已过期，打开 Claude Code 后刷新")
        }

        let rateLimits = claudeDictionaryValue(object["rateLimits"]) ?? claudeDictionaryValue(object["rate_limits"])
        let fiveHour = claudeDictionaryValue(rateLimits?["fiveHour"]) ?? claudeDictionaryValue(rateLimits?["five_hour"])
        let sevenDay = claudeDictionaryValue(rateLimits?["sevenDay"]) ?? claudeDictionaryValue(rateLimits?["seven_day"])

        return ClaudeStatusLineSnapshot(
            exists: true,
            capturedAt: capturedAt,
            primary: makeRateWindow(fiveHour, durationMins: 300),
            secondary: makeRateWindow(sevenDay, durationMins: 10_080),
            isStale: isStale
        )
    }

    private func makeRateWindow(_ object: [String: Any]?, durationMins: Int) -> RateWindow? {
        guard let object,
              let usedPercent = claudeDoubleValue(object["usedPercentage"]) ?? claudeDoubleValue(object["used_percentage"]) else {
            return nil
        }
        let resetsAt = claudeDateValue(object["resetsAt"]) ?? claudeDateValue(object["resets_at"])
        return RateWindow(
            usedPercent: max(0, min(100, usedPercent)),
            windowDurationMins: durationMins,
            resetsAt: resetsAt
        )
    }
}

private final class ClaudeCodeTaskReader {
    private let fileManager = FileManager.default

    func loadTaskBoard(context: RuntimeLoadContext, messages: inout [String]) -> TaskBoard? {
        let root = context.homeDirectory
            .appendingPathComponent(".claude", isDirectory: true)
            .appendingPathComponent("tasks", isDirectory: true)
        guard fileManager.fileExists(atPath: root.path),
              let enumerator = fileManager.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else {
            return nil
        }

        let items: [TaskItem] = enumerator.compactMap { entry in
            guard let url = entry as? URL, url.pathExtension == "json" else { return nil }
            return parseTask(url: url)
        }

        guard !items.isEmpty else { return nil }
        let columns = [
            makeColumn(.active, title: "进行中", items: items),
            makeColumn(.pending, title: "待处理", items: items),
            makeColumn(.scheduled, title: "计划中", items: items),
            makeColumn(.done, title: "完成", items: items)
        ]
        return TaskBoard(refreshedAt: context.now, columns: columns)
    }

    private func parseTask(url: URL) -> TaskItem? {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let status = claudeStringValue(object["status"])
        let classification = TaskSourceClassifier.claudeTask(rawStatus: status)
        let title = claudeStringValue(object["subject"])
            ?? claudeStringValue(object["title"])
            ?? url.deletingPathExtension().lastPathComponent
        let updatedAt = claudeDateValue(object["updatedAt"])
            ?? claudeDateValue(object["updated_at"])
            ?? (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)

        let project = ["project", "projectPath", "project_path", "cwd"]
            .compactMap { claudeStringValue(object[$0]) }
            .first
            .map { URL(fileURLWithPath: $0).lastPathComponent }
        let runtimeState: TaskRuntimeState
        switch classification.displayState {
        case .running:
            runtimeState = .running
        case .failed:
            runtimeState = .failed
        case .completed:
            runtimeState = .completed
        default:
            runtimeState = .recorded
        }

        return TaskItem(
            id: url.path,
            code: status ?? "unknown",
            title: title,
            detail: project ?? "",
            chip: classification.displayState.rawValue,
            updatedAt: updatedAt,
            tokens: nil,
            kind: classification.columnKind,
            runtimeState: runtimeState,
            sourceKind: .claudeTask,
            displayState: classification.displayState,
            stateBasis: .explicit,
            rawStatus: status
        )
    }

    private func makeColumn(_ kind: TaskColumnKind, title: String, items: [TaskItem]) -> TaskColumn {
        let columnItems = items
            .filter { $0.kind == kind }
            .sorted { lhs, rhs in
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
        return TaskColumn(id: kind, title: title, count: columnItems.count, items: columnItems)
    }
}

private struct ClaudeStatusLineSnapshot {
    let exists: Bool
    let capturedAt: Date?
    let primary: RateWindow?
    let secondary: RateWindow?
    let isStale: Bool

    var hasQuota: Bool {
        primary != nil || secondary != nil
    }
}

private struct ClaudeFileFingerprint {
    let fileSize: Int64
    let modificationDate: Date?
    let modificationTimeNanoseconds: Int64?
}

private struct ClaudeSessionCacheEntry: Codable {
    let fileSize: Int64
    let modificationTimeNanoseconds: Int64?
    let summary: ClaudeTranscriptSummary

    func matches(_ fingerprint: ClaudeFileFingerprint) -> Bool {
        fileSize == fingerprint.fileSize
            && modificationTimeNanoseconds == fingerprint.modificationTimeNanoseconds
    }

    func matchesLegacySecond(_ fingerprint: ClaudeFileFingerprint) -> Bool {
        guard fileSize == fingerprint.fileSize,
              let cached = modificationTimeNanoseconds,
              let current = fingerprint.modificationTimeNanoseconds else {
            return modificationTimeNanoseconds == fingerprint.modificationTimeNanoseconds
        }
        return cached / 1_000_000_000 == current / 1_000_000_000
    }

    func updatingFingerprint(_ fingerprint: ClaudeFileFingerprint) -> ClaudeSessionCacheEntry {
        ClaudeSessionCacheEntry(
            fileSize: fingerprint.fileSize,
            modificationTimeNanoseconds: fingerprint.modificationTimeNanoseconds,
            summary: summary
        )
    }
}

private struct ClaudeSessionDiskCache: Codable {
    let version: Int
    var entries: [String: ClaudeSessionCacheEntry]
}

private struct LegacyClaudeSessionCacheEntry: Codable {
    let fileSize: Int64
    let modificationDate: Date?
    let summary: ClaudeTranscriptSummary
}

private struct LegacyClaudeSessionDiskCache: Codable {
    let version: Int
    let entries: [String: LegacyClaudeSessionCacheEntry]
}

private func epochNanoseconds(_ date: Date) -> Int64 {
    Int64((date.timeIntervalSince1970 * 1_000_000_000).rounded())
}

private struct ClaudeTranscriptSummary: Codable {
    let filePath: String
    let sessionId: String
    var projectPath: String
    var model: String?
    var lastActiveAt: Date?
    var deltas: [ClaudeUsageDelta]
    var toolCalls: [String: Int]
    var skillLoads: [ClaudeSkillLoad]
}

struct ClaudeUsageDelta: Codable {
    let messageId: String?
    let date: Date
    let tokens: TokenBreakdown
    let model: String?
    let projectPath: String
    let sessionId: String
    let serviceTier: String?

    init(
        messageId: String?,
        date: Date,
        tokens: TokenBreakdown,
        model: String?,
        projectPath: String,
        sessionId: String,
        serviceTier: String? = nil
    ) {
        self.messageId = messageId
        self.date = date
        self.tokens = tokens
        self.model = model
        self.projectPath = projectPath
        self.sessionId = sessionId
        self.serviceTier = serviceTier
    }
}

struct ClaudeSkillLoad: Codable {
    let name: String
    let path: String?
    let date: Date?
}

private struct ClaudeProjectAccumulator {
    let path: String
    var tokens = TokenBreakdown.zero
    var estimatedCostUSD: Double = 0
    var sessionIds = Set<String>()
    var lastActiveAt: Date?

    mutating func add(delta: ClaudeUsageDelta, costUSD: Double) {
        tokens.add(delta.tokens)
        estimatedCostUSD += costUSD
        sessionIds.insert(delta.sessionId)
        lastActiveAt = maxDate(lastActiveAt, delta.date)
    }

    func makeProject() -> ProjectUsage {
        ProjectUsage(
            id: path,
            name: claudeShortWorkspaceName(path),
            fullPath: path,
            tokens: tokens.visibleTotalTokens,
            estimatedCostUSD: estimatedCostUSD > 0 ? estimatedCostUSD : nil,
            threadCount: max(sessionIds.count, 1),
            lastActiveAt: lastActiveAt,
            sourceQuality: .detailed
        )
    }
}

private struct ClaudeSkillAccumulator {
    let id: String
    let name: String
    let path: String
    let sourceLabel: String
    let staticTokenEstimate: Int64?
    let staticByteCount: Int64?
    var loadCount = 0
    var sessionIds = Set<String>()
    var lastLoadedAt: Date?

    mutating func add(sessionId: String, at date: Date?) {
        loadCount += 1
        sessionIds.insert(sessionId)
        lastLoadedAt = maxDate(lastLoadedAt, date)
    }

    func makeSkillUsage() -> SkillUsage {
        SkillUsage(
            id: id,
            name: name,
            path: path,
            sourceLabel: sourceLabel,
            loadCount: max(loadCount, 1),
            threadCount: max(sessionIds.count, 1),
            staticTokenEstimate: staticTokenEstimate,
            staticByteCount: staticByteCount,
            lastLoadedAt: lastLoadedAt
        )
    }
}

private func mergeClaudeLocalUsage(_ local: LocalUsage?, globalSkills: [SkillUsage]) -> LocalUsage? {
    guard !globalSkills.isEmpty else { return local }
    guard let local else {
        return LocalUsage(
            lifetimeTokens: 0,
            todayTokens: 0,
            sevenDayTokens: 0,
            threadCount: 0,
            lastUpdatedAt: nil,
            dailyBuckets: [],
            recentThreads: [],
            detailedUsage: nil,
            usageTrend: nil,
            inferencePerformance: nil,
            projectBoard: nil,
            toolUsages: [],
            skillUsages: globalSkills
        )
    }

    let mergedSkills = mergeClaudeSkillUsages(local.skillUsages + globalSkills)
    return LocalUsage(
        lifetimeTokens: local.lifetimeTokens,
        todayTokens: local.todayTokens,
        sevenDayTokens: local.sevenDayTokens,
        threadCount: local.threadCount,
        lastUpdatedAt: local.lastUpdatedAt,
        dailyBuckets: local.dailyBuckets,
        recentThreads: local.recentThreads,
        detailedUsage: local.detailedUsage,
        usageTrend: local.usageTrend,
        inferencePerformance: local.inferencePerformance,
        projectBoard: local.projectBoard,
        toolUsages: local.toolUsages,
        skillUsages: mergedSkills,
        isTodayPending: local.isTodayPending,
        historyMissingSources: local.historyMissingSources
    )
}

private func mergeClaudeSkillUsages(_ skills: [SkillUsage]) -> [SkillUsage] {
    let resolvedByName = Dictionary(grouping: skills.filter { skill in
        skill.path.hasPrefix("/") && skill.staticTokenEstimate != nil
    }, by: \.name)
    let uniqueResolvedByName = resolvedByName.compactMapValues { matches in
        let uniqueIDs = Set(matches.map(\.id))
        return uniqueIDs.count == 1 ? matches[0] : nil
    }

    var map: [String: SkillUsage] = [:]
    for original in skills {
        let skill: SkillUsage
        if !original.path.hasPrefix("/"), let resolved = uniqueResolvedByName[original.name] {
            skill = SkillUsage(
                id: resolved.id,
                name: original.name,
                path: resolved.path,
                sourceLabel: original.sourceLabel,
                loadCount: original.loadCount,
                threadCount: original.threadCount,
                staticTokenEstimate: resolved.staticTokenEstimate,
                staticByteCount: resolved.staticByteCount,
                lastLoadedAt: original.lastLoadedAt
            )
        } else {
            skill = original
        }

        if let existing = map[skill.id] {
            let includesGlobalState = existing.sourceLabel.contains("global state")
                || skill.sourceLabel.contains("global state")
            map[skill.id] = SkillUsage(
                id: existing.id,
                name: existing.name,
                path: existing.path,
                sourceLabel: existing.sourceLabel.contains("transcript") ? existing.sourceLabel : skill.sourceLabel,
                loadCount: includesGlobalState
                    ? max(existing.loadCount, skill.loadCount)
                    : existing.loadCount + skill.loadCount,
                threadCount: includesGlobalState
                    ? max(existing.threadCount, skill.threadCount)
                    : max(existing.threadCount, 0) + max(skill.threadCount, 0),
                staticTokenEstimate: existing.staticTokenEstimate ?? skill.staticTokenEstimate,
                staticByteCount: existing.staticByteCount ?? skill.staticByteCount,
                lastLoadedAt: maxDate(existing.lastLoadedAt, skill.lastLoadedAt)
            )
        } else {
            map[skill.id] = skill
        }
    }
    return map.values.sorted { $0.loadCount > $1.loadCount }
}

private func inferClaudeProjectPath(from file: URL) -> String {
    let encoded = file.deletingLastPathComponent().lastPathComponent
    guard encoded.hasPrefix("-") else {
        return encoded
    }
    return encoded.replacingOccurrences(of: "-", with: "/")
}

private func claudeModelPrice(for model: String?) -> ModelTokenPrice {
    ModelPricingCatalog.shared.price(for: model)
}

private func claudeEstimatedCostUSD(
    tokens: TokenBreakdown,
    model: String?,
    serviceTier: String? = nil
) -> Double {
    claudeModelPrice(for: model).estimate(
        input: tokens.inputTokens,
        cached: tokens.cachedInputTokens,
        write: tokens.cacheWriteInputTokens,
        write1h: tokens.cacheWrite1hInputTokens,
        output: tokens.outputTokens,
        serviceTier: serviceTier
    )
}

private func parseClaudeUsageAndTier(
    _ usage: [String: Any],
    message: [String: Any]?
) throws -> (tokens: TokenBreakdown, serviceTier: String?) {
    func sum(_ values: [Int64]) throws -> Int64 {
        var result: Int64 = 0
        for value in values {
            let next = result.addingReportingOverflow(value)
            guard !next.overflow else { throw UsageIndexError.resourceLimited }
            result = next.partialValue
        }
        return result
    }

    let input = max(0, claudeInt64Value(usage["input_tokens"]) ?? 0)
    let rawCreation = max(0, claudeInt64Value(usage["cache_creation_input_tokens"]) ?? 0)
    let cacheCreationObject = claudeDictionaryValue(usage["cache_creation"])
    let ephemeral5m = max(0, claudeInt64Value(cacheCreationObject?["ephemeral_5m_input_tokens"]) ?? 0)
    let ephemeral1h = max(0, claudeInt64Value(cacheCreationObject?["ephemeral_1h_input_tokens"]) ?? 0)
    let creation = max(rawCreation, try sum([ephemeral5m, ephemeral1h]))
    let creation1h = min(creation, ephemeral1h)
    let cached = max(0, claudeInt64Value(usage["cache_read_input_tokens"]) ?? 0)
    let output = max(0, claudeInt64Value(usage["output_tokens"]) ?? 0)
    let reasoning = max(0, claudeInt64Value(usage["reasoning_output_tokens"]) ?? 0)
    let totalInput = try sum([input, creation, cached])
    let total = try claudeInt64Value(usage["total_tokens"]).map { max(0, $0) }
        ?? sum([totalInput, output, reasoning])

    let tokens = TokenBreakdown(
        inputTokens: totalInput,
        cachedInputTokens: cached,
        cacheWriteInputTokens: creation,
        cacheWrite1hInputTokens: creation1h,
        outputTokens: output,
        reasoningOutputTokens: reasoning,
        totalTokens: total
    )

    let rawSpeed = (claudeStringValue(usage["speed"]) ?? claudeStringValue(message?["speed"]))?
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
    let rawTier = (claudeStringValue(usage["service_tier"]) ?? claudeStringValue(message?["service_tier"]))?
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
    let resolvedTier: String?
    if let rawSpeed, !rawSpeed.isEmpty, rawSpeed != "standard", rawSpeed != "default" {
        resolvedTier = rawSpeed
    } else if let rawTier, !rawTier.isEmpty {
        resolvedTier = rawTier
    } else {
        resolvedTier = nil
    }
    if let resolvedTier, resolvedTier.utf8.count > 64 {
        throw UsageIndexError.resourceLimited
    }

    return (tokens, resolvedTier)
}

private func claudeDayKey(_ date: Date, calendar: Calendar = .current) -> String {
    statisticsDayKey(date, calendar: calendar)
}

private func claudeShortWorkspaceName(_ path: String) -> String {
    guard !path.isEmpty else { return "Claude Code" }
    let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    return trimmed.split(separator: "/").last.map(String.init) ?? path
}

func claudeToolCategory(for name: String) -> String {
    let normalized = name.lowercased()
    if normalized.contains("bash") || normalized.contains("shell") || normalized.contains("terminal") {
        return "terminal"
    }
    if normalized.contains("edit") || normalized.contains("write") || normalized.contains("patch") {
        return "edit"
    }
    if normalized.contains("read") || normalized.contains("grep") || normalized.contains("glob") {
        return "docs"
    }
    if normalized.contains("web") || normalized.contains("browser") || normalized.contains("fetch") {
        return "browser"
    }
    if normalized.contains("task") || normalized.contains("agent") || normalized.contains("todo") {
        return "planning"
    }
    if normalized.contains("mcp") {
        return "mcp"
    }
    return "tool"
}

private func claudeStringValue(_ value: Any?) -> String? {
    if let string = value as? String, !string.isEmpty {
        return string
    }
    if let number = value as? NSNumber {
        return number.stringValue
    }
    return nil
}

private func claudeInt64Value(_ value: Any?) -> Int64? {
    if let number = value as? NSNumber {
        return number.int64Value
    }
    if let string = value as? String {
        return Int64(string)
    }
    return nil
}

private func claudeDoubleValue(_ value: Any?) -> Double? {
    if let number = value as? NSNumber {
        return number.doubleValue
    }
    if let string = value as? String {
        return Double(string)
    }
    return nil
}

private func claudeDictionaryValue(_ value: Any?) -> [String: Any]? {
    value as? [String: Any]
}

private func claudeDateValue(_ value: Any?) -> Date? {
    if let date = value as? Date {
        return date
    }
    if let number = value as? NSNumber {
        let raw = number.doubleValue
        let seconds = raw > 10_000_000_000 ? raw / 1000 : raw
        return Date(timeIntervalSince1970: seconds)
    }
    guard let string = value as? String, !string.isEmpty else {
        return nil
    }

    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = fractional.date(from: string) {
        return date
    }

    let plain = ISO8601DateFormatter()
    plain.formatOptions = [.withInternetDateTime]
    return plain.date(from: string)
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


struct ClaudeIndexCheckpoint: Codable {
    var cursor = UsageStreamCursor()
    var model: String?
    var project: String?
    var leaderProject: String?
    var firstTimestamp: Date?
    var lastTimestamp: Date?
    var usedFallbackTimestamp = false
}

struct ClaudeIndexBatch: Codable {
    let checkpoint: ClaudeIndexCheckpoint
    let deltas: [ClaudeUsageDelta]
    let tools: [String: Int]
    let skills: [ClaudeSkillLoad]
    let intervals: [LeadershipInterval]
    let readBytes: Int
    let reachedTarget: Bool
    let awaitingNewline: Bool
}

enum ClaudeIncrementalAdapter {
    static func read(url: URL, targetEnd: UInt64, checkpoint: ClaudeIndexCheckpoint,
                     modificationDate: Date, maximumLines: Int = 200) throws -> ClaudeIndexBatch {
        var next = checkpoint
        if next.project == nil { next.project = inferClaudeProjectPath(from: url) }
        var deltas: [ClaudeUsageDelta] = []
        var tools: [String: Int] = [:]
        var skills: [ClaudeSkillLoad] = []
        var intervals: [LeadershipInterval] = []
        let session = url.deletingPathExtension().lastPathComponent
        let fileID = session.replacingOccurrences(of: "agent-", with: "")
        let subagent = url.path.contains("/subagents/")
        let worker = subagent ? "claude:subagent:\(fileID)" : "claude:main:\(fileID)"
        let result = try UsageStreamParser.read(url: url, targetEnd: targetEnd, cursor: next.cursor, maximumLines: maximumLines) { data, _ in
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            if next.leaderProject == nil { next.leaderProject = claudeStringValue(object["cwd"]) }
            let timestamp = claudeDateValue(object["timestamp"])
            if let timestamp {
                next.firstTimestamp = min(next.firstTimestamp ?? timestamp, timestamp)
                next.lastTimestamp = max(next.lastTimestamp ?? timestamp, timestamp)
                if !subagent, object["subtype"] as? String == "turn_duration",
                   let duration = (object["durationMs"] as? NSNumber)?.doubleValue, duration.isFinite, duration > 0 {
                    intervals.append(LeadershipInterval(id: "claude:\(fileID):\(timestamp.timeIntervalSince1970)",
                        workerID: worker, runtime: .claudeCode, workerKind: .main,
                        projectID: UsageLeadershipAdapter.projectID(runtime: "claude-code", path: next.leaderProject ?? ""),
                        startAt: timestamp.addingTimeInterval(-duration / 1000), endAt: timestamp, quality: .fact, isAutonomous: false))
                }
            }
            guard let line = String(data: data, encoding: .utf8),
                  line.contains("\"usage\"") || line.contains("\"tool_use\"") || line.contains("attribution") else { return }
            let message = object["message"] as? [String: Any]
            let date = timestamp ?? modificationDate
            if timestamp == nil { next.usedFallbackTimestamp = true }
            next.project = claudeStringValue(object["cwd"]) ?? claudeStringValue(object["projectPath"]) ?? next.project
            next.model = claudeStringValue(message?["model"]) ?? claudeStringValue(object["model"]) ?? next.model
            if let name = claudeStringValue(object["attributionSkill"]) ?? claudeStringValue(object["attribution_skill"])
                ?? claudeStringValue(message?["attributionSkill"]) ?? claudeStringValue(message?["attribution_skill"]) {
                skills.append(ClaudeSkillLoad(name: name, path: nil, date: date))
            }
            // Tool/skill events intentionally precede message-ID usage deduplication in the writer.
            for item in message?["content"] as? [[String: Any]] ?? [] {
                if item["type"] as? String == "tool_use", let name = claudeStringValue(item["name"]), !name.isEmpty {
                    guard name.utf8.count <= 256 else { throw UsageIndexError.resourceLimited }
                    tools[name, default: 0] += 1
                    if name.lowercased().contains("skill") { skills.append(ClaudeSkillLoad(name: name, path: nil, date: date)) }
                }
            }
            guard let usage = message?["usage"] as? [String: Any] else { return }
            let parsedUsage = try parseClaudeUsageAndTier(usage, message: message)
            if parsedUsage.tokens.isZero { return }
            let id = claudeStringValue(message?["id"]) ?? claudeStringValue(object["uuid"]) ?? claudeStringValue(object["id"])
            guard (id?.utf8.count ?? 0) <= 1024, (next.project?.utf8.count ?? 0) <= 16384,
                  (next.model?.utf8.count ?? 0) <= 256 else { throw UsageIndexError.resourceLimited }
            deltas.append(ClaudeUsageDelta(messageId: id, date: date, tokens: parsedUsage.tokens, model: next.model,
                                          projectPath: next.project ?? "", sessionId: session,
                                          serviceTier: parsedUsage.serviceTier))
        }
        next.cursor = result.cursor
        if subagent, let start = next.firstTimestamp, let end = next.lastTimestamp, end.timeIntervalSince(start) >= 1 {
            intervals.append(LeadershipInterval(id: "claude:\(fileID):lifecycle", workerID: worker, runtime: .claudeCode,
                workerKind: .subagent, projectID: UsageLeadershipAdapter.projectID(runtime: "claude-code", path: next.leaderProject ?? ""),
                startAt: start, endAt: end, quality: .derived, isAutonomous: true))
        }
        return ClaudeIndexBatch(checkpoint: next, deltas: deltas, tools: tools, skills: skills, intervals: intervals,
            readBytes: result.readBytes, reachedTarget: result.reachedTarget, awaitingNewline: result.awaitingNewline)
    }
}

func priceArchivedClaude(tokens: TokenBreakdown, model: String?, serviceTier: String? = nil) -> PricedTokenUsage {
    PricedTokenUsage(tokens: tokens, estimatedCostUSD: claudeEstimatedCostUSD(tokens: tokens, model: model, serviceTier: serviceTier),
                    usesReferencePricing: claudeModelPrice(for: model).isReference(serviceTier: serviceTier))
}


func claudeHistoryIndexOracle(url: URL) -> (deltas: [ClaudeUsageDelta], tools: [String: Int], skills: [ClaudeSkillLoad])? {
    let reader = ClaudeCodeTranscriptReader()
    guard let fingerprint = reader.fingerprint(for: url) else { return nil }
    let summary = reader.parseTranscript(file: url, fingerprint: fingerprint)
    return (summary.deltas, summary.toolCalls, summary.skillLoads)
}
