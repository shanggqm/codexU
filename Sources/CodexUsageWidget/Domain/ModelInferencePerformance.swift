import Foundation

let modelInferenceMinimumCallDurationSeconds: Double = 0.1
let modelInferenceMinimumDiagnosticSampleCount: Int = 15
let modelInferenceCacheImpactMinimumInputTokens: Int64 = 32_000
let modelInferenceMaximumDriftComboCount: Int = 10
let modelInferenceMaximumContextComboCount: Int = 6
let modelInferenceContextShrinkagePrior: Double = 15.0
let modelInferenceSampleShrinkagePrior: Double = 6.0
let modelInferenceMinimumVolatilityDays: Int = 5
let modelInferenceVolatilityFloor: Double = 0.10
let modelInferenceVolatilityCeiling: Double = 0.45
let modelInferenceSingleSessionMaxScore: Int = 44

struct ModelInferenceSampleRow {
    let completedAt: Date
    let durationSeconds: Double
    let outputTokens: Int64
    let reasoningOutputTokens: Int64
    let inputTokens: Int64
    let cachedInputTokens: Int64
    let model: String
    let effort: String
    let sourceID: String?

    init(
        completedAt: Date,
        durationSeconds: Double,
        outputTokens: Int64,
        reasoningOutputTokens: Int64,
        inputTokens: Int64 = 0,
        cachedInputTokens: Int64 = 0,
        model: String,
        effort: String,
        sourceID: String? = nil
    ) {
        self.completedAt = completedAt
        self.durationSeconds = durationSeconds
        self.outputTokens = outputTokens
        self.reasoningOutputTokens = reasoningOutputTokens
        self.inputTokens = inputTokens
        self.cachedInputTokens = cachedInputTokens
        self.model = model
        self.effort = effort
        self.sourceID = sourceID
    }
}

enum ModelInferenceDegradationLevel: String, Codable, Equatable {
    case normal
    case watch
    case high
    case notApplicable
    case insufficientData
}

struct ModelInferenceTimeBucket: Identifiable, Equatable, Codable {
    let id: String
    let label: String
    let hourOfDay: Int?
    let callCount: Int
    let p50DurationSeconds: Double
    let p90DurationSeconds: Double
    let effectiveOutputTokensPerSecond: Double
    let reasoningTokenShare: Double
    let averageReasoningTokensPerCall: Double
    let p50ReasoningTokens: Double
    let reasoningTriggerRate: Double
    let degradationRiskScore: Int?
    let degradationLevel: ModelInferenceDegradationLevel
    let expectedReasoningShare: Double?
    let distinctSessionCount: Int?
    let isSingleSessionCapped: Bool?

    init(
        id: String,
        label: String,
        hourOfDay: Int?,
        callCount: Int,
        p50DurationSeconds: Double,
        p90DurationSeconds: Double,
        effectiveOutputTokensPerSecond: Double,
        reasoningTokenShare: Double,
        averageReasoningTokensPerCall: Double,
        p50ReasoningTokens: Double,
        reasoningTriggerRate: Double,
        degradationRiskScore: Int?,
        degradationLevel: ModelInferenceDegradationLevel,
        expectedReasoningShare: Double? = nil,
        distinctSessionCount: Int? = nil,
        isSingleSessionCapped: Bool? = nil
    ) {
        self.id = id
        self.label = label
        self.hourOfDay = hourOfDay
        self.callCount = callCount
        self.p50DurationSeconds = p50DurationSeconds
        self.p90DurationSeconds = p90DurationSeconds
        self.effectiveOutputTokensPerSecond = effectiveOutputTokensPerSecond
        self.reasoningTokenShare = reasoningTokenShare
        self.averageReasoningTokensPerCall = averageReasoningTokensPerCall
        self.p50ReasoningTokens = p50ReasoningTokens
        self.reasoningTriggerRate = reasoningTriggerRate
        self.degradationRiskScore = degradationRiskScore
        self.degradationLevel = degradationLevel
        self.expectedReasoningShare = expectedReasoningShare
        self.distinctSessionCount = distinctSessionCount
        self.isSingleSessionCapped = isSingleSessionCapped
    }
}

struct ModelInferenceComboDrift: Identifiable, Equatable, Codable {
    let id: String
    let model: String
    let effort: String
    let totalCallCount: Int
    let baselineThroughput: Double
    let baselineReasoningShare: Double
    let baselineP50ReasoningTokens: Double
    let baselineTriggerRate: Double
    let currentLevel: ModelInferenceDegradationLevel
    let currentRiskScore: Int?
    let currentReasoningShare: Double?
    let currentThroughput: Double?
    let currentShareDeltaPercent: Double?
    let currentThroughputDeltaPercent: Double?
    let fastestHourOfDay: Int?
    let fastestHourThroughput: Double?
    let slowestHourOfDay: Int?
    let slowestHourThroughput: Double?
    let riskyHoursOfDay: [Int]
    let hourlyBuckets: [ModelInferenceTimeBucket]
    let dailyBuckets: [ModelInferenceTimeBucket]
    let intradayHourlyBuckets: [ModelInferenceTimeBucket]
    let currentExpectedReasoningShare: Double?
    let currentDistinctSessionCount: Int?
    let currentIsSingleSessionCapped: Bool?
    let baselineVolatilityCV: Double?

    init(
        id: String,
        model: String,
        effort: String,
        totalCallCount: Int,
        baselineThroughput: Double,
        baselineReasoningShare: Double,
        baselineP50ReasoningTokens: Double,
        baselineTriggerRate: Double,
        currentLevel: ModelInferenceDegradationLevel,
        currentRiskScore: Int?,
        currentReasoningShare: Double?,
        currentThroughput: Double?,
        currentShareDeltaPercent: Double?,
        currentThroughputDeltaPercent: Double?,
        fastestHourOfDay: Int?,
        fastestHourThroughput: Double?,
        slowestHourOfDay: Int?,
        slowestHourThroughput: Double?,
        riskyHoursOfDay: [Int],
        hourlyBuckets: [ModelInferenceTimeBucket],
        dailyBuckets: [ModelInferenceTimeBucket],
        intradayHourlyBuckets: [ModelInferenceTimeBucket],
        currentExpectedReasoningShare: Double? = nil,
        currentDistinctSessionCount: Int? = nil,
        currentIsSingleSessionCapped: Bool? = nil,
        baselineVolatilityCV: Double? = nil
    ) {
        self.id = id
        self.model = model
        self.effort = effort
        self.totalCallCount = totalCallCount
        self.baselineThroughput = baselineThroughput
        self.baselineReasoningShare = baselineReasoningShare
        self.baselineP50ReasoningTokens = baselineP50ReasoningTokens
        self.baselineTriggerRate = baselineTriggerRate
        self.currentLevel = currentLevel
        self.currentRiskScore = currentRiskScore
        self.currentReasoningShare = currentReasoningShare
        self.currentThroughput = currentThroughput
        self.currentShareDeltaPercent = currentShareDeltaPercent
        self.currentThroughputDeltaPercent = currentThroughputDeltaPercent
        self.fastestHourOfDay = fastestHourOfDay
        self.fastestHourThroughput = fastestHourThroughput
        self.slowestHourOfDay = slowestHourOfDay
        self.slowestHourThroughput = slowestHourThroughput
        self.riskyHoursOfDay = riskyHoursOfDay
        self.hourlyBuckets = hourlyBuckets
        self.dailyBuckets = dailyBuckets
        self.intradayHourlyBuckets = intradayHourlyBuckets
        self.currentExpectedReasoningShare = currentExpectedReasoningShare
        self.currentDistinctSessionCount = currentDistinctSessionCount
        self.currentIsSingleSessionCapped = currentIsSingleSessionCapped
        self.baselineVolatilityCV = baselineVolatilityCV
    }
}

struct ModelInferenceContextBucket: Identifiable, Equatable, Codable {
    let id: String
    let label: String
    let callCount: Int
    let p50DurationSeconds: Double
    let p90DurationSeconds: Double
    let effectiveOutputTokensPerSecond: Double
    let averageCacheHitRate: Double
    let averageInputTokens: Double
}

enum ModelInferenceCacheTierKind: String, Codable, CaseIterable, Identifiable, Equatable {
    case high
    case partial
    case miss

    var id: String { rawValue }
}

struct ModelInferenceCacheImpactTier: Identifiable, Equatable, Codable {
    let kind: ModelInferenceCacheTierKind
    let callCount: Int
    let p50DurationSeconds: Double
    let p90DurationSeconds: Double
    let effectiveOutputTokensPerSecond: Double
    let averageUncachedInputTokens: Double

    var id: String { kind.rawValue }
}

struct ModelInferenceContextScopeSummary: Identifiable, Equatable, Codable {
    let id: String
    let model: String?
    let effort: String?
    let totalSampleCount: Int
    let buckets: [ModelInferenceContextBucket]
    let cacheImpactSampleCount: Int
    let cacheImpactTiers: [ModelInferenceCacheImpactTier]
    let cacheMissSlowdownMultiplier: Double?
    let cacheMissAverageUncachedTokens: Double?
}

struct ModelInferenceSample: Equatable, Codable {
    let completedAt: Date
    let durationSeconds: Double
    let outputTokens: Int64
    let reasoningOutputTokens: Int64
    let inputTokens: Int64
    let cachedInputTokens: Int64
    let model: String
    let effort: String
    let eventIdentity: CodexTokenEventIdentity

    init(
        completedAt: Date,
        durationSeconds: Double,
        outputTokens: Int64,
        reasoningOutputTokens: Int64,
        inputTokens: Int64 = 0,
        cachedInputTokens: Int64 = 0,
        model: String,
        effort: String,
        eventIdentity: CodexTokenEventIdentity
    ) {
        self.completedAt = completedAt
        self.durationSeconds = durationSeconds
        self.outputTokens = outputTokens
        self.reasoningOutputTokens = reasoningOutputTokens
        self.inputTokens = max(inputTokens, 0)
        self.cachedInputTokens = min(max(cachedInputTokens, 0), max(inputTokens, 0))
        self.model = model
        self.effort = effort
        self.eventIdentity = eventIdentity
    }

    private enum CodingKeys: String, CodingKey {
        case completedAt
        case durationSeconds
        case outputTokens
        case reasoningOutputTokens
        case inputTokens
        case cachedInputTokens
        case model
        case effort
        case eventIdentity
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        completedAt = try container.decode(Date.self, forKey: .completedAt)
        durationSeconds = try container.decode(Double.self, forKey: .durationSeconds)
        outputTokens = try container.decode(Int64.self, forKey: .outputTokens)
        reasoningOutputTokens = try container.decode(Int64.self, forKey: .reasoningOutputTokens)
        let rawInput = max(try container.decodeIfPresent(Int64.self, forKey: .inputTokens) ?? 0, 0)
        let rawCached = max(try container.decodeIfPresent(Int64.self, forKey: .cachedInputTokens) ?? 0, 0)
        inputTokens = rawInput
        cachedInputTokens = min(rawCached, rawInput)
        model = try container.decode(String.self, forKey: .model)
        effort = try container.decode(String.self, forKey: .effort)
        eventIdentity = try container.decode(CodexTokenEventIdentity.self, forKey: .eventIdentity)
    }
}

enum ModelInferencePeriod: String, Codable, CaseIterable, Identifiable, Equatable {
    case today
    case sevenDays
    case twentyEightDays

    var id: String { rawValue }

    var dayCount: Int {
        switch self {
        case .today: 1
        case .sevenDays: 7
        case .twentyEightDays: 28
        }
    }
}

enum ModelInferenceTokenEventSource: String, Codable, Equatable {
    case tokenCount
    case tokenUsageRecord
}

func modelInferenceEffortSortRank(_ effort: String) -> Int {
    switch effort.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "none": 0
    case "minimal": 1
    case "low": 2
    case "medium": 3
    case "high": 4
    case "xhigh": 5
    case "max": 6
    case "ultra": 7
    case "persistent": 8
    default: 9
    }
}

func formattedModelInferenceEffort(_ effort: String) -> String {
    let trimmed = effort.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return effort }
    switch trimmed.lowercased() {
    case "xhigh": return "XHigh"
    default: return trimmed.prefix(1).uppercased() + trimmed.dropFirst().lowercased()
    }
}

struct ModelInferencePerformanceGroup: Identifiable, Equatable, Codable {
    let id: String
    let model: String
    let effort: String
    let callCount: Int
    let averageDailyCallCount: Double
    let averageDurationSeconds: Double
    let p50DurationSeconds: Double
    let p90DurationSeconds: Double
    let effectiveOutputTokensPerSecond: Double
    let outputTokens: Int64
    let reasoningOutputTokens: Int64
    let reasoningCallCount: Int?
    let p50ReasoningTokens: Double?
    let p90ReasoningTokens: Double?
    let p50VisibleOutputTokens: Double?
    let p90VisibleOutputTokens: Double?

    init(
        id: String,
        model: String,
        effort: String,
        callCount: Int,
        averageDailyCallCount: Double,
        averageDurationSeconds: Double,
        p50DurationSeconds: Double,
        p90DurationSeconds: Double,
        effectiveOutputTokensPerSecond: Double,
        outputTokens: Int64,
        reasoningOutputTokens: Int64,
        reasoningCallCount: Int? = nil,
        p50ReasoningTokens: Double? = nil,
        p90ReasoningTokens: Double? = nil,
        p50VisibleOutputTokens: Double? = nil,
        p90VisibleOutputTokens: Double? = nil
    ) {
        self.id = id
        self.model = model
        self.effort = effort
        self.callCount = callCount
        self.averageDailyCallCount = averageDailyCallCount
        self.averageDurationSeconds = averageDurationSeconds
        self.p50DurationSeconds = p50DurationSeconds
        self.p90DurationSeconds = p90DurationSeconds
        self.effectiveOutputTokensPerSecond = effectiveOutputTokensPerSecond
        self.outputTokens = outputTokens
        self.reasoningOutputTokens = reasoningOutputTokens
        self.reasoningCallCount = reasoningCallCount
        self.p50ReasoningTokens = p50ReasoningTokens
        self.p90ReasoningTokens = p90ReasoningTokens
        self.p50VisibleOutputTokens = p50VisibleOutputTokens
        self.p90VisibleOutputTokens = p90VisibleOutputTokens
    }

    var clampedReasoningOutputTokens: Int64 {
        min(max(reasoningOutputTokens, 0), max(outputTokens, 0))
    }

    var visibleOutputTokens: Int64 {
        max(outputTokens - clampedReasoningOutputTokens, 0)
    }

    var reasoningTokenShare: Double {
        guard outputTokens > 0 else { return 0 }
        return Double(clampedReasoningOutputTokens) / Double(outputTokens)
    }

    var visibleOutputTokenShare: Double {
        guard outputTokens > 0 else { return 0 }
        return max(0, 1 - reasoningTokenShare)
    }

    var averageOutputTokensPerCall: Double {
        guard callCount > 0 else { return 0 }
        return Double(max(outputTokens, 0)) / Double(callCount)
    }

    var averageReasoningTokensPerCall: Double {
        guard callCount > 0 else { return 0 }
        return Double(clampedReasoningOutputTokens) / Double(callCount)
    }

    var averageVisibleOutputTokensPerCall: Double {
        guard callCount > 0 else { return 0 }
        return Double(visibleOutputTokens) / Double(callCount)
    }

    var reasoningTriggerRate: Double? {
        guard callCount > 0, let reasoningCallCount else { return nil }
        return Double(min(max(reasoningCallCount, 0), callCount)) / Double(callCount)
    }

    var visibleOutputTokensPerSecond: Double {
        effectiveOutputTokensPerSecond * visibleOutputTokenShare
    }

    func estimatedReasoningCost(using catalog: ModelPricingCatalog = .shared) -> (costUSD: Double, usesReferencePricing: Bool) {
        let price = catalog.price(for: model)
        let cost = Double(clampedReasoningOutputTokens) / 1_000_000.0 * price.outputPerMillion
        return (cost, price.usesReferencePricing)
    }
}

struct ModelInferencePerformance: Equatable, Codable {
    let period: ModelInferencePeriod
    let coverageDayCount: Int
    let groups: [ModelInferencePerformanceGroup]
    let totalCallCount: Int
    let usWorkdayStartHour: Int?
    let comboDrifts: [ModelInferenceComboDrift]?
    let contextScopes: [ModelInferenceContextScopeSummary]?

    init(
        period: ModelInferencePeriod,
        coverageDayCount: Int,
        groups: [ModelInferencePerformanceGroup],
        totalCallCount: Int,
        usWorkdayStartHour: Int? = nil,
        comboDrifts: [ModelInferenceComboDrift]? = nil,
        contextScopes: [ModelInferenceContextScopeSummary]? = nil
    ) {
        self.period = period
        self.coverageDayCount = coverageDayCount
        self.groups = groups
        self.totalCallCount = totalCallCount
        self.usWorkdayStartHour = usWorkdayStartHour
        self.comboDrifts = comboDrifts
        self.contextScopes = contextScopes
    }

