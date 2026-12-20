import CryptoKit
import Foundation

struct RestoredHomeSnapshot {
    let snapshot: MultiRuntimeUsageSnapshot
    let isSameDay: Bool
    let dataThroughAt: Date
    let hasLocalDetails: [RuntimeScope: Bool]
    let hasLeadershipDetails: Bool
}

enum SnapshotTrimLevel: CaseIterable {
    case full185Days
    case full185DaysCompactInference
    case trend90DaysAndTopLists
    case homeSummaryOnly
}

/// Compact sparse daily trend encoding (~22 KiB for 165 active days × ≤9 model slots)
/// replacing bloated ~520 KiB full UsageTrend JSON so `home-snapshot-v2.json` stays well under 256 KiB.
struct CompactTrendRecord: Codable {
    let anchorDayKey: String
    let anchorObservedAt: Date
    let supportsModelAttribution: Bool
    let sourceQuality: String              // UsageSourceQuality.rawValue: "detailed" / "approximate"
    let models: [String]                   // Top 8 models + optional "__other__" slot (≤ 9 slots)
    // Sparse rows: [dayOffset(0..190), modelIdx(-1 for aggregate/no-model), input, cached, cacheWrite,
    //               output, reasoning, total, costMicroUSD, usesRef(0/1)]
    let rows: [[Int64]]

    static func encode(from trend: UsageTrend, anchorNow: Date, statistics: StatisticsContext, maxDays: Int) -> CompactTrendRecord {
        let calendar = statistics.calendar
        let anchorDay = statistics.startOfDay(for: anchorNow)
        let anchorKey = statistics.dayKey(for: anchorDay)
        let supportsModels = trend.modelTrends != nil

        var rows: [[Int64]] = []
        var modelNames: [String] = []

        if let modelTrends = trend.modelTrends, !modelTrends.isEmpty {
            // Rank models by total tokens and collapse long-tail beyond Top 8 into 1 aggregate slot (R2-P1-4)
            let sorted = modelTrends.sorted { lhs, rhs in
                let lt = lhs.dayBuckets.reduce(Int64(0)) { $0 + $1.tokens }
                let rt = rhs.dayBuckets.reduce(Int64(0)) { $0 + $1.tokens }
                if lt != rt { return lt > rt }
                return (lhs.model ?? "") < (rhs.model ?? "")
            }
            let top = Array(sorted.prefix(ModelUsageAreaSeriesBuilder.visibleModelLimit))
            let tail = Array(sorted.dropFirst(ModelUsageAreaSeriesBuilder.visibleModelLimit))
            modelNames = top.map { $0.model ?? "" }
            let otherIdx: Int64? = tail.isEmpty ? nil : Int64(modelNames.count)
            if otherIdx != nil { modelNames.append(ModelUsageAreaSeriesBuilder.otherModelID) }

            for (idx, mt) in top.enumerated() {
                for b in mt.dayBuckets where b.tokens > 0 || b.usage.estimatedCostUSD > 0 {
                    let offset = calendar.dateComponents([.day], from: statistics.startOfDay(for: b.date), to: anchorDay).day ?? -1
                    guard offset >= 0 && offset < maxDays else { continue }
                    rows.append(Self.packRow(offset: Int64(offset), modelIdx: Int64(idx), usage: b.usage))
                }
            }
            if let otherIdx {
                var tailByOffset: [Int: PricedTokenUsage] = [:]
                for mt in tail {
                    for b in mt.dayBuckets where b.tokens > 0 || b.usage.estimatedCostUSD > 0 {
                        let offset = calendar.dateComponents([.day], from: statistics.startOfDay(for: b.date), to: anchorDay).day ?? -1
                        guard offset >= 0 && offset < maxDays else { continue }
                        var acc = tailByOffset[offset] ?? .zero
                        acc.add(tokens: b.usage.tokens, costUSD: b.usage.estimatedCostUSD, usesReferencePricing: b.usage.usesReferencePricing)
                        tailByOffset[offset] = acc
                    }
                }
                for (offset, usage) in tailByOffset.sorted(by: { $0.key < $1.key }) {
                    rows.append(Self.packRow(offset: Int64(offset), modelIdx: otherIdx, usage: usage))
                }
            }
        } else {
            for b in trend.dayBuckets where b.tokens > 0 || b.usage.estimatedCostUSD > 0 {
                let offset = calendar.dateComponents([.day], from: statistics.startOfDay(for: b.date), to: anchorDay).day ?? -1
                guard offset >= 0 && offset < maxDays else { continue }
                rows.append(Self.packRow(offset: Int64(offset), modelIdx: -1, usage: b.usage))
            }
        }

        return CompactTrendRecord(
            anchorDayKey: anchorKey,
            anchorObservedAt: anchorNow,
            supportsModelAttribution: supportsModels,
            sourceQuality: trend.sourceQuality.rawValue,
            models: modelNames,
            rows: rows
        )
    }

