import Foundation

struct WarehouseParseRequest: Codable {
    let id: String
    let runtime: String                      // "codex" / "claude-code"
    let rawLocator: String
    let expectedFormat: String               // "jsonl" / "zst" / "unknown"
    let previousStamp: UsageFileStamp?
    let startLogicalOffset: UInt64
    let parserStateJSON: String
    let forceRebuild: Bool
    // Metadata needed for model fallback and leadership intervals
    let logicalID: String
    let knownParentLogicalID: String?
    let threadModel: String?
    let createdAtSec: Int64
    let sourceKind: String
    let automationID: String?
    let projectPath: String
    let projectKey: String
    let projectName: String
    // Unified 35-day retention cutoff for bounded inference & leadership DWD
    let detailCutoffMs: Int64
    // Fork online prefix filtering (independent token & inference streams)
    let parentTokenHashesWindow: Data?
    let parentInferenceHashesWindow: Data?
    let parentTotalTokenCount: Int
    let parentTotalInferenceCount: Int
    let startTokenIndex: Int
    let startInferenceIndex: Int
    let tokenPrefixLocked: Bool
    let inferencePrefixLocked: Bool
    let forkPrefixTokens: Int
    let forkPrefixInferences: Int
}

struct WarehouseUsageBucketDelta: Codable, Equatable {
    let utc15mBucket: Int64
    let model: String
    let serviceTier: String
    let isLongContext: Bool
    let projectKey: String
    let projectName: String
    var inputTokens: Int64
    var cachedInputTokens: Int64
    var cacheWriteTokens: Int64
    var outputTokens: Int64
    var reasoningOutputTokens: Int64
    var totalTokens: Int64
    var billableCachedTokens: Int64
    var billableCacheWriteTokens: Int64
    var billableCacheWrite1hTokens: Int64 = 0
    var eventCount: Int
    var lastActiveMs: Int64
}

struct WarehouseClaudeMessageDelta: Codable, Equatable {
    let messageKey: String
    let bucket: WarehouseUsageBucketDelta
}

struct WarehouseToolSkillDelta: Codable, Equatable {
    let itemKind: String                     // "tool" / "skill"
    let itemKey: String
    let displayName: String
    let sourceLabel: String
    let skillPath: String?
    var callCount: Int
    var lastSeenMs: Int64
}

struct WarehouseInferenceSample: Codable, Equatable {
    let seq: Int
    let completedAtMs: Int64
    let model: String
    let effort: String
    let durationMs: Int64
    let outputTokens: Int64
    let reasoningTokens: Int64
    var inputTokens: Int64 = 0
    var cachedInputTokens: Int64 = 0
}

struct WarehouseLeadershipInterval: Codable, Equatable {
    let intervalUID: String
    let runtime: String
    let workerID: String
    let workerKind: String
    let projectKey: String
    let projectName: String
    let startMs: Int64
    let endMs: Int64
    let quality: String                      // "fact" / "derived"
    let isAutonomous: Bool
}

enum WarehouseSourceDisposition: String, Codable {
    case appended
    case formatSwitchedNoChange
    case deferredForParent
    case requiresRebuild
    case missing
    case corruptOrOversized
}

struct WarehouseParseResponse: Codable {
    let disposition: WarehouseSourceDisposition
    let resolvedFormat: String
    let nextStamp: UsageFileStamp?
    let nextLogicalOffset: UInt64
    let reachedEOF: Bool
    let awaitingNewline: Bool
    let nextParserStateJSON: String
    let discoveredParentLogicalID: String?
    let readBytes: Int
    let codexUsageDeltas: [WarehouseUsageBucketDelta]
    let claudeMessageDeltas: [WarehouseClaudeMessageDelta]
    let toolSkillDeltas: [WarehouseToolSkillDelta]
    let inferenceSamples: [WarehouseInferenceSample]
    let leadershipIntervals: [WarehouseLeadershipInterval]
    let minInferenceCompletedMs: Int64?
    let rawTokenHashesAppended: Data
    let rawInferenceHashesAppended: Data
    let rawTokenEventsInBatch: Int
    let rawInferenceEventsInBatch: Int
    let sawTokenEvent: Bool
    let nextTokenPrefix: Int
    let nextInferencePrefix: Int
    let nextTokenPrefixLocked: Bool
    let nextInferencePrefixLocked: Bool

    static func simple(
        _ disposition: WarehouseSourceDisposition,
        format: String = "unknown",
        stamp: UsageFileStamp? = nil,
        offset: UInt64 = 0,
        parserStateJSON: String = "{}",
        discoveredParent: String? = nil,
        reachedEOF: Bool = false,
        forkPrefixTokens: Int = 0,
        forkPrefixInferences: Int = 0,
        tokenPrefixLocked: Bool = false,
        inferencePrefixLocked: Bool = false
    ) -> WarehouseParseResponse {
        WarehouseParseResponse(
            disposition: disposition,
            resolvedFormat: format,
            nextStamp: stamp,
            nextLogicalOffset: offset,
            reachedEOF: reachedEOF,
            awaitingNewline: false,
            nextParserStateJSON: parserStateJSON,
            discoveredParentLogicalID: discoveredParent,
            readBytes: 0,
            codexUsageDeltas: [],
            claudeMessageDeltas: [],
            toolSkillDeltas: [],
            inferenceSamples: [],
            leadershipIntervals: [],
            minInferenceCompletedMs: nil,
            rawTokenHashesAppended: Data(),
            rawInferenceHashesAppended: Data(),
            rawTokenEventsInBatch: 0,
            rawInferenceEventsInBatch: 0,
            sawTokenEvent: false,
            nextTokenPrefix: forkPrefixTokens,
            nextInferencePrefix: forkPrefixInferences,
            nextTokenPrefixLocked: tokenPrefixLocked,
            nextInferencePrefixLocked: inferencePrefixLocked
        )
    }
}