    func displayGroups() -> [ModelInferencePerformanceGroup] {
        groups.sorted { lhs, rhs in
            if lhs.callCount != rhs.callCount { return lhs.callCount > rhs.callCount }
            if lhs.p50DurationSeconds != rhs.p50DurationSeconds {
                return lhs.p50DurationSeconds < rhs.p50DurationSeconds
            }
            return lhs.id < rhs.id
        }
    }

    func reasoningDisplayGroups() -> [ModelInferencePerformanceGroup] {
        var callsByModel: [String: Int] = [:]
        for group in groups {
            callsByModel[group.model.lowercased(), default: 0] += group.callCount
        }
        return groups.sorted { lhs, rhs in
            let lhsModelKey = lhs.model.lowercased()
            let rhsModelKey = rhs.model.lowercased()
            if lhsModelKey != rhsModelKey {
                let lhsModelCalls = callsByModel[lhsModelKey, default: 0]
                let rhsModelCalls = callsByModel[rhsModelKey, default: 0]
                if lhsModelCalls != rhsModelCalls { return lhsModelCalls > rhsModelCalls }
                return lhsModelKey < rhsModelKey
            }
            let lhsRank = modelInferenceEffortSortRank(lhs.effort)
            let rhsRank = modelInferenceEffortSortRank(rhs.effort)
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            let lhsEffort = lhs.effort.lowercased()
            let rhsEffort = rhs.effort.lowercased()
            if lhsEffort != rhsEffort { return lhsEffort < rhsEffort }
            return lhs.id < rhs.id
        }
    }

    var totalOutputTokens: Int64 {
        groups.reduce(Int64(0)) { $0 + max($1.outputTokens, 0) }
    }

    var totalReasoningOutputTokens: Int64 {
        groups.reduce(Int64(0)) { $0 + $1.clampedReasoningOutputTokens }
    }

    var totalVisibleOutputTokens: Int64 {
        groups.reduce(Int64(0)) { $0 + $1.visibleOutputTokens }
    }

    var overallReasoningTokenShare: Double {
        let total = totalOutputTokens
        guard total > 0 else { return 0 }
        return Double(totalReasoningOutputTokens) / Double(total)
    }

    var averageReasoningTokensPerCall: Double {
        guard totalCallCount > 0 else { return 0 }
        return Double(totalReasoningOutputTokens) / Double(totalCallCount)
    }

    var averageVisibleOutputTokensPerCall: Double {
        guard totalCallCount > 0 else { return 0 }
        return Double(totalVisibleOutputTokens) / Double(totalCallCount)
    }

    var overallReasoningTriggerRate: Double? {
        let nonEmptyGroups = groups.filter { $0.callCount > 0 }
        guard !nonEmptyGroups.isEmpty else { return nil }
        var triggered = 0
        var total = 0
        for group in nonEmptyGroups {
            guard let count = group.reasoningCallCount else { return nil }
            triggered += min(max(count, 0), group.callCount)
            total += group.callCount
        }
        guard total > 0 else { return nil }
        return Double(triggered) / Double(total)
    }
}

struct ModelInferencePerformanceHistory: Equatable, Codable {
    let recordingStartedAt: Date
    let today: ModelInferencePerformance?
    let sevenDays: ModelInferencePerformance?
    let twentyEightDays: ModelInferencePerformance?

    func performance(for period: ModelInferencePeriod) -> ModelInferencePerformance? {
        switch period {
        case .today: today
        case .sevenDays: sevenDays
        case .twentyEightDays: twentyEightDays
        }
    }

    func trimmedForCompactSnapshot() -> ModelInferencePerformanceHistory {
        func trim(_ perf: ModelInferencePerformance?) -> ModelInferencePerformance? {
            guard let perf else { return nil }
            return ModelInferencePerformance(
                period: perf.period,
                coverageDayCount: perf.coverageDayCount,
                groups: perf.groups,
                totalCallCount: perf.totalCallCount,
                usWorkdayStartHour: perf.usWorkdayStartHour,
                comboDrifts: perf.comboDrifts.map { Array($0.prefix(3)) },
                contextScopes: perf.contextScopes.map { Array($0.prefix(2)) }
            )
        }
        return ModelInferencePerformanceHistory(
            recordingStartedAt: recordingStartedAt,
            today: trim(today),
            sevenDays: trim(sevenDays),
            twentyEightDays: trim(twentyEightDays)
        )
    }
}

struct ModelInferenceHistoryArchive: Equatable, Codable {
    var recordingStartedAt: Date
    var samplesBySourceID: [String: [ModelInferenceSample]]

    init(recordingStartedAt: Date, samplesBySourceID: [String: [ModelInferenceSample]] = [:]) {
        self.recordingStartedAt = recordingStartedAt
        self.samplesBySourceID = samplesBySourceID
    }

    var samples: [ModelInferenceSample] {
        samplesBySourceID.values.flatMap { $0 }
    }

    var sampleRows: [ModelInferenceSampleRow] {
        samplesBySourceID.flatMap { sourceID, items in
            items.map {
                ModelInferenceSampleRow(
                    completedAt: $0.completedAt,
                    durationSeconds: $0.durationSeconds,
                    outputTokens: $0.outputTokens,
                    reasoningOutputTokens: $0.reasoningOutputTokens,
                    inputTokens: $0.inputTokens,
                    cachedInputTokens: $0.cachedInputTokens,
                    model: $0.model,
                    effort: $0.effort,
                    sourceID: sourceID
                )
            }
        }
    }

    mutating func replaceSamples(
        for sourceID: String,
        with samples: [ModelInferenceSample],
        retainingSince retentionStart: Date
    ) {
        guard !sourceID.isEmpty else { return }
        let retained = samples
            .filter {
                $0.completedAt >= retentionStart
                    && $0.durationSeconds >= modelInferenceMinimumCallDurationSeconds
            }
            .sorted { $0.completedAt < $1.completedAt }
        if retained.isEmpty {
            samplesBySourceID.removeValue(forKey: sourceID)
        } else {
            samplesBySourceID[sourceID] = retained
            if let earliest = retained.first?.completedAt, earliest < recordingStartedAt {
                recordingStartedAt = earliest
            }
        }
    }

    mutating func compact(retainingSince retentionStart: Date, maximumSampleCount: Int) {
        let retained = samplesBySourceID.flatMap { sourceID, samples in
            samples
                .filter {
                    $0.completedAt >= retentionStart
                        && $0.durationSeconds >= modelInferenceMinimumCallDurationSeconds
                }
                .map { (sourceID: sourceID, sample: $0) }
        }
        .sorted { lhs, rhs in
            if lhs.sample.completedAt != rhs.sample.completedAt {
                return lhs.sample.completedAt > rhs.sample.completedAt
            }
            return lhs.sourceID < rhs.sourceID
        }
        .prefix(max(maximumSampleCount, 0))

        var grouped: [String: [ModelInferenceSample]] = [:]
        for item in retained {
            grouped[item.sourceID, default: []].append(item.sample)
        }
        samplesBySourceID = grouped.mapValues { samples in
            samples.sorted { $0.completedAt < $1.completedAt }
        }
    }
}

struct ModelInferenceCallTracker: Codable {
    private var activeModel: String?
    private var activeEffort: String?
    private var callStartedAt: Date?
    private var observedModelOutput = false
    private var pendingTokenUsageRecordDedupeSignature: CodexTokenEventIdentity?

    mutating func applyTurnContext(model: String?, effort: String?, at date: Date) {
        activeModel = normalizedValue(model)
        activeEffort = normalizedValue(effort)?.lowercased()
        callStartedAt = date
        observedModelOutput = false
        pendingTokenUsageRecordDedupeSignature = nil
    }

    mutating func applyInputBoundary(at date: Date) {
        if callStartedAt == nil || date > (callStartedAt ?? .distantPast) {
            callStartedAt = date
        }
        observedModelOutput = false
    }

    mutating func observeModelOutput() {
        observedModelOutput = true
    }

    mutating func consumeTokenEvent(
        at completedAt: Date,
        lastUsage: CodexTokenCounterSample?,
        modelOverride: String? = nil,
        source: ModelInferenceTokenEventSource = .tokenCount,
        eventIdentity: CodexTokenEventIdentity
    ) -> ModelInferenceSample? {
        let usageDedupeSignature = lastUsage.map {
            CodexTokenEventIdentity(cumulative: nil, lastUsage: $0)
        }

        if source == .tokenCount,
           let pending = pendingTokenUsageRecordDedupeSignature,
           let usageDedupeSignature,
           pending == usageDedupeSignature {
            pendingTokenUsageRecordDedupeSignature = nil
            return nil
        }

        defer {
            if source == .tokenUsageRecord {
                pendingTokenUsageRecordDedupeSignature = usageDedupeSignature
            } else {
                pendingTokenUsageRecordDedupeSignature = nil
            }
            callStartedAt = completedAt
            observedModelOutput = false
        }

        guard let model = normalizedValue(modelOverride) ?? activeModel,
              let effort = activeEffort,
              let startedAt = callStartedAt,
              observedModelOutput,
              completedAt.timeIntervalSince(startedAt) >= modelInferenceMinimumCallDurationSeconds,
              let lastUsage,
              !lastUsage.hasNegativeValue
        else { return nil }

        let usage = lastUsage.snapshot()
        guard usage.outputTokens > 0 else { return nil }

        return ModelInferenceSample(
            completedAt: completedAt,
            durationSeconds: completedAt.timeIntervalSince(startedAt),
            outputTokens: usage.outputTokens,
            reasoningOutputTokens: min(max(usage.reasoningOutputTokens, 0), usage.outputTokens),
            inputTokens: max(usage.inputTokens, 0),
            cachedInputTokens: min(max(usage.cachedInputTokens, 0), max(usage.inputTokens, 0)),
            model: model,
            effort: effort,
            eventIdentity: eventIdentity
        )
    }

    private func normalizedValue(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }
}

enum ModelInferencePerformanceBuilder {
    private struct CalendarDayHourLookup {
        private struct DayEntry {
            let dayStart: Date
            let startEpoch: TimeInterval
            let endEpoch: TimeInterval
            let isUniform24h: Bool
        }

        private let calendar: Calendar
        private let entries: [DayEntry]
        private let firstStart: TimeInterval
        private let lastEnd: TimeInterval

        init(windowStart: Date, windowEnd: Date, calendar: Calendar) {
            self.calendar = calendar
            let tz = calendar.timeZone
            var built: [DayEntry] = []
            built.reserveCapacity(32)
            var current = calendar.startOfDay(for: windowStart)
            var guardCount = 0
            while current < windowEnd && guardCount < 400 {
                guardCount += 1
                guard let next = calendar.date(byAdding: .day, value: 1, to: current),
                      next > current else {
                    break
                }
                let startEpoch = current.timeIntervalSince1970
                let endEpoch = next.timeIntervalSince1970
                let uniform: Bool
                if endEpoch - startEpoch == 86_400 {
                    let offsetStart = tz.secondsFromGMT(for: current)
                    let offsetMid = tz.secondsFromGMT(for: Date(timeIntervalSince1970: startEpoch + 43_200))
                    let offsetEnd = tz.secondsFromGMT(for: Date(timeIntervalSince1970: endEpoch - 1))
                    uniform = (offsetStart == offsetMid && offsetStart == offsetEnd)
                } else {
                    uniform = false
                }
                built.append(DayEntry(
                    dayStart: current,
                    startEpoch: startEpoch,
                    endEpoch: endEpoch,
                    isUniform24h: uniform
                ))
                current = next
            }
            self.entries = built
            self.firstStart = built.first?.startEpoch ?? .greatestFiniteMagnitude
            self.lastEnd = built.last?.endEpoch ?? -.greatestFiniteMagnitude
        }

        func dayAndHour(for date: Date) -> (dayStart: Date, hour: Int) {
            let t = date.timeIntervalSince1970
            if !entries.isEmpty && t >= firstStart && t < lastEnd {
                var idx = min(max(Int((t - firstStart) / 86_400.0), 0), entries.count - 1)
                while idx > 0 && t < entries[idx].startEpoch { idx -= 1 }
                while idx + 1 < entries.count && t >= entries[idx].endEpoch { idx += 1 }
                let entry = entries[idx]
                if t >= entry.startEpoch && t < entry.endEpoch {
                    if entry.isUniform24h {
                        let hour = min(max(Int((t - entry.startEpoch) / 3_600.0), 0), 23)
                        return (entry.dayStart, hour)
                    }
                    return (entry.dayStart, min(max(calendar.component(.hour, from: date), 0), 23))
                }
            }
            return (
                calendar.startOfDay(for: date),
                min(max(calendar.component(.hour, from: date), 0), 23)
            )
        }

        func dayStart(for date: Date) -> Date {
            dayAndHour(for: date).dayStart
        }

        func hour(for date: Date) -> Int {
            dayAndHour(for: date).hour
        }
    }

    private struct ContextMetricSlice {
        let callCount: Int
        let throughput: Double
        let reasoningShare: Double
        let p50ReasoningTokens: Double
        let triggerRate: Double

        var supportsDegradationCheck: Bool {
            reasoningShare >= 0.03 || p50ReasoningTokens >= 5
        }
    }

    private struct ReferenceBaselineSnapshot {
        let global: ContextMetricSlice
        let byContextBucket: [ContextMetricSlice?] // Fixed length 5 matching contextBucketSpecs
        let knownContextCallCount: Int

        var supportsDegradationCheck: Bool {
            global.supportsDegradationCheck
        }

        func expectedBaseline(for targetRows: [ModelInferenceSampleRow]) -> (
            throughput: Double,
            reasoningShare: Double,
            p50ReasoningTokens: Double,
            triggerRate: Double,
            usedContextDeconfounding: Bool
        ) {
            guard !targetRows.isEmpty else {
                return (
                    global.throughput,
                    global.reasoningShare,
                    global.p50ReasoningTokens,
                    global.triggerRate,
                    false
                )
            }
            var knownCount = 0
            var unknownCount = 0
            var unknownOut: Int64 = 0
            var totalOut: Int64 = 0
            var bucketCount = [Int](repeating: 0, count: 5)
            var bucketOut = [Int64](repeating: 0, count: 5)

            for row in targetRows {
                totalOut += row.outputTokens
                if let idx = Self.contextBucketIndex(for: row.inputTokens) {
                    knownCount += 1
                    bucketCount[idx] += 1
                    bucketOut[idx] += row.outputTokens
                } else {
                    unknownCount += 1
                    unknownOut += row.outputTokens
                }
            }

            return computeExpectedBaseline(
                totalCount: targetRows.count,
                totalOut: totalOut,
                knownCount: knownCount,
                unknownCount: unknownCount,
                unknownOut: unknownOut,
                bucketCount: bucketCount,
                bucketOut: bucketOut
            )
        }

        func expectedBaseline(
            totalCount: Int,
            totalOutput: Int64,
            bucketCount: [Int],
            bucketOut: [Int64]
        ) -> (
            throughput: Double,
            reasoningShare: Double,
            p50ReasoningTokens: Double,
            triggerRate: Double,
            usedContextDeconfounding: Bool
        ) {
            guard totalCount > 0 else {
                return (
                    global.throughput,
                    global.reasoningShare,
                    global.p50ReasoningTokens,
                    global.triggerRate,
                    false
                )
            }
            var knownCount = 0
            var knownOut: Int64 = 0
            for b in 0..<5 {
                knownCount += bucketCount[b]
                knownOut += bucketOut[b]
            }
            return computeExpectedBaseline(
                totalCount: totalCount,
                totalOut: totalOutput,
                knownCount: knownCount,
                unknownCount: max(totalCount - knownCount, 0),
                unknownOut: max(totalOutput - knownOut, 0),
                bucketCount: bucketCount,
                bucketOut: bucketOut
            )
        }

        private func computeExpectedBaseline(
            totalCount: Int,
            totalOut: Int64,
            knownCount: Int,
            unknownCount: Int,
            unknownOut: Int64,
            bucketCount: [Int],
            bucketOut: [Int64]
        ) -> (
            throughput: Double,
            reasoningShare: Double,
            p50ReasoningTokens: Double,
            triggerRate: Double,
            usedContextDeconfounding: Bool
        ) {
            guard knownContextCallCount >= modelInferenceMinimumDiagnosticSampleCount,
                  knownCount * 2 >= totalCount,
                  totalOut > 0 else {
                return (
                    global.throughput,
                    global.reasoningShare,
                    global.p50ReasoningTokens,
                    global.triggerRate,
                    false
                )
            }

            let totalN = Double(totalCount)
            let totalOutD = Double(totalOut)
            let k = modelInferenceContextShrinkagePrior

            var expShare = (Double(unknownOut) / totalOutD) * global.reasoningShare
            var expP50 = (Double(unknownCount) / totalN) * global.p50ReasoningTokens
            var expTrig = (Double(unknownCount) / totalN) * global.triggerRate
            var expDur = global.throughput > 0 ? (Double(unknownOut) / max(global.throughput, 0.1)) : 0

            for b in 0..<5 where bucketCount[b] > 0 {
                let shrunk: ContextMetricSlice
                if let ref = byContextBucket[b], ref.callCount > 0 {
                    let w = Double(ref.callCount) / (Double(ref.callCount) + k)
                    shrunk = ContextMetricSlice(
                        callCount: ref.callCount,
                        throughput: w * ref.throughput + (1 - w) * global.throughput,
                        reasoningShare: w * ref.reasoningShare + (1 - w) * global.reasoningShare,
                        p50ReasoningTokens: w * ref.p50ReasoningTokens + (1 - w) * global.p50ReasoningTokens,
                        triggerRate: w * ref.triggerRate + (1 - w) * global.triggerRate
                    )
                } else {
                    shrunk = global
                }
                let outW = Double(bucketOut[b]) / totalOutD
                let cntW = Double(bucketCount[b]) / totalN
                expShare += outW * shrunk.reasoningShare
                expP50 += cntW * shrunk.p50ReasoningTokens
                expTrig += cntW * shrunk.triggerRate
                if shrunk.throughput > 0 {
                    expDur += Double(bucketOut[b]) / max(shrunk.throughput, 0.1)
                }
            }

            let expThroughput = expDur > 0 ? (totalOutD / expDur) : global.throughput
            return (expThroughput, expShare, expP50, expTrig, true)
        }