    var isValid: Bool {
        anchorDayKey.utf8.count == 10
            && anchorObservedAt.timeIntervalSince1970.isFinite
            && UsageSourceQuality(rawValue: sourceQuality) != nil
            && models.count <= 16
            && models.allSatisfy { $0.utf8.count <= 128 }
            && rows.count <= 3_000
            && rows.allSatisfy { r in
                r.count == 10
                    && r[0] >= 0 && r[0] <= 191
                    && r[1] >= -1 && r[1] < Int64(models.count)
                    && r[2] >= 0 && r[3] >= 0 && r[4] >= 0 && r[5] >= 0 && r[6] >= 0 && r[7] >= 0
                    && r[8] >= 0 && (r[9] == 0 || r[9] == 1)
            }
    }

    /// Reconstructs full UsageTrend in ~1ms in memory. Uses `anchorObservedAt` on cross-day baseline
    /// so trend 7d/month summaries stay 100% consistent with top cards without injecting a fake 0 today (R2-P1-4).
    func restoreUsageTrend(preference: StatisticsTimeZonePreference, isSameDay: Bool, liveStatistics: StatisticsContext) -> UsageTrend {
        let stats = isSameDay
            ? liveStatistics
            : StatisticsContext(preference: preference, now: anchorObservedAt)
        let calendar = stats.calendar
        let anchorDay = stats.startOfDay(for: anchorObservedAt)

        var days: [String: PricedTokenUsage] = [:]
        var modelDays: [String: [String: PricedTokenUsage]] = [:]
        var modelNames: [String: String] = [:]

        for r in rows {
            guard let date = calendar.date(byAdding: .day, value: -Int(r[0]), to: anchorDay) else { continue }
            let dk = stats.dayKey(for: date)
            let tokens = TokenBreakdown(
                inputTokens: r[2], cachedInputTokens: r[3], cacheWriteInputTokens: r[4],
                outputTokens: r[5], reasoningOutputTokens: r[6], totalTokens: r[7]
            )
            let cost = Double(r[8]) / 1_000_000.0
            let usesRef = r[9] != 0

            var totalDay = days[dk] ?? .zero
            totalDay.add(tokens: tokens, costUSD: cost, usesReferencePricing: usesRef)
            days[dk] = totalDay

            if supportsModelAttribution && r[1] >= 0 {
                let rawName = models[Int(r[1])]
                let modelOpt: String? = rawName.isEmpty ? nil : rawName
                let mid = modelUsageIdentifier(for: modelOpt)
                var mDay = modelDays[mid]?[dk] ?? .zero
                mDay.add(tokens: tokens, costUSD: cost, usesReferencePricing: usesRef)
                modelDays[mid, default: [:]][dk] = mDay
                if let modelOpt { modelNames[mid] = modelOpt }
            }
        }

        let built = CodexUsageReader().archivedTrend(
            days: days, statistics: stats,
            models: supportsModelAttribution ? modelDays : [:],
            names: supportsModelAttribution ? modelNames : [:]
        )
        let quality = UsageSourceQuality(rawValue: sourceQuality) ?? .detailed
        if !supportsModelAttribution || quality != built.sourceQuality {
            return UsageTrend(
                dayBuckets: built.dayBuckets,
                heatmapWeeks: built.heatmapWeeks,
                heatmapThresholds: built.heatmapThresholds,
                summary: built.summary,
                modelTrends: supportsModelAttribution ? built.modelTrends : nil,
                month: built.month,
                projectedMonthCostUSD: built.projectedMonthCostUSD,
                activeDayCount: built.activeDayCount,
                sourceQuality: quality
            )
        }
        return built
    }