        static func contextBucketIndex(for inputTokens: Int64) -> Int? {
            guard inputTokens > 0 else { return nil }
            if inputTokens < 32_000 { return 0 }
            if inputTokens < 64_000 { return 1 }
            if inputTokens < 128_000 { return 2 }
            if inputTokens < 200_000 { return 3 }
            return 4
        }
    }

    private final class ComboReferencePool {
        private struct IndexedRow {
            let dayIndex: Int16
            let hourOfDay: Int8
            let ctxIndex: Int8
            let clampedReasoning: Int64
        }

        private struct Accumulator {
            var count: Int = 0
            var totalDuration: Double = 0
            var totalOutput: Int64 = 0
            var totalReasoning: Int64 = 0
            var triggeredCount: Int = 0

            mutating func add(_ row: ModelInferenceSampleRow, clampedReasoning: Int64) {
                count += 1
                totalDuration += row.durationSeconds
                totalOutput += row.outputTokens
                totalReasoning += clampedReasoning
                if clampedReasoning > 0 { triggeredCount += 1 }
            }

            func subtracting(_ other: Accumulator) -> Accumulator {
                Accumulator(
                    count: max(count - other.count, 0),
                    totalDuration: max(totalDuration - other.totalDuration, 0),
                    totalOutput: max(totalOutput - other.totalOutput, 0),
                    totalReasoning: max(totalReasoning - other.totalReasoning, 0),
                    triggeredCount: max(triggeredCount - other.triggeredCount, 0)
                )
            }
        }

        private let sortedByReasoning: [IndexedRow]
        private let dayDateToIndex: [Date: Int16]
        private let totalGlobal: Accumulator
        private let totalByCtx: [Accumulator]
        private let byDayGlobal: [Accumulator]
        private let byDayCtx: [[Accumulator]]
        private let byDayCtxCounts: [[Int]]
        private let byDayCtxOutputs: [[Int64]]
        private let byHourGlobal: [Accumulator]
        private let byHourCtx: [[Accumulator]]

        private var cachedFullSnapshot: ReferenceBaselineSnapshot?
        private var hasComputedFullSnapshot = false
        private var cachedFullVolatility: Double?
        private var hasComputedFullVolatility = false
        private var cachedDaySnapshots: [Int16: ReferenceBaselineSnapshot?] = [:]
        private var cachedHourSnapshots: [Int8: ReferenceBaselineSnapshot?] = [:]
        private var cachedDayVolatilities: [Int16: Double?] = [:]

        init(rows: [ModelInferenceSampleRow], dayHourLookup: CalendarDayHourLookup) {
            var dayMap: [Date: Int16] = [:]
            var totalG = Accumulator()
            var totalC = [Accumulator](repeating: Accumulator(), count: 5)
            var dayG: [Accumulator] = []
            var dayC: [[Accumulator]] = []
            var hourG = [Accumulator](repeating: Accumulator(), count: 24)
            var hourC = [[Accumulator]](repeating: [Accumulator](repeating: Accumulator(), count: 5), count: 24)
            var indexed: [IndexedRow] = []
            indexed.reserveCapacity(rows.count)

            for row in rows {
                let (dayStart, hour) = dayHourLookup.dayAndHour(for: row.completedAt)
                let dIdx: Int16
                if let existing = dayMap[dayStart] {
                    dIdx = existing
                } else {
                    dIdx = Int16(dayG.count)
                    dayMap[dayStart] = dIdx
                    dayG.append(Accumulator())
                    dayC.append([Accumulator](repeating: Accumulator(), count: 5))
                }
                let clampedReas = min(max(row.reasoningOutputTokens, 0), row.outputTokens)
                let ctxIdx = ReferenceBaselineSnapshot.contextBucketIndex(for: row.inputTokens)

                totalG.add(row, clampedReasoning: clampedReas)
                dayG[Int(dIdx)].add(row, clampedReasoning: clampedReas)
                hourG[hour].add(row, clampedReasoning: clampedReas)

                if let ctxIdx {
                    totalC[ctxIdx].add(row, clampedReasoning: clampedReas)
                    dayC[Int(dIdx)][ctxIdx].add(row, clampedReasoning: clampedReas)
                    hourC[hour][ctxIdx].add(row, clampedReasoning: clampedReas)
                }

                indexed.append(IndexedRow(
                    dayIndex: dIdx,
                    hourOfDay: Int8(hour),
                    ctxIndex: ctxIdx.map(Int8.init) ?? -1,
                    clampedReasoning: clampedReas
                ))
            }

            indexed.sort { $0.clampedReasoning < $1.clampedReasoning }
            self.sortedByReasoning = indexed
            self.dayDateToIndex = dayMap
            self.totalGlobal = totalG
            self.totalByCtx = totalC
            self.byDayGlobal = dayG
            self.byDayCtx = dayC
            self.byDayCtxCounts = dayC.map { $0.map(\.count) }
            self.byDayCtxOutputs = dayC.map { $0.map(\.totalOutput) }
            self.byHourGlobal = hourG
            self.byHourCtx = hourC
        }

        var fullSnapshot: ReferenceBaselineSnapshot? {
            if hasComputedFullSnapshot { return cachedFullSnapshot }
            hasComputedFullSnapshot = true
            let computed = buildSnapshot(excludedDayIndex: nil, excludedHour: nil, requireMinimum: false)
            cachedFullSnapshot = computed
            return computed
        }

        func snapshot(excludingDay dayStart: Date) -> ReferenceBaselineSnapshot? {
            guard let dIdx = dayDateToIndex[dayStart] else {
                // Excluding a day absent from the pool equals the full pool subject to minimum count.
                if let cached = cachedDaySnapshots[-1] { return cached }
                let computed = buildSnapshot(excludedDayIndex: nil, excludedHour: nil, requireMinimum: true)
                cachedDaySnapshots[-1] = computed
                return computed
            }
            if let cached = cachedDaySnapshots[dIdx] { return cached }
            let computed = buildSnapshot(excludedDayIndex: dIdx, excludedHour: nil, requireMinimum: true)
            cachedDaySnapshots[dIdx] = computed
            return computed
        }

        func snapshot(excludingHour hour: Int) -> ReferenceBaselineSnapshot? {
            guard (0..<24).contains(hour) else { return nil }
            let hKey = Int8(hour)
            if let cached = cachedHourSnapshots[hKey] { return cached }
            let computed = buildSnapshot(excludedDayIndex: nil, excludedHour: hKey, requireMinimum: true)
            cachedHourSnapshots[hKey] = computed
            return computed
        }

        private func buildSnapshot(
            excludedDayIndex: Int16?,
            excludedHour: Int8?,
            requireMinimum: Bool
        ) -> ReferenceBaselineSnapshot? {
            let remGlobal: Accumulator
            var remByCtx = totalByCtx

            if let dIdx = excludedDayIndex {
                let di = Int(dIdx)
                remGlobal = totalGlobal.subtracting(byDayGlobal[di])
                for b in 0..<5 {
                    remByCtx[b] = remByCtx[b].subtracting(byDayCtx[di][b])
                }
            } else if let h = excludedHour {
                let hi = Int(h)
                remGlobal = totalGlobal.subtracting(byHourGlobal[hi])
                for b in 0..<5 {
                    remByCtx[b] = remByCtx[b].subtracting(byHourCtx[hi][b])
                }
            } else {
                remGlobal = totalGlobal
            }

            let minCount = requireMinimum ? modelInferenceMinimumDiagnosticSampleCount : 1
            guard remGlobal.count >= minCount,
                  remGlobal.totalDuration > 0,
                  remGlobal.totalOutput > 0 else {
                return nil
            }

            // Simultaneous single-pass exact P50 for global (slot 5) and all 5 context buckets (slots 0..4),
            // with early exit as soon as all populated slots have captured their median upper index.
            let c0 = remByCtx[0].count, c1 = remByCtx[1].count, c2 = remByCtx[2].count
            let c3 = remByCtx[3].count, c4 = remByCtx[4].count, c5 = remGlobal.count
            let counts = [c0, c1, c2, c3, c4, c5]
            var seen = [Int](repeating: 0, count: 6)
            let loIdx = counts.map { $0 > 0 ? ($0 - 1) / 2 : -1 }
            let hiIdx = counts.map { $0 > 0 ? $0 / 2 : -1 }
            var loVal = [Double](repeating: 0, count: 6)
            var hiVal = [Double](repeating: 0, count: 6)
            var remainingSlots = 1
                + (c0 > 0 ? 1 : 0) + (c1 > 0 ? 1 : 0) + (c2 > 0 ? 1 : 0)
                + (c3 > 0 ? 1 : 0) + (c4 > 0 ? 1 : 0)

            for item in sortedByReasoning {
                if let dIdx = excludedDayIndex, item.dayIndex == dIdx { continue }
                if let h = excludedHour, item.hourOfDay == h { continue }
                let val = Double(item.clampedReasoning)
                let gPos = seen[5]
                if gPos <= hiIdx[5] {
                    if gPos == loIdx[5] { loVal[5] = val }
                    if gPos == hiIdx[5] {
                        hiVal[5] = val
                        remainingSlots -= 1
                    }
                }
                seen[5] = gPos + 1

                let b = Int(item.ctxIndex)
                if b >= 0 {
                    let bPos = seen[b]
                    if bPos <= hiIdx[b] {
                        if bPos == loIdx[b] { loVal[b] = val }
                        if bPos == hiIdx[b] {
                            hiVal[b] = val
                            remainingSlots -= 1
                        }
                    }
                    seen[b] = bPos + 1
                }
                if remainingSlots == 0 { break }
            }

            func makeSlice(_ acc: Accumulator, slot: Int) -> ContextMetricSlice? {
                guard acc.count > 0, acc.totalDuration > 0, acc.totalOutput > 0 else { return nil }
                return ContextMetricSlice(
                    callCount: acc.count,
                    throughput: Double(acc.totalOutput) / acc.totalDuration,
                    reasoningShare: Double(acc.totalReasoning) / Double(acc.totalOutput),
                    p50ReasoningTokens: 0.5 * (loVal[slot] + hiVal[slot]),
                    triggerRate: Double(acc.triggeredCount) / Double(acc.count)
                )
            }

            guard let globalSlice = makeSlice(remGlobal, slot: 5) else { return nil }
            let ctxSlices = (0..<5).map { makeSlice(remByCtx[$0], slot: $0) }
            let knownRef = remByCtx.reduce(0) { $0 + $1.count }
            return ReferenceBaselineSnapshot(
                global: globalSlice,
                byContextBucket: ctxSlices,
                knownContextCallCount: knownRef
            )
        }

        func fullVolatility() -> Double? {
            if hasComputedFullVolatility { return cachedFullVolatility }
            hasComputedFullVolatility = true
            guard let ref = fullSnapshot else { return nil }
            cachedFullVolatility = healthyShareVolatility(excludingDayIndex: nil, using: ref)
            return cachedFullVolatility
        }

        func healthyShareVolatility(excludingDay dayStart: Date?, using reference: ReferenceBaselineSnapshot) -> Double? {
            let excludedIdx = dayStart.flatMap { dayDateToIndex[$0] }
            if let excludedIdx {
                if let cached = cachedDayVolatilities[excludedIdx] { return cached }
                let computed = healthyShareVolatility(excludingDayIndex: excludedIdx, using: reference)
                cachedDayVolatilities[excludedIdx] = computed
                return computed
            }
            return healthyShareVolatility(excludingDayIndex: nil, using: reference)
        }

        private func healthyShareVolatility(excludingDayIndex: Int16?, using reference: ReferenceBaselineSnapshot) -> Double? {
            var relResiduals: [Double] = []
            relResiduals.reserveCapacity(byDayGlobal.count)

            for idx in 0..<byDayGlobal.count {
                if let excluded = excludingDayIndex, idx == Int(excluded) { continue }
                let acc = byDayGlobal[idx]
                guard acc.count >= modelInferenceMinimumDiagnosticSampleCount, acc.totalOutput > 0 else { continue }
                let obsShare = Double(acc.totalReasoning) / Double(acc.totalOutput)
                let exp = reference.expectedBaseline(
                    totalCount: acc.count,
                    totalOutput: acc.totalOutput,
                    bucketCount: byDayCtxCounts[idx],
                    bucketOut: byDayCtxOutputs[idx]
                )
                guard exp.reasoningShare > 0.01 else { continue }
                relResiduals.append((obsShare - exp.reasoningShare) / exp.reasoningShare)
            }

            guard relResiduals.count >= modelInferenceMinimumVolatilityDays else { return nil }
            relResiduals.sort()
            let p50 = ModelInferencePerformanceBuilder.percentile(relResiduals, fraction: 0.50)
            let p75 = ModelInferencePerformanceBuilder.percentile(relResiduals, fraction: 0.75)
            let sigma = 1.4826 * max(p75 - p50, 0)
            return min(max(sigma, modelInferenceVolatilityFloor), modelInferenceVolatilityCeiling)
        }
    }

    private struct ContextBucketSpec {
        let id: String
        let label: String
        let lowerBound: Int64
        let upperBound: Int64?
    }

    private static let contextBucketSpecs: [ContextBucketSpec] = [
        ContextBucketSpec(id: "<32K", label: "<32K", lowerBound: 0, upperBound: 32_000),
        ContextBucketSpec(id: "32-64K", label: "32–64K", lowerBound: 32_000, upperBound: 64_000),
        ContextBucketSpec(id: "64-128K", label: "64–128K", lowerBound: 64_000, upperBound: 128_000),
        ContextBucketSpec(id: "128-200K", label: "128–200K", lowerBound: 128_000, upperBound: 200_000),
        ContextBucketSpec(id: "200K+", label: "200K+", lowerBound: 200_000, upperBound: nil)
    ]

    static func usWorkdayStartHour(for calendar: Calendar) -> Int {
        let offsetHours = Int((Double(calendar.timeZone.secondsFromGMT()) / 3600.0).rounded())
        return ((13 + offsetHours) % 24 + 24) % 24
    }

    static func computeDegradationRisk(
        sampleCount: Int,
        reasoningShare: Double,
        p50ReasoningTokens: Double,
        triggerRate: Double,
        throughput: Double,
        baselineReasoningShare: Double,
        baselineP50ReasoningTokens: Double,
        baselineTriggerRate: Double,
        baselineThroughput: Double,
        healthyShareVolatility: Double? = nil,
        distinctSessionCount: Int? = nil
    ) -> (score: Int?, level: ModelInferenceDegradationLevel, isSingleSessionCapped: Bool) {
        let baselineHasReasoning = baselineReasoningShare >= 0.03 || baselineP50ReasoningTokens >= 5
        guard baselineHasReasoning else {
            return (nil, .notApplicable, false)
        }
        guard sampleCount >= modelInferenceMinimumDiagnosticSampleCount else {
            return (nil, .insufficientData, false)
        }
        let dropShare = baselineReasoningShare > 0.001
            ? max(0, (baselineReasoningShare - reasoningShare) / baselineReasoningShare)
            : 0
        let dropP50 = baselineP50ReasoningTokens >= 1
            ? max(0, (baselineP50ReasoningTokens - p50ReasoningTokens) / baselineP50ReasoningTokens)
            : 0
        let dropTrig = baselineTriggerRate > 0.01
            ? max(0, (baselineTriggerRate - triggerRate) / baselineTriggerRate)
            : 0
        var raw = 0.50 * dropShare + 0.30 * dropP50 + 0.20 * dropTrig
        if raw > 0.25 && baselineThroughput > 0 && throughput >= baselineThroughput * 0.95 {
            raw *= 1.15
        }
        let sampleWeight = Double(sampleCount) / (Double(sampleCount) + modelInferenceSampleShrinkagePrior)
        let volatilityFactor: Double
        if let sigma = healthyShareVolatility, sigma > 0 {
            let clampedSigma = min(max(sigma, modelInferenceVolatilityFloor), modelInferenceVolatilityCeiling)
            volatilityFactor = min(max(0.75 + 0.20 * (dropShare / clampedSigma), 0.75), 1.15)
        } else {
            volatilityFactor = 1.0
        }
        var score = min(max(Int((raw * sampleWeight * volatilityFactor * 100).rounded()), 0), 100)
        var isSingleSessionCapped = false
        if distinctSessionCount == 1 && score >= 45 {
            score = modelInferenceSingleSessionMaxScore
            isSingleSessionCapped = true
        }
        let level: ModelInferenceDegradationLevel
        if score >= 45 {
            level = .high
        } else if score >= 25 {
            level = .watch
        } else {
            level = .normal
        }
        return (score, level, isSingleSessionCapped)
    }

    static func makeHistory(
        samples: [ModelInferenceSample],
        recordingStartedAt: Date,
        dayStart: Date,
        calendar: Calendar,
        clearToday: Bool = false
    ) -> ModelInferencePerformanceHistory? {
        let rows = samples.map {
            ModelInferenceSampleRow(
                completedAt: $0.completedAt,
                durationSeconds: $0.durationSeconds,
                outputTokens: $0.outputTokens,
                reasoningOutputTokens: $0.reasoningOutputTokens,
                inputTokens: $0.inputTokens,
                cachedInputTokens: $0.cachedInputTokens,
                model: $0.model,
                effort: $0.effort,
                sourceID: nil
            )
        }
        return makeHistory(
            rows: rows,
            recordingStartedAt: recordingStartedAt,
            dayStart: dayStart,
            calendar: calendar,
            clearToday: clearToday
        )
    }

    static func makeHistory(
        rows: [ModelInferenceSampleRow],
        recordingStartedAt: Date,
        dayStart: Date,
        calendar: Calendar,
        clearToday: Bool = false
    ) -> ModelInferencePerformanceHistory? {
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart)
            ?? dayStart.addingTimeInterval(24 * 60 * 60)
        // Reference pool spans 29 calendar days [-28d, +1d) so excluding today still yields a full 28-day prior baseline.
        let referenceStart = calendar.date(byAdding: .day, value: -28, to: dayStart) ?? dayStart

        let validReferenceRows = rows.filter {
            $0.completedAt >= referenceStart
                && $0.completedAt < dayEnd
                && $0.durationSeconds >= modelInferenceMinimumCallDurationSeconds
                && $0.outputTokens > 0
        }
        guard !validReferenceRows.isEmpty else { return nil }

        let dayHourLookup = CalendarDayHourLookup(windowStart: referenceStart, windowEnd: dayEnd, calendar: calendar)
        var refRowsByCombo: [String: [ModelInferenceSampleRow]] = [:]
        var todayRowsByCombo: [String: [ModelInferenceSampleRow]] = [:]
        for row in validReferenceRows {
            let comboID = modelInferencePerformanceID(model: row.model, effort: row.effort)
            refRowsByCombo[comboID, default: []].append(row)
            if !clearToday && row.completedAt >= dayStart && row.completedAt < dayEnd {
                todayRowsByCombo[comboID, default: []].append(row)
            }
        }

        var poolCache: [String: ComboReferencePool] = [:]
        func referencePool(for comboID: String, fallback: [ModelInferenceSampleRow]) -> ComboReferencePool {
            if let existing = poolCache[comboID] { return existing }
            let pool = ComboReferencePool(rows: refRowsByCombo[comboID] ?? fallback, dayHourLookup: dayHourLookup)
            poolCache[comboID] = pool
            return pool
        }

        func performance(for period: ModelInferencePeriod) -> ModelInferencePerformance? {
            if clearToday && period == .today { return nil }
            let windowStart = calendar.date(
                byAdding: .day,
                value: 1 - period.dayCount,
                to: dayStart
            ) ?? dayStart
            let recordingDayStart = calendar.startOfDay(for: recordingStartedAt)
            let coverageStart = max(windowStart, recordingDayStart)
            let elapsedDays = calendar.dateComponents(
                [.day],
                from: coverageStart,
                to: dayStart
            ).day ?? 0
            let coverageDayCount = min(max(elapsedDays + 1, 1), period.dayCount)
            return make(
                rows: validReferenceRows,
                period: period,
                windowStart: windowStart,
                windowEnd: dayEnd,
                dayStart: dayStart,
                coverageDayCount: coverageDayCount,
                calendar: calendar,
                dayHourLookup: dayHourLookup,
                poolLookup: referencePool,
                todayRowsByCombo: todayRowsByCombo
            )
        }

        let history = ModelInferencePerformanceHistory(
            recordingStartedAt: recordingStartedAt,
            today: performance(for: .today),
            sevenDays: performance(for: .sevenDays),
            twentyEightDays: performance(for: .twentyEightDays)
        )
        guard history.today != nil || history.sevenDays != nil || history.twentyEightDays != nil else {
            return nil
        }
        return history
    }

    static func make(
        samples: [ModelInferenceSample],
        dayStart: Date,
        dayEnd: Date
    ) -> ModelInferencePerformance? {
        make(
            samples: samples,
            period: .today,
            windowStart: dayStart,
            windowEnd: dayEnd,
            coverageDayCount: 1
        )
    }

    static func make(
        samples: [ModelInferenceSample],
        period: ModelInferencePeriod,
        windowStart: Date,
        windowEnd: Date,
        coverageDayCount: Int,
        calendar: Calendar = .autoupdatingCurrent
    ) -> ModelInferencePerformance? {
        let rows = samples.map {
            ModelInferenceSampleRow(
                completedAt: $0.completedAt,
                durationSeconds: $0.durationSeconds,
                outputTokens: $0.outputTokens,
                reasoningOutputTokens: $0.reasoningOutputTokens,
                inputTokens: $0.inputTokens,
                cachedInputTokens: $0.cachedInputTokens,
                model: $0.model,
                effort: $0.effort,
                sourceID: nil
            )
        }
        let filtered = rows.filter {
            $0.completedAt >= windowStart
                && $0.completedAt < windowEnd
                && $0.durationSeconds >= modelInferenceMinimumCallDurationSeconds
                && $0.outputTokens > 0
        }
        guard !filtered.isEmpty else { return nil }
        let dayHourLookup = CalendarDayHourLookup(windowStart: windowStart, windowEnd: windowEnd, calendar: calendar)
        let groupedRef = Dictionary(grouping: filtered) { modelInferencePerformanceID(model: $0.model, effort: $0.effort) }
        var poolCache: [String: ComboReferencePool] = [:]
        let dayStart = calendar.startOfDay(for: windowEnd.addingTimeInterval(-1))
        let todayRowsByCombo = period == .today ? groupedRef : [:]
        return make(
            rows: filtered,
            period: period,
            windowStart: windowStart,
            windowEnd: windowEnd,
            dayStart: dayStart,
            coverageDayCount: coverageDayCount,
            calendar: calendar,
            dayHourLookup: dayHourLookup,
            poolLookup: { comboID, fallback in
                if let cached = poolCache[comboID] { return cached }
                let pool = ComboReferencePool(rows: groupedRef[comboID] ?? fallback, dayHourLookup: dayHourLookup)
                poolCache[comboID] = pool
                return pool
            },
            todayRowsByCombo: todayRowsByCombo
        )
    }

    private static func make(
        rows: [ModelInferenceSampleRow],
        period: ModelInferencePeriod,
        windowStart: Date,
        windowEnd: Date,
        dayStart: Date,
        coverageDayCount: Int,
        calendar: Calendar,
        dayHourLookup: CalendarDayHourLookup,
        poolLookup: (String, [ModelInferenceSampleRow]) -> ComboReferencePool,
        todayRowsByCombo: [String: [ModelInferenceSampleRow]]
    ) -> ModelInferencePerformance? {
        let selectedSamples = rows.filter {
            $0.completedAt >= windowStart
                && $0.completedAt < windowEnd
                && $0.durationSeconds >= modelInferenceMinimumCallDurationSeconds
                && $0.outputTokens > 0
        }
        guard !selectedSamples.isEmpty else { return nil }

        let grouped = Dictionary(grouping: selectedSamples) { sample in
            modelInferencePerformanceID(model: sample.model, effort: sample.effort)
        }

        let groups = grouped.compactMap { id, values -> ModelInferencePerformanceGroup? in
            guard let first = values.first else { return nil }
            let durations = values.map(\.durationSeconds).sorted()
            let totalDuration = durations.reduce(0, +)
            let outputTokens = values.reduce(Int64(0)) { $0 + $1.outputTokens }
            let clampedReasoning = values.map { min(max($0.reasoningOutputTokens, 0), $0.outputTokens) }
            let reasoningTokens = clampedReasoning.reduce(Int64(0), +)
            guard totalDuration > 0, outputTokens > 0 else { return nil }

            let reasoningCallCount = clampedReasoning.reduce(0) { $0 + ($1 > 0 ? 1 : 0) }
            let sortedReasoning = clampedReasoning.map(Double.init).sorted()
            let sortedVisible = zip(values, clampedReasoning)
                .map { Double(max($0.0.outputTokens - $0.1, 0)) }
                .sorted()

            return ModelInferencePerformanceGroup(
                id: id,
                model: first.model,
                effort: first.effort,
                callCount: values.count,
                averageDailyCallCount: Double(values.count) / Double(max(coverageDayCount, 1)),
                averageDurationSeconds: totalDuration / Double(values.count),
                p50DurationSeconds: percentile(durations, fraction: 0.5),
                p90DurationSeconds: percentile(durations, fraction: 0.9),
                effectiveOutputTokensPerSecond: Double(outputTokens) / totalDuration,
                outputTokens: outputTokens,
                reasoningOutputTokens: reasoningTokens,
                reasoningCallCount: reasoningCallCount,
                p50ReasoningTokens: percentile(sortedReasoning, fraction: 0.5),
                p90ReasoningTokens: percentile(sortedReasoning, fraction: 0.9),
                p50VisibleOutputTokens: percentile(sortedVisible, fraction: 0.5),
                p90VisibleOutputTokens: percentile(sortedVisible, fraction: 0.9)
            )
        }
        .sorted { lhs, rhs in
            if lhs.callCount != rhs.callCount { return lhs.callCount > rhs.callCount }
            return lhs.id < rhs.id
        }

        guard !groups.isEmpty else { return nil }

        let topDriftGroups = Array(groups.prefix(modelInferenceMaximumDriftComboCount))
        let comboDrifts = topDriftGroups.compactMap { group -> ModelInferenceComboDrift? in
            guard let values = grouped[group.id], !values.isEmpty else { return nil }
            let pool = poolLookup(group.id, values)
            let todayValues = todayRowsByCombo[group.id] ?? []
            return makeComboDrift(
                group: group,
                values: values,
                todayValues: todayValues,
                dayStart: dayStart,
                referencePool: pool,
                calendar: calendar,
                dayHourLookup: dayHourLookup
            )
        }

        var contextScopes: [ModelInferenceContextScopeSummary] = []
        if let allScope = makeContextScopeSummary(id: "all", model: nil, effort: nil, rows: selectedSamples) {
            contextScopes.append(allScope)
        }
        for group in groups.prefix(modelInferenceMaximumContextComboCount) {
            if let values = grouped[group.id],
               let comboScope = makeContextScopeSummary(
                   id: group.id,
                   model: group.model,
                   effort: group.effort,
                   rows: values
               ) {
                contextScopes.append(comboScope)
            }
        }

        return ModelInferencePerformance(
            period: period,
            coverageDayCount: max(coverageDayCount, 1),
            groups: groups,
            totalCallCount: groups.reduce(0) { $0 + $1.callCount },
            usWorkdayStartHour: usWorkdayStartHour(for: calendar),
            comboDrifts: comboDrifts.isEmpty ? nil : comboDrifts,
            contextScopes: contextScopes.isEmpty ? nil : contextScopes
        )
    }

    private static func distinctSessionCount(in rows: [ModelInferenceSampleRow]) -> Int? {
        guard !rows.isEmpty else { return nil }
        var seen = Set<String>()
        for row in rows {
            guard let raw = row.sourceID, !raw.isEmpty else {
                return nil
            }
            // Fast path: avoid CharacterSet trimming allocation when endpoints are printable non-space ASCII (e.g. "pk:123").
            let utf8 = raw.utf8
            if let first = utf8.first, let last = utf8.last,
               first > 0x20 && first < 0x7F && last > 0x20 && last < 0x7F {
                seen.insert(raw)
            } else {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }
                seen.insert(trimmed)
            }
        }
        return seen.count
    }

    private static func makeTimeBucket(
        id: String,
        label: String,
        hourOfDay: Int?,
        values: [ModelInferenceSampleRow],
        reference: ReferenceBaselineSnapshot?,
        comboSupportsDegradationCheck: Bool,
        healthyShareVolatility: Double?
    ) -> ModelInferenceTimeBucket? {
        guard !values.isEmpty else { return nil }
        let durations = values.map(\.durationSeconds).sorted()
        let totalDur = durations.reduce(0, +)
        let totalOut = values.reduce(Int64(0)) { $0 + $1.outputTokens }
        guard totalDur > 0, totalOut > 0 else { return nil }
        let clampedReas = values.map { min(max($0.reasoningOutputTokens, 0), $0.outputTokens) }
        let totalReas = clampedReas.reduce(Int64(0), +)
        let triggered = clampedReas.reduce(0) { $0 + ($1 > 0 ? 1 : 0) }
        let throughput = Double(totalOut) / totalDur
        let share = Double(totalReas) / Double(totalOut)
        let avgReas = Double(totalReas) / Double(values.count)
        let p50Reas = percentile(clampedReas.map(Double.init).sorted(), fraction: 0.5)
        let trigRate = Double(triggered) / Double(values.count)
        let sessionCount = distinctSessionCount(in: values)

        let riskScore: Int?
        let riskLevel: ModelInferenceDegradationLevel
        let expectedShare: Double?
        let cappedFlag: Bool?

        if !comboSupportsDegradationCheck {
            riskScore = nil
            riskLevel = .notApplicable
            expectedShare = nil
            cappedFlag = nil
        } else if let reference {
            let expected = reference.expectedBaseline(for: values)
            let risk = computeDegradationRisk(
                sampleCount: values.count,
                reasoningShare: share,
                p50ReasoningTokens: p50Reas,
                triggerRate: trigRate,
                throughput: throughput,
                baselineReasoningShare: expected.reasoningShare,
                baselineP50ReasoningTokens: expected.p50ReasoningTokens,
                baselineTriggerRate: expected.triggerRate,
                baselineThroughput: expected.throughput,
                healthyShareVolatility: healthyShareVolatility,
                distinctSessionCount: sessionCount
            )
            riskScore = risk.score
            riskLevel = risk.level
            expectedShare = expected.usedContextDeconfounding ? expected.reasoningShare : nil
            cappedFlag = risk.isSingleSessionCapped ? true : nil
        } else {
            riskScore = nil
            riskLevel = .insufficientData
            expectedShare = nil
            cappedFlag = nil
        }

        return ModelInferenceTimeBucket(
            id: id,
            label: label,
            hourOfDay: hourOfDay,
            callCount: values.count,
            p50DurationSeconds: percentile(durations, fraction: 0.5),
            p90DurationSeconds: percentile(durations, fraction: 0.9),
            effectiveOutputTokensPerSecond: throughput,
            reasoningTokenShare: share,
            averageReasoningTokensPerCall: avgReas,
            p50ReasoningTokens: p50Reas,
            reasoningTriggerRate: trigRate,
            degradationRiskScore: riskScore,
            degradationLevel: riskLevel,
            expectedReasoningShare: expectedShare,
            distinctSessionCount: sessionCount,
            isSingleSessionCapped: cappedFlag
        )
    }

    private static func makeHourlyBuckets(
        from values: [ModelInferenceSampleRow],
        referencePool: ComboReferencePool,
        comboSupportsDegradationCheck: Bool,
        fixedDayReference: ReferenceBaselineSnapshot?,
        healthyShareVolatility: Double?,
        dayHourLookup: CalendarDayHourLookup
    ) -> [ModelInferenceTimeBucket] {
        var byHour = [[ModelInferenceSampleRow]](repeating: [], count: 24)
        for row in values {
            byHour[dayHourLookup.hour(for: row.completedAt)].append(row)
        }
        var out: [ModelInferenceTimeBucket] = []
        out.reserveCapacity(24)
        for hour in 0..<24 {
            let list = byHour[hour]
            guard !list.isEmpty else { continue }
            let hourText = String(format: "%02dh", hour)
            // Intraday uses prior-day reference when available; falls back to excluding this hour on day 1.
            let ref = fixedDayReference ?? referencePool.snapshot(excludingHour: hour)
            if let bucket = makeTimeBucket(
                id: String(format: "%02d", hour),
                label: hourText,
                hourOfDay: hour,
                values: list,
                reference: ref,
                comboSupportsDegradationCheck: comboSupportsDegradationCheck,
                healthyShareVolatility: healthyShareVolatility
            ) {
                out.append(bucket)
            }
        }
        return out
    }

    private static func makeDailyBuckets(
        from values: [ModelInferenceSampleRow],
        referencePool: ComboReferencePool,
        comboSupportsDegradationCheck: Bool,
        calendar: Calendar,
        dayHourLookup: CalendarDayHourLookup
    ) -> [ModelInferenceTimeBucket] {
        var byDay: [Date: [ModelInferenceSampleRow]] = [:]
        for row in values {
            byDay[dayHourLookup.dayStart(for: row.completedAt), default: []].append(row)
        }
        return byDay.keys.sorted().compactMap { dayStart in
            guard let list = byDay[dayStart] else { return nil }
            let comps = calendar.dateComponents([.year, .month, .day], from: dayStart)
            let y = comps.year ?? 0
            let m = comps.month ?? 0
            let d = comps.day ?? 0
            let ref = referencePool.snapshot(excludingDay: dayStart)
            let vol = ref.flatMap { referencePool.healthyShareVolatility(excludingDay: dayStart, using: $0) }
            return makeTimeBucket(
                id: String(format: "%04d-%02d-%02d", y, m, d),
                label: String(format: "%02d-%02d", m, d),
                hourOfDay: nil,
                values: list,
                reference: ref,
                comboSupportsDegradationCheck: comboSupportsDegradationCheck,
                healthyShareVolatility: vol
            )
        }
    }

    private static func makeComboDrift(
        group: ModelInferencePerformanceGroup,
        values: [ModelInferenceSampleRow],
        todayValues: [ModelInferenceSampleRow],
        dayStart: Date,
        referencePool: ComboReferencePool,
        calendar: Calendar,
        dayHourLookup: CalendarDayHourLookup
    ) -> ModelInferenceComboDrift {
        let todayDay = dayHourLookup.dayStart(for: dayStart)
        let priorTodayRef = referencePool.snapshot(excludingDay: todayDay)
        let fullRef = referencePool.fullSnapshot
        let displayRef = priorTodayRef ?? fullRef
        let comboSupportsCheck = displayRef?.supportsDegradationCheck ?? false
        let todayVolatility = priorTodayRef.flatMap {
            referencePool.healthyShareVolatility(excludingDay: todayDay, using: $0)
        }
        let hourlyVolatility = todayVolatility ?? referencePool.fullVolatility()

        let hourly = makeHourlyBuckets(
            from: values,
            referencePool: referencePool,
            comboSupportsDegradationCheck: comboSupportsCheck,
            fixedDayReference: nil,
            healthyShareVolatility: hourlyVolatility,
            dayHourLookup: dayHourLookup
        )
        let daily = makeDailyBuckets(
            from: values,
            referencePool: referencePool,
            comboSupportsDegradationCheck: comboSupportsCheck,
            calendar: calendar,
            dayHourLookup: dayHourLookup
        )
        let intraday = makeHourlyBuckets(
            from: todayValues,
            referencePool: referencePool,
            comboSupportsDegradationCheck: comboSupportsCheck,
            fixedDayReference: priorTodayRef,
            healthyShareVolatility: todayVolatility,
            dayHourLookup: dayHourLookup
        )

        let reliableHours = hourly.filter { $0.callCount >= modelInferenceMinimumDiagnosticSampleCount }
        let fastest = reliableHours.max { $0.effectiveOutputTokensPerSecond < $1.effectiveOutputTokensPerSecond }
        let slowest = reliableHours.min { $0.effectiveOutputTokensPerSecond < $1.effectiveOutputTokensPerSecond }
        let riskyHours = reliableHours
            .filter { ($0.degradationRiskScore ?? 0) >= 25 }
            .compactMap(\.hourOfDay)
            .sorted()

        let currentBucket: ModelInferenceTimeBucket?
        if todayValues.count >= modelInferenceMinimumDiagnosticSampleCount {
            currentBucket = makeTimeBucket(
                id: "current-today",
                label: "today",
                hourOfDay: nil,
                values: todayValues,
                reference: priorTodayRef,
                comboSupportsDegradationCheck: comboSupportsCheck,
                healthyShareVolatility: todayVolatility
            )
        } else {
            currentBucket = daily.last(where: {
                $0.callCount >= modelInferenceMinimumDiagnosticSampleCount && $0.degradationLevel != .insufficientData
            })
                ?? daily.last(where: { $0.callCount >= modelInferenceMinimumDiagnosticSampleCount })
                ?? daily.last
        }

        let currentLevel: ModelInferenceDegradationLevel
        let currentRiskScore: Int?
        if !comboSupportsCheck {
            currentLevel = .notApplicable
            currentRiskScore = nil
        } else if let currentBucket {
            currentLevel = currentBucket.degradationLevel
            currentRiskScore = currentBucket.degradationRiskScore
        } else {
            currentLevel = .insufficientData
            currentRiskScore = nil
        }

        let baseThroughput = displayRef?.global.throughput ?? 0
        let baseShare = displayRef?.global.reasoningShare ?? 0
        let baseP50 = displayRef?.global.p50ReasoningTokens ?? 0
        let baseTrig = displayRef?.global.triggerRate ?? 0

        let shareDelta: Double?
        if let currentShare = currentBucket?.reasoningTokenShare, baseShare > 0.001 {
            shareDelta = (currentShare - baseShare) / baseShare
        } else {
            shareDelta = nil
        }
        let throughputDelta: Double?
        if let currentTps = currentBucket?.effectiveOutputTokensPerSecond, baseThroughput > 0 {
            throughputDelta = (currentTps - baseThroughput) / baseThroughput
        } else {
            throughputDelta = nil
        }

        return ModelInferenceComboDrift(
            id: group.id,
            model: group.model,
            effort: group.effort,
            totalCallCount: group.callCount,
            baselineThroughput: baseThroughput,
            baselineReasoningShare: baseShare,
            baselineP50ReasoningTokens: baseP50,
            baselineTriggerRate: baseTrig,
            currentLevel: currentLevel,
            currentRiskScore: currentRiskScore,
            currentReasoningShare: currentBucket?.reasoningTokenShare,
            currentThroughput: currentBucket?.effectiveOutputTokensPerSecond,
            currentShareDeltaPercent: shareDelta,
            currentThroughputDeltaPercent: throughputDelta,
            fastestHourOfDay: fastest?.hourOfDay,
            fastestHourThroughput: fastest?.effectiveOutputTokensPerSecond,
            slowestHourOfDay: slowest?.hourOfDay,
            slowestHourThroughput: slowest?.effectiveOutputTokensPerSecond,
            riskyHoursOfDay: riskyHours,
            hourlyBuckets: hourly,
            dailyBuckets: daily,
            intradayHourlyBuckets: intraday,
            currentExpectedReasoningShare: currentBucket?.expectedReasoningShare,
            currentDistinctSessionCount: currentBucket?.distinctSessionCount,
            currentIsSingleSessionCapped: currentBucket?.isSingleSessionCapped,
            baselineVolatilityCV: hourlyVolatility
        )
    }

    private static func makeContextScopeSummary(
        id: String,
        model: String?,
        effort: String?,
        rows: [ModelInferenceSampleRow]
    ) -> ModelInferenceContextScopeSummary? {
        struct ContextAccum {
            var durations: [Double] = []
            var totalDur: Double = 0
            var totalOut: Int64 = 0
            var totalInp: Int64 = 0
            var totalCached: Int64 = 0
        }
        struct CacheTierAccum {
            var durations: [Double] = []
            var totalDur: Double = 0
            var totalOut: Int64 = 0
            var totalUncached: Int64 = 0
        }

        var ctxAccums = [ContextAccum](repeating: ContextAccum(), count: 5)
        var tierAccums = [CacheTierAccum](repeating: CacheTierAccum(), count: 3)
        var withInputCount = 0
        var eligibleCacheCount = 0

        for row in rows {
            let input = row.inputTokens
            guard input > 0, let b = ReferenceBaselineSnapshot.contextBucketIndex(for: input) else { continue }
            withInputCount += 1
            let dur = row.durationSeconds
            let clampedCached = min(row.cachedInputTokens, input)
            ctxAccums[b].durations.append(dur)
            ctxAccums[b].totalDur += dur
            ctxAccums[b].totalOut += row.outputTokens
            ctxAccums[b].totalInp += input
            ctxAccums[b].totalCached += clampedCached

            if input >= modelInferenceCacheImpactMinimumInputTokens {
                eligibleCacheCount += 1
                let hitRate = Double(clampedCached) / Double(input)
                let tierIdx: Int
                if hitRate >= 0.80 { tierIdx = 0 }
                else if hitRate >= 0.20 { tierIdx = 1 }
                else { tierIdx = 2 }
                tierAccums[tierIdx].durations.append(dur)
                tierAccums[tierIdx].totalDur += dur
                tierAccums[tierIdx].totalOut += row.outputTokens
                tierAccums[tierIdx].totalUncached += max(input - row.cachedInputTokens, 0)
            }
        }
        guard withInputCount > 0 else { return nil }

        var buckets: [ModelInferenceContextBucket] = []
        buckets.reserveCapacity(5)
        for (idx, spec) in contextBucketSpecs.enumerated() {
            var acc = ctxAccums[idx]
            guard !acc.durations.isEmpty, acc.totalDur > 0, acc.totalInp > 0 else { continue }
            acc.durations.sort()
            buckets.append(ModelInferenceContextBucket(
                id: spec.id,
                label: spec.label,
                callCount: acc.durations.count,
                p50DurationSeconds: percentile(acc.durations, fraction: 0.5),
                p90DurationSeconds: percentile(acc.durations, fraction: 0.9),
                effectiveOutputTokensPerSecond: Double(acc.totalOut) / acc.totalDur,
                averageCacheHitRate: Double(acc.totalCached) / Double(acc.totalInp),
                averageInputTokens: Double(acc.totalInp) / Double(acc.durations.count)
            ))
        }
        guard !buckets.isEmpty else { return nil }

        var tiers: [ModelInferenceCacheImpactTier] = []
        tiers.reserveCapacity(3)
        var highP50: Double?
        var missP50: Double?
        var missUncached: Double?

        for kind in ModelInferenceCacheTierKind.allCases {
            let tierIdx: Int
            switch kind {
            case .high: tierIdx = 0
            case .partial: tierIdx = 1
            case .miss: tierIdx = 2
            }
            var acc = tierAccums[tierIdx]
            guard !acc.durations.isEmpty, acc.totalDur > 0 else { continue }
            acc.durations.sort()
            let count = acc.durations.count
            let p50 = percentile(acc.durations, fraction: 0.5)
            let avgUncached = Double(acc.totalUncached) / Double(count)
            if kind == .high && count >= 3 { highP50 = p50 }
            if kind == .miss && count >= 3 {
                missP50 = p50
                missUncached = avgUncached
            }
            tiers.append(ModelInferenceCacheImpactTier(
                kind: kind,
                callCount: count,
                p50DurationSeconds: p50,
                p90DurationSeconds: percentile(acc.durations, fraction: 0.9),
                effectiveOutputTokensPerSecond: Double(acc.totalOut) / acc.totalDur,
                averageUncachedInputTokens: avgUncached
            ))
        }

        let slowdown: Double?
        if let highP50, highP50 > 0, let missP50 {
            slowdown = missP50 / highP50
        } else {
            slowdown = nil
        }

        return ModelInferenceContextScopeSummary(
            id: id,
            model: model,
            effort: effort,
            totalSampleCount: withInputCount,
            buckets: buckets,
            cacheImpactSampleCount: eligibleCacheCount,
            cacheImpactTiers: tiers,
            cacheMissSlowdownMultiplier: slowdown,
            cacheMissAverageUncachedTokens: missUncached
        )
    }

    static func percentile(_ sortedValues: [Double], fraction: Double) -> Double {
        guard let first = sortedValues.first else { return 0 }
        guard sortedValues.count > 1 else { return first }
        let clamped = min(max(fraction, 0), 1)
        let position = Double(sortedValues.count - 1) * clamped
        let lowerIndex = Int(floor(position))
        let upperIndex = Int(ceil(position))
        guard lowerIndex != upperIndex else { return sortedValues[lowerIndex] }
        let progress = position - Double(lowerIndex)
        return sortedValues[lowerIndex]
            + (sortedValues[upperIndex] - sortedValues[lowerIndex]) * progress
    }
}