    private static func packRow(offset: Int64, modelIdx: Int64, usage: PricedTokenUsage) -> [Int64] {
        let costMicro = Int64(max(0, (usage.estimatedCostUSD * 1_000_000.0).rounded()))
        return [
            offset, modelIdx,
            max(0, usage.tokens.inputTokens),
            max(0, usage.tokens.cachedInputTokens),
            max(0, usage.tokens.cacheWriteInputTokens),
            max(0, usage.tokens.outputTokens),
            max(0, usage.tokens.reasoningOutputTokens),
            max(0, usage.tokens.totalTokens),
            costMicro,
            usage.usesReferencePricing ? 1 : 0
        ]
    }
}

extension LocalUsage {
    func sanitizedForCrossDayBaseline() -> LocalUsage {
        LocalUsage(
            lifetimeTokens: lifetimeTokens,
            todayTokens: 0,
            sevenDayTokens: sevenDayTokens,
            threadCount: threadCount,
            lastUpdatedAt: lastUpdatedAt,
            dailyBuckets: [],
            recentThreads: [],
            detailedUsage: detailedUsage.map {
                DetailedUsage(
                    today: .zero,
                    sevenDay: $0.sevenDay,
                    month: $0.month,
                    lifetime: $0.lifetime,
                    parsedFileCount: $0.parsedFileCount,
                    tokenEventCount: $0.tokenEventCount
                )
            },
            usageTrend: usageTrend,
            inferencePerformance: inferencePerformance.map {
                ModelInferencePerformanceHistory(
                    recordingStartedAt: $0.recordingStartedAt,
                    today: nil,
                    sevenDays: $0.sevenDays,
                    twentyEightDays: $0.twentyEightDays
                )
            },
            projectBoard: projectBoard,
            toolUsages: toolUsages,
            skillUsages: skillUsages,
            isTodayPending: true,
            historyMissingSources: historyMissingSources
        )
    }

    var hasHistoricalDetails: Bool {
        usageTrend != nil || projectBoard != nil || !toolUsages.isEmpty || !skillUsages.isEmpty || inferencePerformance != nil
    }
}

extension LeadershipDashboardSnapshot {
    func sanitizedForCrossDayBaseline() -> LeadershipDashboardSnapshot {
        LeadershipDashboardSnapshot(
            modelVersion: modelVersion,
            refreshedAt: refreshedAt,
            reports: reports.filter { $0.period != .today }
        )
    }

    var hasChartDetails: Bool {
        reports.contains { !$0.dailyPoints.isEmpty || !$0.projects.isEmpty }
    }
}

extension HomeSnapshotStore {
    static let v2FileName = "home-snapshot-v2.json"
    static let v2PreviousFileName = "home-snapshot-v2.previous.json"
    static let v2Version = 4

    func readV2(context: RuntimeLoadContext) -> RestoredHomeSnapshot? {
        for name in [Self.v2FileName, Self.v2PreviousFileName] {
            let url = context.cacheDirectory.appendingPathComponent(name)
            guard let data = readBoundedBytes(at: url, maximumBytes: Self.maximumBytes),
                  let envelope = try? JSONDecoder().decode(EnvelopeV2.self, from: data),
                  envelope.isValid,
                  envelope.matchesBase(context) else { continue }
            let todayKey = context.statistics.dayKey(for: context.now)
            let isSameDay = (envelope.day == todayKey)
            return envelope.restore(context: context, isSameDay: isSameDay)
        }
        // Read-only fallback to v1 snapshot (never writes back to v1)
        if let legacy = read(context: context) {
            return RestoredHomeSnapshot(
                snapshot: legacy, isSameDay: true, dataThroughAt: legacy.refreshedAt,
                hasLocalDetails: [:], hasLeadershipDetails: false
            )
        }
        return nil
    }