func modelInferencePerformanceID(model: String, effort: String) -> String {
    "\(model.lowercased())::\(effort.lowercased())"
}

enum ModelInferencePerformanceSelfTest {
    static func run() -> Bool {
        var failures: [String] = []

        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            if !condition() { failures.append(message) }
        }

        func nearlyEqual(_ lhs: Double, _ rhs: Double, tolerance: Double = 0.000_1) -> Bool {
            abs(lhs - rhs) <= tolerance
        }

        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let usage = CodexTokenCounterSample(
            inputTokens: 100,
            cachedInputTokens: 50,
            outputTokens: 40,
            reasoningOutputTokens: 10,
            totalTokens: 140
        )
        let identity = CodexTokenEventIdentity(cumulative: nil, lastUsage: usage)

        var tracker = ModelInferenceCallTracker()
        tracker.applyTurnContext(model: "gpt-test", effort: "High", at: base)
        tracker.applyInputBoundary(at: base.addingTimeInterval(1))
        tracker.observeModelOutput()
        let first = tracker.consumeTokenEvent(
            at: base.addingTimeInterval(5),
            lastUsage: usage,
            eventIdentity: identity
        )
        expect(nearlyEqual(first?.durationSeconds ?? 0, 4), "turn input should define the first call boundary")
        expect(first?.effort == "high", "effort should be normalized")

        tracker.applyInputBoundary(at: base.addingTimeInterval(20))
        tracker.observeModelOutput()
        let afterTool = tracker.consumeTokenEvent(
            at: base.addingTimeInterval(22),
            lastUsage: usage,
            eventIdentity: identity
        )
        expect(nearlyEqual(afterTool?.durationSeconds ?? 0, 2), "tool output should exclude tool execution time")

        tracker.applyTurnContext(model: "gpt-test", effort: nil, at: base.addingTimeInterval(30))
        tracker.observeModelOutput()
        let missingEffort = tracker.consumeTokenEvent(
            at: base.addingTimeInterval(31),
            lastUsage: usage,
            eventIdentity: identity
        )
        expect(missingEffort == nil, "missing effort must clear previous attribution")

        tracker.applyTurnContext(model: "gpt-test", effort: "high", at: base.addingTimeInterval(35))
        tracker.observeModelOutput()
        let timestampNoise = tracker.consumeTokenEvent(
            at: base.addingTimeInterval(35.01),
            lastUsage: usage,
            eventIdentity: identity
        )
        expect(timestampNoise == nil, "sub-100ms timestamp noise must not become a complete model call")

        tracker.applyTurnContext(model: "gpt-test", effort: "high", at: base.addingTimeInterval(40))
        let baselineSnapshot = tracker.consumeTokenEvent(
            at: base.addingTimeInterval(40.001),
            lastUsage: usage,
            eventIdentity: identity
        )
        expect(baselineSnapshot == nil, "token snapshots without new model output must not become calls")

        let durations = [2.0, 4.0, 8.0]
        let samples = durations.enumerated().map { index, duration in
            ModelInferenceSample(
                completedAt: base.addingTimeInterval(Double(index + 1) * 60),
                durationSeconds: duration,
                outputTokens: Int64([20, 40, 80][index]),
                reasoningOutputTokens: Int64([5, 10, 20][index]),
                model: "gpt-test",
                effort: "high",
                eventIdentity: identity
            )
        }
        let performance = ModelInferencePerformanceBuilder.make(
            samples: samples,
            dayStart: base,
            dayEnd: base.addingTimeInterval(24 * 60 * 60)
        )
        let group = performance?.groups.first
        expect(group?.callCount == 3, "samples should aggregate by model and effort")
        expect(nearlyEqual(group?.averageDailyCallCount ?? 0, 3), "today should use the observed daily call count")
        expect(nearlyEqual(group?.averageDurationSeconds ?? 0, 14.0 / 3.0), "average duration")
        expect(nearlyEqual(group?.p50DurationSeconds ?? 0, 4), "p50 duration")
        expect(nearlyEqual(group?.p90DurationSeconds ?? 0, 7.2), "interpolated p90 duration")
        expect(nearlyEqual(group?.effectiveOutputTokensPerSecond ?? 0, 10), "effective throughput must use total output over total duration")
        expect(nearlyEqual(group?.visibleOutputTokensPerSecond ?? 0, 7.5), "visible throughput must exclude reasoning tokens")
        expect(group?.reasoningCallCount == 3, "reasoning call count should count calls with positive reasoning tokens")
        expect(nearlyEqual(group?.reasoningTriggerRate ?? 0, 1), "reasoning trigger rate should match reasoningCallCount / callCount")
        expect(nearlyEqual(group?.p50ReasoningTokens ?? 0, 10), "p50 reasoning tokens")
        expect(nearlyEqual(group?.p90ReasoningTokens ?? 0, 18), "p90 reasoning tokens")
        expect(nearlyEqual(group?.p50VisibleOutputTokens ?? 0, 30), "p50 visible output tokens")
        expect(nearlyEqual(group?.p90VisibleOutputTokens ?? 0, 54), "p90 visible output tokens")

        // Verify token_usage_record primary anchor + delayed token_count dedupe across tool call boundaries.
        let toolUsage1 = CodexTokenCounterSample(
            inputTokens: 1_000, cachedInputTokens: 800, outputTokens: 120, reasoningOutputTokens: 40, totalTokens: 1_120
        )
        let toolUsage2 = CodexTokenCounterSample(
            inputTokens: 1_200, cachedInputTokens: 1_000, outputTokens: 200, reasoningOutputTokens: 0, totalTokens: 1_400
        )
        let toolID1 = CodexTokenEventIdentity(cumulative: nil, lastUsage: toolUsage1)
        let toolID2 = CodexTokenEventIdentity(cumulative: nil, lastUsage: toolUsage2)
        var modernTracker = ModelInferenceCallTracker()
        modernTracker.applyTurnContext(model: "gpt-6.3-astra", effort: "ultra", at: base)
        modernTracker.observeModelOutput()
        let turSample1 = modernTracker.consumeTokenEvent(
            at: base.addingTimeInterval(3.5),
            lastUsage: toolUsage1,
            modelOverride: "gpt-6.3-astra",
            source: .tokenUsageRecord,
            eventIdentity: toolID1
        )
        expect(nearlyEqual(turSample1?.durationSeconds ?? 0, 3.5), "token_usage_record should anchor call completion before tool execution")
        modernTracker.applyInputBoundary(at: base.addingTimeInterval(8.0))
        let delayedDuplicateTC = modernTracker.consumeTokenEvent(
            at: base.addingTimeInterval(8.002),
            lastUsage: toolUsage1,
            source: .tokenCount,
            eventIdentity: toolID1
        )
        expect(delayedDuplicateTC == nil, "delayed token_count matching prior token_usage_record must not double-count")
        modernTracker.observeModelOutput()
        let turSample2 = modernTracker.consumeTokenEvent(
            at: base.addingTimeInterval(10.5),
            lastUsage: toolUsage2,
            modelOverride: "gpt-6.3-astra",
            source: .tokenUsageRecord,
            eventIdentity: toolID2
        )
        expect(nearlyEqual(turSample2?.durationSeconds ?? 0, 2.5), "post-tool call duration must exclude tool execution time")
        let trailingTC = modernTracker.consumeTokenEvent(
            at: base.addingTimeInterval(10.502),
            lastUsage: toolUsage2,
            source: .tokenCount,
            eventIdentity: toolID2
        )
        expect(trailingTC == nil, "final-reply token_count following token_usage_record must not double-count")

        // Verify reasoningDisplayGroups ordering (by model call total DESC, then canonical effort intensity ASC).
        let orderingSamples: [ModelInferenceSample] = [
            ModelInferenceSample(completedAt: base.addingTimeInterval(60), durationSeconds: 2, outputTokens: 100, reasoningOutputTokens: 80, model: "gpt-6.2-astra", effort: "max", eventIdentity: identity),
            ModelInferenceSample(completedAt: base.addingTimeInterval(120), durationSeconds: 2, outputTokens: 100, reasoningOutputTokens: 0, model: "gpt-6.2-astra", effort: "low", eventIdentity: identity),
            ModelInferenceSample(completedAt: base.addingTimeInterval(180), durationSeconds: 2, outputTokens: 100, reasoningOutputTokens: 20, model: "gpt-6.2-astra", effort: "xhigh", eventIdentity: identity),
            ModelInferenceSample(completedAt: base.addingTimeInterval(240), durationSeconds: 2, outputTokens: 100, reasoningOutputTokens: 50, model: "gpt-6.2-astra", effort: "ultra", eventIdentity: identity),
            ModelInferenceSample(completedAt: base.addingTimeInterval(300), durationSeconds: 2, outputTokens: 100, reasoningOutputTokens: 10, model: "gpt-6.3-astra", effort: "medium", eventIdentity: identity)
        ]
        if let orderedPerf = ModelInferencePerformanceBuilder.make(
            samples: orderingSamples,
            dayStart: base,
            dayEnd: base.addingTimeInterval(24 * 60 * 60)
        ) {
            let orderedIDs = orderedPerf.reasoningDisplayGroups().map(\.id)
            expect(
                orderedIDs == [
                    "gpt-6.2-astra::low",
                    "gpt-6.2-astra::xhigh",
                    "gpt-6.2-astra::max",
                    "gpt-6.2-astra::ultra",
                    "gpt-6.3-astra::medium"
                ],
                "reasoningDisplayGroups must group by model call count DESC and order efforts by canonical intensity"
            )
            expect(nearlyEqual(orderedPerf.overallReasoningTokenShare, 160.0 / 500.0), "overall reasoning share should weight by tokens")
            expect(nearlyEqual(orderedPerf.overallReasoningTriggerRate ?? 0, 0.8), "overall trigger rate should reflect calls with reasoning > 0")
            expect(formattedModelInferenceEffort("xhigh") == "XHigh", "xhigh effort label should format cleanly")
        } else {
            failures.append("ordering performance build returned nil")
        }

        // Verify legacy persisted JSON without new optional fields decodes cleanly without forging 0 trigger rate.
        let legacyGroupJSON = """
        {"id":"gpt-legacy::high","model":"gpt-legacy","effort":"high","callCount":4,"averageDailyCallCount":4,"averageDurationSeconds":2,"p50DurationSeconds":2,"p90DurationSeconds":3,"effectiveOutputTokensPerSecond":25,"outputTokens":200,"reasoningOutputTokens":50}
        """
        if let decodedLegacy = try? JSONDecoder().decode(ModelInferencePerformanceGroup.self, from: Data(legacyGroupJSON.utf8)) {
            expect(decodedLegacy.reasoningCallCount == nil && decodedLegacy.reasoningTriggerRate == nil, "legacy decoded group must keep reasoning trigger rate unavailable instead of 0")
            expect(decodedLegacy.p50ReasoningTokens == nil && decodedLegacy.p90ReasoningTokens == nil, "legacy decoded group must keep per-call reasoning percentiles nil")
            expect(nearlyEqual(decodedLegacy.reasoningTokenShare, 0.25), "legacy decoded group should still compute reasoningTokenShare")
        } else {
            failures.append("failed to decode legacy ModelInferencePerformanceGroup JSON")
        }

        // Verify end-to-end UsageStreamParser.readCodex & CodexUsageReader.historyIndexOracle parity for token_usage_record.
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("codexu-tur-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        if (try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)) != nil {
            let rolloutURL = tmpDir.appendingPathComponent("rollout.jsonl")
            let lines = [
                #"{"timestamp":"2026-12-20T12:10:46.458Z","type":"turn_context","payload":{"model":"gpt-6.3-astra","effort":"ultra"}}"#,
                #"{"timestamp":"2026-12-20T12:10:49.818Z","type":"response_item","payload":{"type":"reasoning"}}"#,
                #"{"timestamp":"2026-12-20T12:10:52.899Z","type":"response_item","payload":{"type":"custom_tool_call","name":"exec_command"}}"#,
                #"{"timestamp":"2026-12-20T12:10:53.123Z","type":"token_usage_record","payload":{"model":"gpt-6.3-astra","usage":{"input_tokens":23779,"cached_input_tokens":22526,"cache_write_input_tokens":0,"output_tokens":205,"reasoning_output_tokens":47,"total_tokens":23984},"thread_token_usage":{"input_tokens":23779,"cached_input_tokens":22526,"cache_write_input_tokens":0,"output_tokens":205,"reasoning_output_tokens":47,"total_tokens":23984}}}"#,
                #"{"timestamp":"2026-12-20T12:10:55.612Z","type":"response_item","payload":{"type":"custom_tool_call_output","output":"ok"}}"#,
                #"{"timestamp":"2026-12-20T12:10:55.614Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":23779,"cached_input_tokens":22526,"cache_write_input_tokens":0,"output_tokens":205,"reasoning_output_tokens":47,"total_tokens":23984},"last_token_usage":{"input_tokens":23779,"cached_input_tokens":22526,"cache_write_input_tokens":0,"output_tokens":205,"reasoning_output_tokens":47,"total_tokens":23984}}}}"#,
                #"{"timestamp":"2026-12-20T12:10:57.900Z","type":"response_item","payload":{"type":"reasoning"}}"#,
                #"{"timestamp":"2026-12-20T12:10:59.147Z","type":"response_item","payload":{"type":"message","role":"assistant"}}"#,
                #"{"timestamp":"2026-12-20T12:10:59.187Z","type":"token_usage_record","payload":{"model":"gpt-6.3-astra","usage":{"input_tokens":24354,"cached_input_tokens":23776,"cache_write_input_tokens":0,"output_tokens":132,"reasoning_output_tokens":54,"total_tokens":24486},"thread_token_usage":{"input_tokens":48133,"cached_input_tokens":46302,"cache_write_input_tokens":0,"output_tokens":337,"reasoning_output_tokens":101,"total_tokens":48470}}}"#,
                #"{"timestamp":"2026-12-20T12:10:59.190Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":48133,"cached_input_tokens":46302,"cache_write_input_tokens":0,"output_tokens":337,"reasoning_output_tokens":101,"total_tokens":48470},"last_token_usage":{"input_tokens":24354,"cached_input_tokens":23776,"cache_write_input_tokens":0,"output_tokens":132,"reasoning_output_tokens":54,"total_tokens":24486}}}}"#
            ].joined(separator: "\n") + "\n"
            let rawData = Data(lines.utf8)
            if (try? rawData.write(to: rolloutURL)) != nil,
               let batch = try? UsageStreamParser.readCodex(
                   url: rolloutURL,
                   targetEnd: UInt64(rawData.count),
                   checkpoint: CodexIndexCheckpoint()
               ),
               let oracle = CodexUsageReader().historyIndexOracle(url: rolloutURL) {
                expect(batch.inferenceSamples.count == 2, "both tool-calling and final-reply steps must be captured via token_usage_record")
                expect(batch.inferenceSamples == oracle.inferenceSamples, "stream parser and grep oracle must produce identical inference samples")
                expect(batch.deltas.count == 2, "token_count delta accounting must remain intact without duplication")
                if batch.inferenceSamples.count == 2 {
                    expect(nearlyEqual(batch.inferenceSamples[0].durationSeconds, 6.665, tolerance: 0.01), "first tool-calling step duration")
                    expect(nearlyEqual(batch.inferenceSamples[1].durationSeconds, 3.575, tolerance: 0.01), "second step duration must exclude tool execution gap")
                }
            } else {
                failures.append("end-to-end token_usage_record rollout parsing failed")
            }
        }

        let outside = ModelInferenceSample(
            completedAt: base.addingTimeInterval(-1),
            durationSeconds: 1,
            outputTokens: 10,
            reasoningOutputTokens: 0,
            model: "gpt-other",
            effort: "low",
            eventIdentity: identity
        )
        let filtered = ModelInferencePerformanceBuilder.make(
            samples: samples + [outside],
            dayStart: base,
            dayEnd: base.addingTimeInterval(24 * 60 * 60)
        )
        expect(filtered?.groups.count == 1, "samples outside the selected day must be excluded")

        var expandedSamples: [ModelInferenceSample] = []
        for index in 0..<7 {
            let sample = ModelInferenceSample(
                completedAt: base.addingTimeInterval(Double(index + 1) * 60),
                durationSeconds: Double(index + 1),
                outputTokens: Int64((index + 1) * 10),
                reasoningOutputTokens: 0,
                model: "gpt-test-\(index)",
                effort: "high",
                eventIdentity: identity
            )
            expandedSamples.append(sample)
        }
        let expandedPerformance = ModelInferencePerformanceBuilder.make(
            samples: expandedSamples,
            dayStart: base,
            dayEnd: base.addingTimeInterval(24 * 60 * 60)
        )
        expect(
            expandedPerformance?.displayGroups().count == expandedSamples.count,
            "display groups must not truncate valid model and effort combinations"
        )

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let priorDay = ModelInferenceSample(
            completedAt: base.addingTimeInterval(-24 * 60 * 60),
            durationSeconds: 5,
            outputTokens: 50,
            reasoningOutputTokens: 10,
            model: "gpt-test",
            effort: "high",
            eventIdentity: identity
        )
        let history = ModelInferencePerformanceBuilder.makeHistory(
            samples: samples + [priorDay],
            recordingStartedAt: priorDay.completedAt,
            dayStart: base,
            calendar: calendar
        )
        expect(history?.today?.totalCallCount == 3, "today history should exclude prior-day calls")
        expect(history?.sevenDays?.totalCallCount == 4, "seven-day history should retain prior-day calls")
        expect(nearlyEqual(history?.sevenDays?.groups.first?.averageDailyCallCount ?? 0, 2), "rolling call bubbles should use daily averages over recorded coverage")

        var archive = ModelInferenceHistoryArchive(recordingStartedAt: base)
        archive.replaceSamples(
            for: "thread-a",
            with: samples + [outside],
            retainingSince: base
        )
        expect(archive.samples.count == samples.count, "history archive should discard samples before retention")
        archive.compact(retainingSince: base, maximumSampleCount: 2)
        expect(archive.samples.count == 2, "history archive must remain bounded")

        // Verify degradation risk scoring rules (normal, congestion != degradation, shallow+fast boost, low-sample gate, low-thinking N/A).
        let riskNormal = ModelInferencePerformanceBuilder.computeDegradationRisk(
            sampleCount: 30, reasoningShare: 0.30, p50ReasoningTokens: 50, triggerRate: 0.90, throughput: 35,
            baselineReasoningShare: 0.30, baselineP50ReasoningTokens: 50, baselineTriggerRate: 0.90, baselineThroughput: 35
        )
        expect(riskNormal.level == .normal && riskNormal.score == 0, "matching baseline must score 0 normal")

        let riskCongestion = ModelInferencePerformanceBuilder.computeDegradationRisk(
            sampleCount: 30, reasoningShare: 0.30, p50ReasoningTokens: 50, triggerRate: 0.90, throughput: 18,
            baselineReasoningShare: 0.30, baselineP50ReasoningTokens: 50, baselineTriggerRate: 0.90, baselineThroughput: 35
        )
        expect(riskCongestion.level == .normal && riskCongestion.score == 0, "slower throughput with intact thinking must not trigger degradation")

        let riskHigh = ModelInferencePerformanceBuilder.computeDegradationRisk(
            sampleCount: 30, reasoningShare: 0.10, p50ReasoningTokens: 15, triggerRate: 0.50, throughput: 40,
            baselineReasoningShare: 0.35, baselineP50ReasoningTokens: 50, baselineTriggerRate: 0.95, baselineThroughput: 35
        )
        expect(riskHigh.level == .high && (riskHigh.score ?? 0) >= 60, "sharp reasoning drop with fast throughput must trigger high degradation risk")

        let riskLowSample = ModelInferencePerformanceBuilder.computeDegradationRisk(
            sampleCount: 8, reasoningShare: 0.05, p50ReasoningTokens: 0, triggerRate: 0.10, throughput: 40,
            baselineReasoningShare: 0.35, baselineP50ReasoningTokens: 50, baselineTriggerRate: 0.95, baselineThroughput: 35
        )
        expect(riskLowSample.level == .insufficientData && riskLowSample.score == nil, "buckets with fewer than 15 calls must remain insufficientData")

        let riskLowThink = ModelInferencePerformanceBuilder.computeDegradationRisk(
            sampleCount: 50, reasoningShare: 0.0, p50ReasoningTokens: 0, triggerRate: 0.0, throughput: 35,
            baselineReasoningShare: 0.005, baselineP50ReasoningTokens: 0, baselineTriggerRate: 0.05, baselineThroughput: 35
        )
        expect(riskLowThink.level == .notApplicable && riskLowThink.score == nil, "low-thinking tiers must be marked notApplicable")

        // Verify timezone mapping for US peak reference band.
        var cstCal = Calendar(identifier: .gregorian)
        cstCal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        expect(ModelInferencePerformanceBuilder.usWorkdayStartHour(for: cstCal) == 21, "UTC+8 US workday start hour should be 21h")
        expect(ModelInferencePerformanceBuilder.usWorkdayStartHour(for: calendar) == 13, "UTC US workday start hour should be 13h")