    @discardableResult
    func writeV2(_ snapshot: MultiRuntimeUsageSnapshot, context: RuntimeLoadContext) -> Bool {
        guard snapshot.statisticsIdentity.resolvedIdentifier == context.statistics.resolvedIdentifier,
              context.statistics.dayKey(for: snapshot.statisticsIdentity.now)
                == context.statistics.dayKey(for: context.now) else { return false }
        // Guard R2-P1-1: never persist a pending cross-day snapshot under today's dayKey!
        guard !snapshot.runtimes.contains(where: { $0.snapshot.local?.isTodayPending == true }) else {
            return false
        }

        let currentURL = context.cacheDirectory.appendingPathComponent(Self.v2FileName)
        let previousURL = context.cacheDirectory.appendingPathComponent(Self.v2PreviousFileName)
        let currentData = readBoundedBytes(at: currentURL, maximumBytes: Self.maximumBytes)
        if let currentData,
           let header = try? JSONDecoder().decode(V2VersionHeader.self, from: currentData),
           header.version > Self.v2Version {
            return false
        }
        let existing = currentData.flatMap { try? JSONDecoder().decode(EnvelopeV2.self, from: $0) }
        if let existing, existing.isValid, existing.matchesBase(context),
           existing.day == context.statistics.dayKey(for: context.now),
           existing.observedAt > snapshot.refreshedAt {
            return false
        }

        // Deterministic 4-tier budget trim cascade: guarantees <= 256 KiB while preserving 191-day trend
        // before trimming trend depth, and never silently drops home summary.
        for level in SnapshotTrimLevel.allCases {
            let candidate = EnvelopeV2(snapshot: snapshot, context: context, trimLevel: level)
            guard candidate.isValid,
                  let encoded = try? JSONEncoder().encode(candidate),
                  encoded.count <= Self.maximumBytes else { continue }
            if let currentData, currentData == encoded {
                return true
            }
            do {
                let fm = FileManager.default
                try fm.createDirectory(at: context.cacheDirectory, withIntermediateDirectories: true,
                                       attributes: [.posixPermissions: 0o700])
                try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: context.cacheDirectory.path)
                if let existing, existing.isValid, let currentData {
                    try writeDurableBytes(currentData, to: previousURL)
                    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: previousURL.path)
                }
                try writeDurableBytes(encoded, to: currentURL)
                try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: currentURL.path)
                return true
            } catch {
                return false
            }
        }
        return false
    }

    private struct V2VersionHeader: Decodable { let version: Int }

    private struct CompactProject: Codable {
        let idHash: String
        let name: String
        let tokens: Int64
        let estimatedCostUSD: Double?
        let threadCount: Int
        let lastActiveAt: Date?

        init(_ p: ProjectUsage) {
            idHash = SHA256.hash(data: Data(p.id.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
            name = HomeSnapshotStore.clipText(p.name, bytes: 96)
            tokens = max(0, p.tokens)
            estimatedCostUSD = p.estimatedCostUSD.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            threadCount = max(1, p.threadCount)
            lastActiveAt = p.lastActiveAt
        }

        var isValid: Bool {
            idHash.utf8.count <= 32 && name.utf8.count <= 96 && tokens >= 0 && threadCount >= 0
                && (estimatedCostUSD.map { $0.isFinite && $0 >= 0 } ?? true)
                && (lastActiveAt?.timeIntervalSince1970.isFinite ?? true)
        }

        func restore() -> ProjectUsage {
            ProjectUsage(
                id: idHash, name: name, fullPath: "",
                tokens: tokens, estimatedCostUSD: estimatedCostUSD,
                threadCount: threadCount, lastActiveAt: lastActiveAt, sourceQuality: .detailed
            )
        }
    }

    private struct CompactTool: Codable {
        let name: String
        let category: String
        let callCount: Int
        let estimatedTokens: Int64?
        let estimatedCostUSD: Double?

        init(_ t: ToolUsage) {
            name = HomeSnapshotStore.clipText(t.name, bytes: 96)
            category = HomeSnapshotStore.clipText(t.category, bytes: 64)
            callCount = max(0, t.callCount)
            estimatedTokens = t.estimatedTokens.flatMap { $0 >= 0 ? $0 : nil }
            estimatedCostUSD = t.estimatedCostUSD.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        }

        var isValid: Bool {
            !name.isEmpty && name.utf8.count <= 96 && category.utf8.count <= 64 && callCount >= 0
        }

        func restore() -> ToolUsage {
            ToolUsage(id: name, name: name, category: category, callCount: callCount,
                      estimatedTokens: estimatedTokens, estimatedCostUSD: estimatedCostUSD)
        }
    }

    private struct CompactSkill: Codable {
        let idHash: String
        let name: String
        let sourceLabel: String
        let loadCount: Int
        let threadCount: Int
        let staticTokenEstimate: Int64?
        let staticByteCount: Int64?
        let lastLoadedAt: Date?

        init(_ s: SkillUsage) {
            idHash = SHA256.hash(data: Data(s.id.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
            name = HomeSnapshotStore.clipText(s.name, bytes: 96)
            sourceLabel = HomeSnapshotStore.clipText(s.sourceLabel, bytes: 64)
            loadCount = max(0, s.loadCount)
            threadCount = max(0, s.threadCount)
            staticTokenEstimate = s.staticTokenEstimate
            staticByteCount = s.staticByteCount
            lastLoadedAt = s.lastLoadedAt
        }

        var isValid: Bool {
            idHash.utf8.count <= 32 && name.utf8.count <= 96 && sourceLabel.utf8.count <= 64
                && loadCount >= 0 && threadCount >= 0
        }

        func restore() -> SkillUsage {
            SkillUsage(
                id: idHash, name: name, path: name, sourceLabel: sourceLabel,
                loadCount: loadCount, threadCount: threadCount,
                staticTokenEstimate: staticTokenEstimate, staticByteCount: staticByteCount,
                lastLoadedAt: lastLoadedAt
            )
        }
    }

    private struct LocalRecordV2: Codable {
        let lifetimeTokens: Int64
        let todayTokens: Int64
        let sevenDayTokens: Int64
        let threadCount: Int
        let lastUpdatedAt: Date?
        let detailedUsage: DetailedUsage?
        let trend: CompactTrendRecord?
        let inference: ModelInferencePerformanceHistory?
        let recentProjects: [CompactProject]?
        let allProjects: [CompactProject]?
        let tools: [CompactTool]?
        let skills: [CompactSkill]?
        let historyMissingSources: Int

        init(_ value: LocalUsage, context: RuntimeLoadContext, trimLevel: SnapshotTrimLevel) {
            lifetimeTokens = value.lifetimeTokens
            todayTokens = value.todayTokens
            sevenDayTokens = value.sevenDayTokens
            threadCount = value.threadCount
            lastUpdatedAt = value.lastUpdatedAt
            detailedUsage = value.detailedUsage
            historyMissingSources = value.historyMissingSources

            switch trimLevel {
            case .full185Days:
                trend = value.usageTrend.map { CompactTrendRecord.encode(from: $0, anchorNow: context.now, statistics: context.statistics, maxDays: 191) }
                inference = value.inferencePerformance
                recentProjects = value.projectBoard?.recentProjects.prefix(16).map(CompactProject.init)
                allProjects = value.projectBoard?.allProjects.prefix(24).map(CompactProject.init)
                tools = value.toolUsages.prefix(32).map(CompactTool.init)
                skills = value.skillUsages.prefix(32).map(CompactSkill.init)
            case .full185DaysCompactInference:
                trend = value.usageTrend.map { CompactTrendRecord.encode(from: $0, anchorNow: context.now, statistics: context.statistics, maxDays: 191) }
                inference = value.inferencePerformance?.trimmedForCompactSnapshot()
                recentProjects = value.projectBoard?.recentProjects.prefix(16).map(CompactProject.init)
                allProjects = value.projectBoard?.allProjects.prefix(24).map(CompactProject.init)
                tools = value.toolUsages.prefix(32).map(CompactTool.init)
                skills = value.skillUsages.prefix(32).map(CompactSkill.init)
            case .trend90DaysAndTopLists:
                trend = value.usageTrend.map { CompactTrendRecord.encode(from: $0, anchorNow: context.now, statistics: context.statistics, maxDays: 90) }
                inference = value.inferencePerformance?.trimmedForCompactSnapshot()
                recentProjects = value.projectBoard?.recentProjects.prefix(8).map(CompactProject.init)
                allProjects = value.projectBoard?.allProjects.prefix(12).map(CompactProject.init)
                tools = value.toolUsages.prefix(16).map(CompactTool.init)
                skills = value.skillUsages.prefix(16).map(CompactSkill.init)
            case .homeSummaryOnly:
                trend = nil
                inference = nil
                recentProjects = nil
                allProjects = nil
                tools = nil
                skills = nil
            }
        }

        var isValid: Bool {
            let detailedValid: Bool
            if let d = detailedUsage {
                let costs = [d.today.estimatedCostUSD, d.sevenDay.estimatedCostUSD, d.month.estimatedCostUSD, d.lifetime.estimatedCostUSD]
                detailedValid = costs.allSatisfy { $0.isFinite && $0 >= 0 }
                    && d.parsedFileCount >= 0 && d.tokenEventCount >= 0
            } else {
                detailedValid = true
            }
            return [lifetimeTokens, todayTokens, sevenDayTokens].allSatisfy { $0 >= 0 && $0 <= Int64.max / 8 }
                && threadCount >= 0 && threadCount <= Int.max / 8
                && historyMissingSources >= 0 && historyMissingSources <= 1_000_000
                && (lastUpdatedAt?.timeIntervalSince1970.isFinite ?? true)
                && detailedValid
                && (trend?.isValid ?? true)
                && (recentProjects?.allSatisfy(\.isValid) ?? true)
                && (allProjects?.allSatisfy(\.isValid) ?? true)
                && (tools?.allSatisfy(\.isValid) ?? true)
                && (skills?.allSatisfy(\.isValid) ?? true)
        }

        func restore(context: RuntimeLoadContext, isSameDay: Bool) -> LocalUsage {
            let restoredTrend = trend?.restoreUsageTrend(
                preference: context.statistics.preference, isSameDay: isSameDay, liveStatistics: context.statistics
            )
            let board: ProjectBoard?
            if let rp = recentProjects, let ap = allProjects {
                board = ProjectBoard(recentProjects: rp.map { $0.restore() }, allProjects: ap.map { $0.restore() })
            } else {
                board = nil
            }
            let base = LocalUsage(
                lifetimeTokens: lifetimeTokens,
                todayTokens: todayTokens,
                sevenDayTokens: sevenDayTokens,
                threadCount: threadCount,
                lastUpdatedAt: lastUpdatedAt,
                dailyBuckets: [],
                recentThreads: [],
                detailedUsage: detailedUsage,
                usageTrend: restoredTrend,
                inferencePerformance: inference,
                projectBoard: board,
                toolUsages: tools?.map { $0.restore() } ?? [],
                skillUsages: skills?.map { $0.restore() } ?? [],
                isTodayPending: false,
                historyMissingSources: historyMissingSources
            )
            return isSameDay ? base : base.sanitizedForCrossDayBaseline()
        }
    }

    private struct LeadershipRecordV2: Codable {
        let modelVersion: String
        let observedAt: Date
        let reports: [LeadershipReport]

        init(_ value: LeadershipDashboardSnapshot, trimLevel: SnapshotTrimLevel) {
            modelVersion = HomeSnapshotStore.clipText(value.modelVersion, bytes: 64)
            observedAt = value.refreshedAt
            let includeDetails = (trimLevel != .homeSummaryOnly)
            reports = value.reports.prefix(3).map { r in
                let sanitizedProjects: [LeadershipProjectContribution] = includeDetails
                    ? r.projects.prefix(12).map { p in
                        LeadershipProjectContribution(
                            projectID: SHA256.hash(data: Data(p.projectID.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined(),
                            projectName: HomeSnapshotStore.clipText(p.projectName, bytes: 96),
                            agentCount: p.agentCount, aiHours: p.aiHours, autonomousHours: p.autonomousHours
                        )
                    }
                    : []
                return LeadershipReport(
                    period: r.period, score: r.score, coreScore: r.coreScore,
                    title: r.title.map {
                        LeadershipTitle(level: $0.level, name: HomeSnapshotStore.clipText($0.name, bytes: 128),
                                        lowerBound: $0.lowerBound, upperBound: $0.upperBound)
                    },
                    dimensions: Array(r.dimensions.prefix(4)), maturity: r.maturity,
                    evidenceCoverage: r.evidenceCoverage, activeDayCount: r.activeDayCount,
                    agentCount: r.agentCount, aiHours: r.aiHours,
                    autonomousHours: r.autonomousHours, averageParallelism: r.averageParallelism,
                    peakConcurrency: r.peakConcurrency, projectCount: r.projectCount,
                    dailyPoints: includeDetails ? Array(r.dailyPoints.suffix(28)) : [],
                    projects: sanitizedProjects
                )
            }
        }

        var isValid: Bool {
            modelVersion.utf8.count <= 64 && observedAt.timeIntervalSince1970.isFinite
                && reports.count <= 3 && Set(reports.map(\.period)).count == reports.count
                && reports.allSatisfy { r in
                    r.dimensions.count <= 4 && r.dailyPoints.count <= 28 && r.projects.count <= 12
                        && r.maturity.isFinite && r.evidenceCoverage.isFinite
                        && (r.score.map { (0...100).contains($0) } ?? true)
                        && (r.coreScore.map { $0.isFinite && $0 >= 0 && $0 <= 100 } ?? true)
                        && r.dimensions.allSatisfy { $0.score.isFinite && $0.confidence.isFinite && $0.summaryValue.isFinite }
                        && r.dailyPoints.allSatisfy { $0.day.timeIntervalSince1970.isFinite && $0.aiHours.isFinite && $0.agentCount >= 0 }
                }
        }

        func restore(isSameDay: Bool) -> LeadershipDashboardSnapshot {
            let base = LeadershipDashboardSnapshot(
                modelVersion: modelVersion, refreshedAt: observedAt,
                reports: modelVersion == LeadershipScoreModel.version ? reports : []
            )
            return isSameDay ? base : base.sanitizedForCrossDayBaseline()
        }
    }

    private struct RuntimeRecordV2: Codable {
        let scope: RuntimeScope
        let observedAt: Date
        let local: LocalRecordV2?
        let boardData: Data?

        init(_ value: RuntimeUsageSnapshot, context: RuntimeLoadContext, trimLevel: SnapshotTrimLevel) {
            scope = value.scope
            observedAt = value.snapshot.refreshedAt
            local = value.snapshot.local.map { LocalRecordV2($0, context: context, trimLevel: trimLevel) }
            // Reuse bounded BoardRecord serialization without realtime states
            boardData = value.snapshot.taskBoard.flatMap { HomeSnapshotStore.historicalBoardData($0) }
        }

        var isValid: Bool {
            observedAt.timeIntervalSince1970.isFinite && (local?.isValid ?? true)
                && (boardData.map { $0.count <= 64 * 1024 } ?? true)
        }

        func restore(context: RuntimeLoadContext, isSameDay: Bool) -> (runtime: RuntimeUsageSnapshot, hasDetails: Bool) {
            let restoredLocal = local?.restore(context: context, isSameDay: isSameDay)
            let restoredBoard = boardData.flatMap { HomeSnapshotStore.restoreHistoricalBoard($0) }
            let rt = RuntimeUsageSnapshot(
                scope: scope,
                snapshot: UsageSnapshot(
                    refreshedAt: observedAt, account: nil, limitId: nil, limitName: nil,
                    quotaReadSucceeded: false, fiveHourQuota: nil, sevenDayQuota: nil,
                    monthlyQuota: nil, credits: nil, cloudLifetimeTokens: nil,
                    local: restoredLocal, taskBoard: restoredBoard,
                    messages: [isSameDay ? "已恢复上次本机统计，正在更新" : "已恢复历史基线统计，正在同步今日数据"]
                ),
                status: restoredLocal == nil ? .unavailable : .localOnly,
                quotaSourceLabel: "",
                usageSourceLabel: isSameDay ? "Local records · last known" : "Local records · historical baseline"
            )
            return (rt, restoredLocal?.hasHistoricalDetails == true)
        }
    }

    private struct EnvelopeV2: Codable {
        let version: Int
        let sourceIdentity: String
        let day: String
        let timeZone: String
        let observedAt: Date
        let statisticsObservedAt: Date
        let runtimes: [RuntimeRecordV2]
        let leadership: LeadershipRecordV2

        init(snapshot: MultiRuntimeUsageSnapshot, context: RuntimeLoadContext, trimLevel: SnapshotTrimLevel) {
            version = HomeSnapshotStore.v2Version
            sourceIdentity = Self.sourceIdentity(context)
            day = context.statistics.dayKey(for: snapshot.statisticsIdentity.now)
            timeZone = context.statistics.resolvedIdentifier
            observedAt = snapshot.refreshedAt
            statisticsObservedAt = snapshot.statisticsIdentity.now
            runtimes = snapshot.runtimes.prefix(RuntimeScope.allCases.count).map {
                RuntimeRecordV2($0, context: context, trimLevel: trimLevel)
            }
            leadership = LeadershipRecordV2(snapshot.leadership, trimLevel: trimLevel)
        }

        var isValid: Bool {
            version == HomeSnapshotStore.v2Version
                && sourceIdentity.utf8.count == 64 && day.utf8.count == 10
                && timeZone.utf8.count <= 128
                && observedAt.timeIntervalSince1970.isFinite
                && statisticsObservedAt.timeIntervalSince1970.isFinite
                && !runtimes.isEmpty && runtimes.count <= RuntimeScope.allCases.count
                && Set(runtimes.map(\.scope)).count == runtimes.count
                && runtimes.allSatisfy(\.isValid) && leadership.isValid
        }

        /// Cross-day match: requires matching source root & timezone, NOT matching calendar day (AC-01)!
        func matchesBase(_ context: RuntimeLoadContext) -> Bool {
            sourceIdentity == Self.sourceIdentity(context)
                && timeZone == context.statistics.resolvedIdentifier
                && statisticsObservedAt <= context.now.addingTimeInterval(300)
        }

        func restore(context: RuntimeLoadContext, isSameDay: Bool) -> RestoredHomeSnapshot {
            var values: [RuntimeUsageSnapshot] = []
            var detailMap: [RuntimeScope: Bool] = [:]
            for r in runtimes {
                let res = r.restore(context: context, isSameDay: isSameDay)
                values.append(res.runtime)
                detailMap[r.scope] = res.hasDetails
            }
            let restoredLead = leadership.restore(isSameDay: isSameDay)
            let snap = MultiRuntimeUsageSnapshot(
                refreshedAt: observedAt,
                runtimes: values,
                aggregate: AgentUsageAggregator().aggregate(values, at: observedAt),
                leadership: restoredLead,
                statisticsIdentity: StatisticsIdentity(
                    preference: context.statistics.preference,
                    resolvedIdentifier: timeZone,
                    generation: 0,
                    now: isSameDay ? statisticsObservedAt : context.now
                )
            )
            return RestoredHomeSnapshot(
                snapshot: snap,
                isSameDay: isSameDay,
                dataThroughAt: statisticsObservedAt,
                hasLocalDetails: detailMap,
                hasLeadershipDetails: restoredLead.hasChartDetails
            )
        }

        private static func sourceIdentity(_ context: RuntimeLoadContext) -> String {
            let source = context.homeDirectory.standardizedFileURL.path + "\n.codex\n.claude"
            return SHA256.hash(data: Data(source.utf8)).map { String(format: "%02x", $0) }.joined()
        }
    }
}