        // Verify drift buckets + context load + cache-miss slowdown multiplier + legacy zero-input exclusion.
        var diagRows: [ModelInferenceSampleRow] = []
        let diagDayStart = calendar.startOfDay(for: base)
        let prevDayStart = calendar.date(byAdding: .day, value: -1, to: diagDayStart)!
        // Previous day hour 10: 20 strong-reasoning, high-cache 100K calls (p50=5s)
        for i in 0..<20 {
            diagRows.append(ModelInferenceSampleRow(
                completedAt: prevDayStart.addingTimeInterval(10 * 3600 + Double(i) * 30),
                durationSeconds: 5.0,
                outputTokens: 200,
                reasoningOutputTokens: 100,
                inputTokens: 100_000,
                cachedInputTokens: 95_000,
                model: "gpt-6.3-astra",
                effort: "ultra"
            ))
        }
        // Today hour 21: 20 shallow-reasoning calls (fast speed, low thinking) + 5 cache-miss 150K calls (15s) + 3 legacy zero-input rows
        for i in 0..<20 {
            let isMiss = i < 5
            diagRows.append(ModelInferenceSampleRow(
                completedAt: diagDayStart.addingTimeInterval(21 * 3600 + Double(i) * 30),
                durationSeconds: isMiss ? 15.0 : 4.0,
                outputTokens: 200,
                reasoningOutputTokens: 10,
                inputTokens: isMiss ? 150_000 : 40_000,
                cachedInputTokens: isMiss ? 5_000 : 38_000,
                model: "gpt-6.3-astra",
                effort: "ultra"
            ))
        }
        for i in 0..<3 {
            diagRows.append(ModelInferenceSampleRow(
                completedAt: diagDayStart.addingTimeInterval(12 * 3600 + Double(i) * 30),
                durationSeconds: 2.0,
                outputTokens: 100,
                reasoningOutputTokens: 20,
                inputTokens: 0,
                cachedInputTokens: 0,
                model: "gpt-6.3-astra",
                effort: "ultra"
            ))
        }
        if let diagHist = ModelInferencePerformanceBuilder.makeHistory(
            rows: diagRows,
            recordingStartedAt: prevDayStart,
            dayStart: diagDayStart,
            calendar: calendar
        ), let seven = diagHist.sevenDays {
            let drift = seven.comboDrifts?.first(where: { $0.id == "gpt-6.3-astra::ultra" })
            expect(drift != nil, "sevenDays should populate comboDrifts")
            expect(drift?.dailyBuckets.count == 2, "dailyBuckets should include both observed days")
            expect(drift?.riskyHoursOfDay.contains(21) == true, "shallow hour 21 should be flagged in riskyHoursOfDay")
            expect(drift?.currentLevel == .high || drift?.currentLevel == .watch, "today shallow shift should elevate current degradation level")

            let ctxAll = seven.contextScopes?.first(where: { $0.id == "all" })
            expect(ctxAll?.totalSampleCount == 40, "zero-input legacy rows must be excluded from context load totals")
            expect(ctxAll?.buckets.count == 3, "should populate 32-64K, 64-128K, and 128-200K buckets")
            expect(ctxAll?.cacheImpactTiers.contains(where: { $0.kind == .high }) == true, "high cache hit tier should be populated")
            expect(ctxAll?.cacheImpactTiers.contains(where: { $0.kind == .miss }) == true, "cache miss tier should be populated")
            expect((ctxAll?.cacheMissSlowdownMultiplier ?? 0) > 2.5, "15s miss vs 4-5s high hit should report >2.5x slowdown")
        } else {
            failures.append("diagnostic history build failed")
        }

        // Verify legacy ModelInferenceSample JSON without inputTokens/cachedInputTokens decodes cleanly to 0.
        if let encodedSample = try? JSONEncoder().encode(samples[0]),
           var dict = (try? JSONSerialization.jsonObject(with: encodedSample)) as? [String: Any] {
            dict.removeValue(forKey: "inputTokens")
            dict.removeValue(forKey: "cachedInputTokens")
            if let stripped = try? JSONSerialization.data(withJSONObject: dict),
               let decoded = try? JSONDecoder().decode(ModelInferenceSample.self, from: stripped) {
                expect(decoded.inputTokens == 0 && decoded.cachedInputTokens == 0, "legacy sample JSON must decode missing input/cached tokens as 0")
            } else {
                failures.append("legacy ModelInferenceSample decode failed")
            }
        }

        // Verify InferencePulseBuilder: alert preemption, 7d fallback when pending, manual switch, congestion vs drift, EQ padding, and TokenBreakdown.cacheHitRate.
        var pulseRows: [ModelInferenceSampleRow] = []
        // Combo A (higher volume today, normal): 30 calls prev day + 30 calls today, steady 50% reasoning
        for i in 0..<30 {
            pulseRows.append(ModelInferenceSampleRow(
                completedAt: prevDayStart.addingTimeInterval(9 * 3600 + Double(i) * 30),
                durationSeconds: 5.0,
                outputTokens: 200,
                reasoningOutputTokens: 100,
                inputTokens: 50_000,
                cachedInputTokens: 45_000,
                model: "gpt-5.4",
                effort: "high"
            ))
            pulseRows.append(ModelInferenceSampleRow(
                completedAt: diagDayStart.addingTimeInterval(10 * 3600 + Double(i) * 30),
                durationSeconds: 5.0,
                outputTokens: 200,
                reasoningOutputTokens: 100,
                inputTokens: 50_000,
                cachedInputTokens: 45_000,
                model: "gpt-5.4",
                effort: "high"
            ))
        }
        // Combo B (lower volume today, high degradation): 25 calls prev day (120 reas/200) + 20 calls today (10 reas/200, fast 4s)
        for i in 0..<25 {
            pulseRows.append(ModelInferenceSampleRow(
                completedAt: prevDayStart.addingTimeInterval(11 * 3600 + Double(i) * 30),
                durationSeconds: 5.0,
                outputTokens: 200,
                reasoningOutputTokens: 120,
                inputTokens: 60_000,
                cachedInputTokens: 55_000,
                model: "gpt-5.4",
                effort: "xhigh"
            ))
        }
        for i in 0..<20 {
            pulseRows.append(ModelInferenceSampleRow(
                completedAt: diagDayStart.addingTimeInterval(14 * 3600 + Double(i) * 30),
                durationSeconds: 4.0,
                outputTokens: 200,
                reasoningOutputTokens: 10,
                inputTokens: 60_000,
                cachedInputTokens: 55_000,
                model: "gpt-5.4",
                effort: "xhigh"
            ))
        }
        // Combo C (congested today: slow 10s vs 5s baseline, reasoning stays 100/200)
        for i in 0..<20 {
            pulseRows.append(ModelInferenceSampleRow(
                completedAt: prevDayStart.addingTimeInterval(15 * 3600 + Double(i) * 30),
                durationSeconds: 5.0,
                outputTokens: 200,
                reasoningOutputTokens: 100,
                inputTokens: 40_000,
                cachedInputTokens: 36_000,
                model: "gpt-5.3-codex",
                effort: "high"
            ))
            pulseRows.append(ModelInferenceSampleRow(
                completedAt: diagDayStart.addingTimeInterval(16 * 3600 + Double(i) * 30),
                durationSeconds: 10.0,
                outputTokens: 200,
                reasoningOutputTokens: 100,
                inputTokens: 40_000,
                cachedInputTokens: 36_000,
                model: "gpt-5.3-codex",
                effort: "high"
            ))
        }

        if let pulseHist = ModelInferencePerformanceBuilder.makeHistory(
            rows: pulseRows,
            recordingStartedAt: prevDayStart,
            dayStart: diagDayStart,
            calendar: calendar
        ) {
            let autoPulse = InferencePulseBuilder.build(history: pulseHist)
            expect(autoPulse?.comboID == "gpt-5.4::xhigh", "elevated high-risk combo must preempt higher-volume healthy combo")
            expect(autoPulse?.selectionReason == .alertElevated, "preempted alert combo should carry .alertElevated reason")
            expect(autoPulse?.tabAlertSeverity == .high, "high drift should surface .high tab alert severity")
            expect(autoPulse?.eqBars.count == inferencePulseEQSlotCount, "Thinking EQ should always render 14 slots")
            expect(autoPulse?.eqBars.last?.isLive == true, "rightmost EQ bar should be live on today series")

            let manualCongested = InferencePulseBuilder.build(history: pulseHist, preferredComboID: "gpt-5.3-codex::high")
            expect(manualCongested?.selectionReason == .manual, "explicit combo selection should use .manual")
            expect(manualCongested?.status == .congested, "slow speed with steady reasoning must classify as .congested, not drift")
            expect(manualCongested?.tabAlertSeverity == .congested, "congested combo should surface .congested severity")

            let pendingPulse = InferencePulseBuilder.build(history: pulseHist, isTodayPending: true)
            expect(pendingPulse?.isFromToday == false && pendingPulse?.selectionReason == .sevenDayFallback, "pending today must fall back honestly to 7d primary")
            expect(InferencePulseBuilder.highRiskAttention(history: pulseHist, isTodayPending: true) == nil, "pending today must not emit high-risk attention")

            let highRisk = InferencePulseBuilder.highRiskAttention(history: pulseHist, isTodayPending: false)
            expect(highRisk?.comboID == "gpt-5.4::xhigh" && (highRisk?.riskScore ?? 0) >= 45, "today high-risk drift must emit menu bar attention")
        } else {
            failures.append("pulse history build failed")
        }

        expect(TokenBreakdown.zero.cacheHitRate == nil, "zero input tokens must return nil cacheHitRate")
        let cachedSample = TokenBreakdown(inputTokens: 1000, cachedInputTokens: 910, outputTokens: 100, reasoningOutputTokens: 0, totalTokens: 1100)
        expect(abs((cachedSample.cacheHitRate ?? 0) - 0.91) < 0.0001, "cacheHitRate should compute billableCachedInput / totalInput")

        // Verify v2 deconfounded drift algorithm:
        // 1. Context-stratified baseline prevents short-context false positives.
        var ctxRows: [ModelInferenceSampleRow] = []
        for dayOffset in 1...4 {
            let dStart = calendar.date(byAdding: .day, value: -dayOffset, to: diagDayStart)!
            for i in 0..<25 {
                // Historical short context (<32K): naturally low 10% reasoning (20/200)
                ctxRows.append(ModelInferenceSampleRow(
                    completedAt: dStart.addingTimeInterval(9 * 3600 + Double(i) * 20),
                    durationSeconds: 3.0,
                    outputTokens: 200,
                    reasoningOutputTokens: 20,
                    inputTokens: 16_000,
                    cachedInputTokens: 12_000,
                    model: "gpt-6.3-astra",
                    effort: "ultra",
                    sourceID: "hist-short-\(dayOffset)-\(i % 3)"
                ))
                // Historical long context (128-200K): naturally high 40% reasoning (80/200)
                ctxRows.append(ModelInferenceSampleRow(
                    completedAt: dStart.addingTimeInterval(14 * 3600 + Double(i) * 20),
                    durationSeconds: 5.0,
                    outputTokens: 200,
                    reasoningOutputTokens: 80,
                    inputTokens: 150_000,
                    cachedInputTokens: 140_000,
                    model: "gpt-6.3-astra",
                    effort: "ultra",
                    sourceID: "hist-long-\(dayOffset)-\(i % 3)"
                ))
            }
        }
        // Today consists purely of healthy short-context (<32K) calls with 10% reasoning.
        for i in 0..<30 {
            ctxRows.append(ModelInferenceSampleRow(
                completedAt: diagDayStart.addingTimeInterval(10 * 3600 + Double(i) * 20),
                durationSeconds: 3.0,
                outputTokens: 200,
                reasoningOutputTokens: 20,
                inputTokens: 16_000,
                cachedInputTokens: 12_000,
                model: "gpt-6.3-astra",
                effort: "ultra",
                sourceID: "today-short-\(i % 3)"
            ))
        }
        if let ctxHist = ModelInferencePerformanceBuilder.makeHistory(
            rows: ctxRows,
            recordingStartedAt: calendar.date(byAdding: .day, value: -4, to: diagDayStart)!,
            dayStart: diagDayStart,
            calendar: calendar
        ), let ctxDrift = ctxHist.today?.comboDrifts?.first(where: { $0.id == "gpt-6.3-astra::ultra" }) {
            expect(ctxDrift.currentLevel == .normal, "context-deconfounded short-context healthy workload must stay normal")
            expect((ctxDrift.currentExpectedReasoningShare ?? 1.0) < 0.16, "context-matched expected share should track short-context prior")
            expect(ctxDrift.currentDistinctSessionCount == 3, "today short-context bucket should report 3 distinct sessions")
        } else {
            failures.append("context deconfounding history build failed")
        }

        // 2. LOO baseline prevents high-volume degraded day from diluting its own baseline,
        //    and single-session high-risk cap keeps distinctSessionCount == 1 at <= 44 (.watch).
        var looRows: [ModelInferenceSampleRow] = []
        for i in 0..<40 {
            looRows.append(ModelInferenceSampleRow(
                completedAt: prevDayStart.addingTimeInterval(10 * 3600 + Double(i) * 20),
                durationSeconds: 5.0,
                outputTokens: 200,
                reasoningOutputTokens: 100, // 50% baseline
                inputTokens: 80_000,
                cachedInputTokens: 70_000,
                model: "gpt-6.3-astra",
                effort: "xhigh",
                sourceID: "prior-\(i % 4)"
            ))
        }
        // High-volume today (200 calls = 83% of all calls) collapses to 15% across 1 single session
        for i in 0..<200 {
            looRows.append(ModelInferenceSampleRow(
                completedAt: diagDayStart.addingTimeInterval(11 * 3600 + Double(i) * 10),
                durationSeconds: 4.5,
                outputTokens: 200,
                reasoningOutputTokens: 30, // 15%
                inputTokens: 80_000,
                cachedInputTokens: 70_000,
                model: "gpt-6.3-astra",
                effort: "xhigh",
                sourceID: "only-one-session"
            ))
        }
        if let singleHist = ModelInferencePerformanceBuilder.makeHistory(
            rows: looRows,
            recordingStartedAt: prevDayStart,
            dayStart: diagDayStart,
            calendar: calendar
        ), let singleDrift = singleHist.today?.comboDrifts?.first(where: { $0.id == "gpt-6.3-astra::xhigh" }) {
            expect(nearlyEqual(singleDrift.baselineReasoningShare, 0.50, tolerance: 0.01), "LOO baseline must exclude today so high-volume today cannot dilute 50% prior")
            expect(singleDrift.currentLevel == .watch && singleDrift.currentRiskScore == modelInferenceSingleSessionMaxScore, "single-session high drop must cap at 44 / watch")
            expect(singleDrift.currentIsSingleSessionCapped == true && singleDrift.currentDistinctSessionCount == 1, "single-session cap metadata must be recorded")
            expect(InferencePulseBuilder.highRiskAttention(history: singleHist, isTodayPending: false) == nil, "single-session capped watch must not trigger menu bar high-risk attention")
        } else {
            failures.append("LOO + single-session cap history build failed")
        }

        // Splitting the same degraded calls across >= 2 sessions must unlock .high and menu bar attention.
        let multiSessRows = looRows.enumerated().map { idx, row in
            row.sourceID == "only-one-session"
                ? ModelInferenceSampleRow(
                    completedAt: row.completedAt, durationSeconds: row.durationSeconds,
                    outputTokens: row.outputTokens, reasoningOutputTokens: row.reasoningOutputTokens,
                    inputTokens: row.inputTokens, cachedInputTokens: row.cachedInputTokens,
                    model: row.model, effort: row.effort, sourceID: "multi-\(idx % 3)"
                )
                : row
        }
        if let multiHist = ModelInferencePerformanceBuilder.makeHistory(
            rows: multiSessRows,
            recordingStartedAt: prevDayStart,
            dayStart: diagDayStart,
            calendar: calendar
        ), let multiDrift = multiHist.today?.comboDrifts?.first(where: { $0.id == "gpt-6.3-astra::xhigh" }) {
            expect(multiDrift.currentLevel == .high && (multiDrift.currentRiskScore ?? 0) >= 45, "multi-session corroborated drop must reach high level")
            expect(multiDrift.currentIsSingleSessionCapped == nil && multiDrift.currentDistinctSessionCount == 3, "multi-session bucket must not be marked capped")
            expect(InferencePulseBuilder.highRiskAttention(history: multiHist, isTodayPending: false)?.comboID == "gpt-6.3-astra::xhigh", "multi-session high drift must emit high-risk attention")
        } else {
            failures.append("multi-session corroboration history build failed")
        }

        // 3. Day-1 brand-new model with zero prior days must return insufficientData (no self-comparison).
        let dayOneOnly = (0..<20).map { i in
            ModelInferenceSampleRow(
                completedAt: diagDayStart.addingTimeInterval(10 * 3600 + Double(i) * 20),
                durationSeconds: 4.0,
                outputTokens: 200,
                reasoningOutputTokens: 80,
                inputTokens: 60_000,
                cachedInputTokens: 50_000,
                model: "gpt-new-day1",
                effort: "high",
                sourceID: "day1-\(i % 2)"
            )
        }
        if let dayOneHist = ModelInferencePerformanceBuilder.makeHistory(
            rows: dayOneOnly,
            recordingStartedAt: diagDayStart,
            dayStart: diagDayStart,
            calendar: calendar
        ), let dayOneDrift = dayOneHist.today?.comboDrifts?.first(where: { $0.id == "gpt-new-day1::high" }) {
            expect(dayOneDrift.currentLevel == .insufficientData && dayOneDrift.currentRiskScore == nil, "day-1 combo without prior-day baseline must stay insufficientData")
        } else {
            failures.append("day-1 insufficient baseline check failed")
        }

        // 4. Healthy-side upper semi-IQR volatility must NOT be blinded by repeated left-tail degradation days.
        var volRows: [ModelInferenceSampleRow] = []
        // 8 prior days: 5 healthy days around 30–34% reasoning, 3 collapsed days at 3% reasoning.
        let priorShares: [Int64] = [60, 64, 62, 68, 66, 6, 6, 6]
        for (idx, reas) in priorShares.enumerated() {
            let dStart = calendar.date(byAdding: .day, value: -(idx + 1), to: diagDayStart)!
            for i in 0..<20 {
                volRows.append(ModelInferenceSampleRow(
                    completedAt: dStart.addingTimeInterval(10 * 3600 + Double(i) * 20),
                    durationSeconds: 4.0,
                    outputTokens: 200,
                    reasoningOutputTokens: reas,
                    inputTokens: 80_000,
                    cachedInputTokens: 70_000,
                    model: "gpt-vol-test",
                    effort: "ultra",
                    sourceID: "vol-\(idx)-\(i % 2)"
                ))
            }
        }
        // Today collapses to 3% across 3 sessions.
        for i in 0..<30 {
            volRows.append(ModelInferenceSampleRow(
                completedAt: diagDayStart.addingTimeInterval(12 * 3600 + Double(i) * 20),
                durationSeconds: 4.0,
                outputTokens: 200,
                reasoningOutputTokens: 6,
                inputTokens: 80_000,
                cachedInputTokens: 70_000,
                model: "gpt-vol-test",
                effort: "ultra",
                sourceID: "vol-today-\(i % 3)"
            ))
        }
        if let volHist = ModelInferencePerformanceBuilder.makeHistory(
            rows: volRows,
            recordingStartedAt: calendar.date(byAdding: .day, value: -8, to: diagDayStart)!,
            dayStart: diagDayStart,
            calendar: calendar
        ), let volDrift = volHist.today?.comboDrifts?.first(where: { $0.id == "gpt-vol-test::ultra" }) {
            expect(volDrift.baselineVolatilityCV != nil, "8 prior days must populate baselineVolatilityCV")
            expect(volDrift.currentLevel == .high && (volDrift.currentRiskScore ?? 0) >= 60, "healthy-side volatility must not blind collapse even with 3/8 degraded prior days")
        } else {
            failures.append("healthy-side volatility history build failed")
        }

        // 5. Legacy ModelInferenceTimeBucket JSON without v2 optional fields must decode cleanly.
        let sampleBucket = ModelInferenceTimeBucket(
            id: "10", label: "10h", hourOfDay: 10, callCount: 20,
            p50DurationSeconds: 4.0, p90DurationSeconds: 8.0,
            effectiveOutputTokensPerSecond: 40.0, reasoningTokenShare: 0.25,
            averageReasoningTokensPerCall: 50, p50ReasoningTokens: 45,
            reasoningTriggerRate: 0.85, degradationRiskScore: 10, degradationLevel: .normal,
            expectedReasoningShare: 0.24, distinctSessionCount: 3, isSingleSessionCapped: nil
        )
        if let encodedBucket = try? JSONEncoder().encode(sampleBucket),
           var dict = (try? JSONSerialization.jsonObject(with: encodedBucket)) as? [String: Any] {
            dict.removeValue(forKey: "expectedReasoningShare")
            dict.removeValue(forKey: "distinctSessionCount")
            dict.removeValue(forKey: "isSingleSessionCapped")
            if let stripped = try? JSONSerialization.data(withJSONObject: dict),
               let decoded = try? JSONDecoder().decode(ModelInferenceTimeBucket.self, from: stripped) {
                expect(decoded.expectedReasoningShare == nil && decoded.distinctSessionCount == nil && decoded.isSingleSessionCapped == nil,
                       "legacy ModelInferenceTimeBucket JSON must decode missing v2 fields as nil")
            } else {
                failures.append("legacy ModelInferenceTimeBucket decode failed")
            }
        }

        if failures.isEmpty {
            print("model inference performance self-test passed")
            return true
        }
        failures.forEach { print("model inference performance self-test failed: \($0)") }
        return false
    }
}

// MARK: - Home Inference Pulse Summary (Thinking EQ)

let inferencePulseEQSlotCount: Int = 14
let inferencePulseCongestionDropThreshold: Double = -0.25
let inferencePulseCacheMissAlertThreshold: Double = 2.0

enum InferencePulseStatus: Equatable {
    case normal
    case watch(score: Int?)
    case high(score: Int?)
    case congested
    case lowThink
    case insufficientData

    var severityRank: Int {
        switch self {
        case .high: return 3
        case .watch: return 2
        case .congested: return 1
        case .normal, .lowThink, .insufficientData: return 0
        }
    }

    var riskScore: Int? {
        switch self {
        case .watch(let score), .high(let score):
            return score
        case .normal, .congested, .lowThink, .insufficientData:
            return nil
        }
    }
}

enum InferencePulseAlertSeverity: Equatable {
    case high
    case watch
    case congested
}

enum InferencePulseSelectionReason: Equatable {
    case alertElevated
    case todayPrimary
    case sevenDayFallback
    case manual
}

struct InferencePulseEQBar: Identifiable, Equatable {
    let id: String
    let label: String
    let reasoningShare: Double?
    let throughput: Double?
    let callCount: Int
    let level: ModelInferenceDegradationLevel
    let isCongested: Bool
    let isLive: Bool
}

struct InferencePulseComboOption: Identifiable, Equatable {
    let id: String
    let model: String
    let effort: String
    let callCount: Int
    let isFromToday: Bool
    let status: InferencePulseStatus
}

struct InferencePulseHighRiskAttention: Equatable {
    let comboID: String
    let model: String
    let effort: String
    let riskScore: Int
    let shareDeltaPercent: Double?
    let callCount: Int
}

struct InferencePulseSummary: Equatable {
    let comboID: String
    let model: String
    let effort: String
    let callCount: Int
    let isFromToday: Bool
    let isTodayPending: Bool
    let selectionReason: InferencePulseSelectionReason
    let status: InferencePulseStatus
    let throughput: Double
    let throughputDeltaPercent: Double?
    let p50DurationSeconds: Double
    let reasoningShare: Double
    let reasoningShareDeltaPercent: Double?
    let baselineReasoningShare: Double
    let baselineThroughput: Double
    let cacheMissSlowdownMultiplier: Double?
    let cacheMissAverageUncachedTokens: Double?
    let eqBars: [InferencePulseEQBar]
    let eqUsesDailySeries: Bool
    let riskyHoursOfDay: [Int]
    let options: [InferencePulseComboOption]
    let isSingleSessionCapped: Bool
    let distinctSessionCount: Int?

    var tabAlertSeverity: InferencePulseAlertSeverity? {
        switch status {
        case .high:
            return .high
        case .watch:
            return .watch
        case .congested:
            return .congested
        case .normal, .lowThink, .insufficientData:
            if let mult = cacheMissSlowdownMultiplier, mult >= inferencePulseCacheMissAlertThreshold {
                return .watch
            }
            return nil
        }
    }
}

enum InferencePulseBuilder {
    static func status(for drift: ModelInferenceComboDrift) -> InferencePulseStatus {
        switch drift.currentLevel {
        case .high:
            return .high(score: drift.currentRiskScore)
        case .watch:
            return .watch(score: drift.currentRiskScore)
        case .normal:
            if let delta = drift.currentThroughputDeltaPercent,
               delta <= inferencePulseCongestionDropThreshold {
                return .congested
            }
            return .normal
        case .notApplicable:
            return .lowThink
        case .insufficientData:
            return .insufficientData
        }
    }

    static func highRiskAttention(
        history: ModelInferencePerformanceHistory?,
        isTodayPending: Bool = false
    ) -> InferencePulseHighRiskAttention? {
        guard !isTodayPending,
              let todayDrifts = history?.today?.comboDrifts,
              !todayDrifts.isEmpty else {
            return nil
        }
        let candidates = todayDrifts.compactMap { drift -> InferencePulseHighRiskAttention? in
            guard drift.currentLevel == .high,
                  let score = drift.currentRiskScore,
                  score >= 45,
                  drift.totalCallCount >= modelInferenceMinimumDiagnosticSampleCount else {
                return nil
            }
            return InferencePulseHighRiskAttention(
                comboID: drift.id,
                model: drift.model,
                effort: drift.effort,
                riskScore: score,
                shareDeltaPercent: drift.currentShareDeltaPercent,
                callCount: drift.totalCallCount
            )
        }
        return candidates.sorted { lhs, rhs in
            if lhs.riskScore != rhs.riskScore { return lhs.riskScore > rhs.riskScore }
            if lhs.callCount != rhs.callCount { return lhs.callCount > rhs.callCount }
            return lhs.comboID < rhs.comboID
        }.first
    }

    static func build(
        history: ModelInferencePerformanceHistory?,
        preferredComboID: String? = nil,
        isTodayPending: Bool = false
    ) -> InferencePulseSummary? {
        guard let history else { return nil }

        let todayPerf = isTodayPending ? nil : history.today
        let sevenPerf = history.sevenDays
        let twentyEightPerf = history.twentyEightDays

        let todayDrifts = todayPerf?.comboDrifts ?? []
        let sevenDrifts = sevenPerf?.comboDrifts ?? []
        let twentyEightDrifts = twentyEightPerf?.comboDrifts ?? []

        // Build top recent combo options (today first, supplemented by 7-day history).
        var seenIDs = Set<String>()
        var options: [InferencePulseComboOption] = []
        for drift in todayDrifts {
            if seenIDs.insert(drift.id).inserted {
                options.append(InferencePulseComboOption(
                    id: drift.id,
                    model: drift.model,
                    effort: drift.effort,
                    callCount: drift.totalCallCount,
                    isFromToday: true,
                    status: status(for: drift)
                ))
            }
            if options.count >= 6 { break }
        }
        if options.count < 6 {
            for drift in (sevenDrifts.isEmpty ? twentyEightDrifts : sevenDrifts) {
                if seenIDs.insert(drift.id).inserted {
                    options.append(InferencePulseComboOption(
                        id: drift.id,
                        model: drift.model,
                        effort: drift.effort,
                        callCount: drift.totalCallCount,
                        isFromToday: false,
                        status: status(for: drift)
                    ))
                }
                if options.count >= 6 { break }
            }
        }

        // Resolve active combo according to priority: manual -> today elevated alert -> today primary -> 7d fallback -> 28d fallback.
        let selected: (drift: ModelInferenceComboDrift, perf: ModelInferencePerformance, isFromToday: Bool, reason: InferencePulseSelectionReason)?

        if let preferredComboID, !preferredComboID.isEmpty {
            if let perf = todayPerf, let match = todayDrifts.first(where: { $0.id == preferredComboID }) {
                selected = (match, perf, true, .manual)
            } else if let perf = sevenPerf, let match = sevenDrifts.first(where: { $0.id == preferredComboID }) {
                selected = (match, perf, false, .manual)
            } else if let perf = twentyEightPerf, let match = twentyEightDrifts.first(where: { $0.id == preferredComboID }) {
                selected = (match, perf, false, .manual)
            } else {
                selected = autoSelect(
                    todayPerf: todayPerf,
                    sevenPerf: sevenPerf,
                    twentyEightPerf: twentyEightPerf
                )
            }
        } else {
            selected = autoSelect(
                todayPerf: todayPerf,
                sevenPerf: sevenPerf,
                twentyEightPerf: twentyEightPerf
            )
        }

        guard let selected else { return nil }
        let drift = selected.drift
        let perf = selected.perf
        let group = perf.groups.first(where: { $0.id == drift.id })
        let resolvedStatus = status(for: drift)

        let p50Duration = group?.p50DurationSeconds
            ?? drift.intradayHourlyBuckets.last?.p50DurationSeconds
            ?? drift.dailyBuckets.last?.p50DurationSeconds
            ?? 0
        let throughput = drift.currentThroughput
            ?? group?.effectiveOutputTokensPerSecond
            ?? drift.baselineThroughput
        let reasoningShare = drift.currentReasoningShare
            ?? group?.reasoningTokenShare
            ?? drift.baselineReasoningShare

        // Context cache-miss slowdown on active performance window (only surface >= 2.0x).
        let contextAll = perf.contextScopes?.first(where: { $0.id == "all" })
        let rawMultiplier = contextAll?.cacheMissSlowdownMultiplier
        let alertMultiplier: Double? = (rawMultiplier ?? 0) >= inferencePulseCacheMissAlertThreshold ? rawMultiplier : nil
        let missUncached: Double? = alertMultiplier != nil ? contextAll?.cacheMissAverageUncachedTokens : nil

        // Choose EQ bucket series without mixing granularities.
        let historyDrift = sevenDrifts.first(where: { $0.id == drift.id })
            ?? twentyEightDrifts.first(where: { $0.id == drift.id })
        let rawBuckets: [ModelInferenceTimeBucket]
        let usesDailySeries: Bool
        if selected.isFromToday && drift.intradayHourlyBuckets.count >= 4 {
            rawBuckets = Array(drift.intradayHourlyBuckets.suffix(inferencePulseEQSlotCount))
            usesDailySeries = false
        } else if let daily = historyDrift?.dailyBuckets, daily.count >= 2 {
            rawBuckets = Array(daily.suffix(inferencePulseEQSlotCount))
            usesDailySeries = true
        } else if !drift.intradayHourlyBuckets.isEmpty {
            rawBuckets = Array(drift.intradayHourlyBuckets.suffix(inferencePulseEQSlotCount))
            usesDailySeries = false
        } else {
            rawBuckets = Array(drift.dailyBuckets.suffix(inferencePulseEQSlotCount))
            usesDailySeries = true
        }

        let padCount = max(0, inferencePulseEQSlotCount - rawBuckets.count)
        var eqBars: [InferencePulseEQBar] = (0..<padCount).map { idx in
            InferencePulseEQBar(
                id: "pad-\(idx)",
                label: "",
                reasoningShare: nil,
                throughput: nil,
                callCount: 0,
                level: .insufficientData,
                isCongested: false,
                isLive: false
            )
        }
        for (idx, bucket) in rawBuckets.enumerated() {
            let isLast = idx == rawBuckets.count - 1
            let bucketSpeedDelta = drift.baselineThroughput > 0
                ? (bucket.effectiveOutputTokensPerSecond - drift.baselineThroughput) / drift.baselineThroughput
                : 0
            let bucketCongested = bucket.degradationLevel == .normal
                && bucketSpeedDelta <= inferencePulseCongestionDropThreshold
            eqBars.append(InferencePulseEQBar(
                id: "b-\(bucket.id)-\(idx)",
                label: bucket.label,
                reasoningShare: bucket.reasoningTokenShare,
                throughput: bucket.effectiveOutputTokensPerSecond,
                callCount: bucket.callCount,
                level: bucket.degradationLevel,
                isCongested: bucketCongested,
                isLive: isLast && selected.isFromToday
            ))
        }

        return InferencePulseSummary(
            comboID: drift.id,
            model: drift.model,
            effort: drift.effort,
            callCount: drift.totalCallCount,
            isFromToday: selected.isFromToday,
            isTodayPending: isTodayPending,
            selectionReason: selected.reason,
            status: resolvedStatus,
            throughput: throughput,
            throughputDeltaPercent: drift.currentThroughputDeltaPercent,
            p50DurationSeconds: p50Duration,
            reasoningShare: reasoningShare,
            reasoningShareDeltaPercent: drift.currentShareDeltaPercent,
            baselineReasoningShare: drift.baselineReasoningShare,
            baselineThroughput: drift.baselineThroughput,
            cacheMissSlowdownMultiplier: alertMultiplier,
            cacheMissAverageUncachedTokens: missUncached,
            eqBars: eqBars,
            eqUsesDailySeries: usesDailySeries,
            riskyHoursOfDay: drift.riskyHoursOfDay,
            options: options,
            isSingleSessionCapped: drift.currentIsSingleSessionCapped ?? false,
            distinctSessionCount: drift.currentDistinctSessionCount
        )
    }

    private static func autoSelect(
        todayPerf: ModelInferencePerformance?,
        sevenPerf: ModelInferencePerformance?,
        twentyEightPerf: ModelInferencePerformance?
    ) -> (drift: ModelInferenceComboDrift, perf: ModelInferencePerformance, isFromToday: Bool, reason: InferencePulseSelectionReason)? {
        if let todayPerf, let todayDrifts = todayPerf.comboDrifts, !todayDrifts.isEmpty {
            let elevated = todayDrifts
                .filter { drift in
                    let st = status(for: drift)
                    return st.severityRank >= 2 && drift.totalCallCount >= modelInferenceMinimumDiagnosticSampleCount
                }
                .sorted { lhs, rhs in
                    let lSt = status(for: lhs)
                    let rSt = status(for: rhs)
                    if lSt.severityRank != rSt.severityRank { return lSt.severityRank > rSt.severityRank }
                    let lScore = lSt.riskScore ?? 0
                    let rScore = rSt.riskScore ?? 0
                    if lScore != rScore { return lScore > rScore }
                    if lhs.totalCallCount != rhs.totalCallCount { return lhs.totalCallCount > rhs.totalCallCount }
                    return lhs.id < rhs.id
                }
            if let topAlert = elevated.first {
                return (topAlert, todayPerf, true, .alertElevated)
            }
            if let primary = todayDrifts.first {
                return (primary, todayPerf, true, .todayPrimary)
            }
        }

        if let sevenPerf, let primary = sevenPerf.comboDrifts?.first {
            return (primary, sevenPerf, false, .sevenDayFallback)
        }
        if let twentyEightPerf, let primary = twentyEightPerf.comboDrifts?.first {
            return (primary, twentyEightPerf, false, .sevenDayFallback)
        }
        return nil
    }
}
