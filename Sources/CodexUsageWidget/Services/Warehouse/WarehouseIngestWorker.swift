import Foundation
import SQLite3

struct WarehouseIngestStepResult {
    let processed: Bool
    let sourcePK: Int64?
    let runtime: String?
    let completedSource: Bool
    let dataChanged: Bool
    let readBytes: Int
    let promotedParent: DiscoveredSourceMeta?
    var awaitingNewline: Bool = false
    var invalidatedSourcePKs: [Int64] = []
    var inferenceChanged: Bool = false
    var leadershipChanged: Bool = false
}

private final class PendingSourceRebuild {
    struct UsageKey: Hashable {
        let bucket: Int64
        let model: String
        let tier: String
        let isLong: Bool
        let projectKey: String
    }
    struct ToolSkillKey: Hashable {
        let kind: String
        let key: String
    }

    let sourcePK: Int64
    var nextOffset: UInt64 = 0
    var nextParserStateJSON: String = "{}"
    var lastBatchStamp: UsageFileStamp?
    var lastResolvedFormat: String = "unknown"
    var usageByKey: [UsageKey: WarehouseUsageBucketDelta] = [:]
    var claudeMessages: [WarehouseClaudeMessageDelta] = []
    var toolSkillByKey: [ToolSkillKey: WarehouseToolSkillDelta] = [:]
    var inferences: [WarehouseInferenceSample] = []
    var intervalsByUID: [String: WarehouseLeadershipInterval] = [:]
    var rawTokenHashes = Data()
    var rawInferenceHashes = Data()
    var sawTokenEvent = false
    var rawTokenEventCount = 0
    var rawInferenceEventCount = 0
    var forkPrefixTokens = 0
    var forkPrefixInferences = 0
    var tokenPrefixLocked = false
    var inferencePrefixLocked = false
    var minInferenceCompletedMs: Int64?
    var discoveredParentID: String?

    init(sourcePK: Int64) {
        self.sourcePK = sourcePK
    }

    func absorb(_ response: WarehouseParseResponse) {
        nextOffset = response.nextLogicalOffset
        nextParserStateJSON = response.nextParserStateJSON
        if let stamp = response.nextStamp { lastBatchStamp = stamp }
        lastResolvedFormat = response.resolvedFormat
        if let parent = response.discoveredParentLogicalID, !parent.isEmpty {
            discoveredParentID = parent
        }
        sawTokenEvent = sawTokenEvent || response.sawTokenEvent
        rawTokenEventCount += response.rawTokenEventsInBatch
        rawInferenceEventCount += response.rawInferenceEventsInBatch
        forkPrefixTokens = response.nextTokenPrefix
        forkPrefixInferences = response.nextInferencePrefix
        tokenPrefixLocked = response.nextTokenPrefixLocked
        inferencePrefixLocked = response.nextInferencePrefixLocked
        if let minInf = response.minInferenceCompletedMs {
            minInferenceCompletedMs = minInferenceCompletedMs.map { min($0, minInf) } ?? minInf
        }
        if !response.rawTokenHashesAppended.isEmpty {
            rawTokenHashes.append(response.rawTokenHashesAppended)
        }
        if !response.rawInferenceHashesAppended.isEmpty {
            rawInferenceHashes.append(response.rawInferenceHashesAppended)
        }
        for delta in response.codexUsageDeltas {
            let key = UsageKey(bucket: delta.utc15mBucket, model: delta.model, tier: delta.serviceTier,
                               isLong: delta.isLongContext, projectKey: delta.projectKey)
            if var cur = usageByKey[key] {
                cur.inputTokens += delta.inputTokens
                cur.cachedInputTokens += delta.cachedInputTokens
                cur.cacheWriteTokens += delta.cacheWriteTokens
                cur.outputTokens += delta.outputTokens
                cur.reasoningOutputTokens += delta.reasoningOutputTokens
                cur.totalTokens += delta.totalTokens
                cur.billableCachedTokens += delta.billableCachedTokens
                cur.billableCacheWriteTokens += delta.billableCacheWriteTokens
                cur.billableCacheWrite1hTokens += delta.billableCacheWrite1hTokens
                cur.eventCount += delta.eventCount
                cur.lastActiveMs = max(cur.lastActiveMs, delta.lastActiveMs)
                usageByKey[key] = cur
            } else {
                usageByKey[key] = delta
            }
        }
        claudeMessages.append(contentsOf: response.claudeMessageDeltas)
        for ts in response.toolSkillDeltas {
            let key = ToolSkillKey(kind: ts.itemKind, key: ts.itemKey)
            if var cur = toolSkillByKey[key] {
                cur.callCount += ts.callCount
                cur.lastSeenMs = max(cur.lastSeenMs, ts.lastSeenMs)
                toolSkillByKey[key] = cur
            } else {
                toolSkillByKey[key] = ts
            }
        }
        inferences.append(contentsOf: response.inferenceSamples)
        for iv in response.leadershipIntervals {
            if let existing = intervalsByUID[iv.intervalUID] {
                intervalsByUID[iv.intervalUID] = WarehouseLeadershipInterval(
                    intervalUID: iv.intervalUID, runtime: iv.runtime,
                    workerID: iv.workerID, workerKind: iv.workerKind,
                    projectKey: iv.projectKey, projectName: iv.projectName,
                    startMs: min(existing.startMs, iv.startMs),
                    endMs: max(existing.endMs, iv.endMs),
                    quality: iv.quality, isAutonomous: iv.isAutonomous
                )
            } else {
                intervalsByUID[iv.intervalUID] = iv
            }
        }
    }
}

/// Owns all warehouse mutations on a single serial writer queue and coordinates 2 isolated parser slots.
final class WarehouseIngestWorker {
    let store: WarehouseStore
    private let detector: WarehouseChangeDetector
    private let helpers = [WarehouseParseHelper(), WarehouseParseHelper()]
    private let customParser: ((WarehouseParseRequest) throws -> WarehouseParseResponse)?
    private var activeRebuilds: [Int64: PendingSourceRebuild] = [:]
    private var pinnedZstSlots: [Int64: Int] = [:]
    private var sourceChangedRetries: [Int64: Int] = [:]
    private var nextSlot = 0

    init(
        store: WarehouseStore,
        detector: WarehouseChangeDetector = WarehouseChangeDetector(),
        customParser: ((WarehouseParseRequest) throws -> WarehouseParseResponse)? = nil
    ) {
        self.store = store
        self.detector = detector
        self.customParser = customParser
    }

    func stopHelpers() {
        for helper in helpers { helper.stop() }
        activeRebuilds.removeAll()
        pinnedZstSlots.removeAll()
        sourceChangedRetries.removeAll()
    }

    func markDisappeared(_ sourcePKs: [Int64]) throws {
        guard !sourcePKs.isEmpty else { return }
        try store.transaction {
            for pk in sourcePKs {
                try store.execute("""
                    UPDATE source_cursor
                    SET status = 'missing_preserved', retry_after_ms = 0, last_error_code = 'sourceMissing'
                    WHERE source_pk = ?
                    """, [.integer(pk)])
            }
        }
    }

    /// Processes one bounded batch (≤ 400 lines / ≤ 1 MiB / ≤ 50 ms) for `meta`.
    func processOneBatch(
        meta: DiscoveredSourceMeta,
        codexStateDB: URL?,
        now: Date = Date()
    ) throws -> WarehouseIngestStepResult {
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        var cursor: WarehouseSourceCursor
        if let existing = try store.loadCursor(runtime: meta.runtime, logicalID: meta.logicalID),
           existing.sourceUpdatedMs == meta.updatedAtMs,
           existing.threadModel == meta.threadModel,
           existing.projectKey == meta.projectKey,
           existing.sourceKind == meta.sourceKind,
           existing.automationID == meta.automationID,
           (meta.parentLogicalID == nil || existing.parentLogicalID == meta.parentLogicalID) {
            cursor = existing
        } else {
            let pk = try store.transaction { try store.upsertDiscoveredSource(meta) }
            guard let loaded = try store.loadCursor(sourcePK: pk) else {
                return WarehouseIngestStepResult(processed: false, sourcePK: nil, runtime: nil,
                                                 completedSource: false, dataChanged: false, readBytes: 0, promotedParent: nil)
            }
            cursor = loaded
        }
        let sourcePK = cursor.sourcePK

        // Respect exponential backoff on corrupt/oversized files
        if cursor.status == "corrupt_backoff" && cursor.retryAfterMs > nowMs {
            return WarehouseIngestStepResult(processed: false, sourcePK: sourcePK, runtime: meta.runtime,
                                             completedSource: true, dataChanged: false, readBytes: 0, promotedParent: nil)
        }

        // Check known parent deferral before invoking parser (only block while parent is pending & acyclic)
        if meta.runtime == "codex", let parentID = cursor.parentLogicalID, !parentID.isEmpty {
            if let promoted = try resolveParentForDeferral(
                childPK: sourcePK, parentLogicalID: parentID, codexStateDB: codexStateDB
            ) {
                return WarehouseIngestStepResult(processed: true, sourcePK: sourcePK, runtime: meta.runtime,
                                                 completedSource: false, dataChanged: false, readBytes: 0, promotedParent: promoted)
            }
        }

        // Decide incremental vs memory-buffered rebuild
        let isRebuilding = cursor.needsRebuild || activeRebuilds[sourcePK] != nil
        let rebuildBuffer: PendingSourceRebuild? = isRebuilding
            ? (activeRebuilds[sourcePK] ?? {
                let buf = PendingSourceRebuild(sourcePK: sourcePK)
                activeRebuilds[sourcePK] = buf
                return buf
            }())
            : nil

        let startOffset: UInt64 = rebuildBuffer?.nextOffset ?? cursor.logicalOffset
        let parserStateJSON: String = rebuildBuffer?.nextParserStateJSON ?? cursor.parserStateJSON
        let startTokenIdx: Int = rebuildBuffer?.rawTokenEventCount ?? cursor.rawTokenEventCount
        let startInfIdx: Int = rebuildBuffer?.rawInferenceEventCount ?? cursor.rawInferenceEventCount
        let tokenLocked: Bool = rebuildBuffer?.tokenPrefixLocked ?? cursor.tokenPrefixLocked
        let infLocked: Bool = rebuildBuffer?.inferencePrefixLocked ?? cursor.inferencePrefixLocked
        let forkPrefixTok: Int = rebuildBuffer?.forkPrefixTokens ?? cursor.forkPrefixTokens
        let forkPrefixInf: Int = rebuildBuffer?.forkPrefixInferences ?? cursor.forkPrefixInferences

        // Fetch bounded parent signature window if fork parent exists and stream is unlocked
        var parentTokenWindow: Data?
        var parentInfWindow: Data?
        var parentTokenTotal = 0
        var parentInfTotal = 0
        if meta.runtime == "codex", let parentID = cursor.parentLogicalID, !parentID.isEmpty,
           let parent = try store.loadCursor(runtime: "codex", logicalID: parentID),
           parent.status == "complete" || parent.status == "missing_preserved" {
            if !tokenLocked {
                parentTokenTotal = try store.signatureCount(sourcePK: parent.sourcePK, kind: "token")
                if startTokenIdx < parentTokenTotal {
                    parentTokenWindow = try store.readSignatureWindow(
                        sourcePK: parent.sourcePK, kind: "token", startIndex: startTokenIdx, maxItems: 2048
                    )
                }
            }
            if !infLocked {
                parentInfTotal = try store.signatureCount(sourcePK: parent.sourcePK, kind: "inference")
                if startInfIdx < parentInfTotal {
                    parentInfWindow = try store.readSignatureWindow(
                        sourcePK: parent.sourcePK, kind: "inference", startIndex: startInfIdx, maxItems: 1024
                    )
                }
            }
        }

        let request = WarehouseParseRequest(
            id: UUID().uuidString,
            runtime: meta.runtime,
            rawLocator: meta.rawLocator,
            expectedFormat: isRebuilding ? (rebuildBuffer?.lastResolvedFormat ?? "unknown") : cursor.fileFormat,
            previousStamp: isRebuilding ? rebuildBuffer?.lastBatchStamp : cursor.decodedStamp,
            startLogicalOffset: startOffset,
            parserStateJSON: parserStateJSON,
            forceRebuild: isRebuilding && startOffset == 0,
            logicalID: meta.logicalID,
            knownParentLogicalID: cursor.parentLogicalID,
            threadModel: meta.threadModel,
            createdAtSec: meta.createdAtMs / 1000,
            sourceKind: meta.sourceKind,
            automationID: meta.automationID,
            projectPath: meta.projectPath,
            projectKey: meta.projectKey,
            projectName: meta.projectName,
            detailCutoffMs: nowMs - 35 * 86_400_000,
            parentTokenHashesWindow: parentTokenWindow,
            parentInferenceHashesWindow: parentInfWindow,
            parentTotalTokenCount: parentTokenTotal,
            parentTotalInferenceCount: parentInfTotal,
            startTokenIndex: startTokenIdx,
            startInferenceIndex: startInfIdx,
            tokenPrefixLocked: tokenLocked,
            inferencePrefixLocked: infLocked,
            forkPrefixTokens: forkPrefixTok,
            forkPrefixInferences: forkPrefixInf
        )

        let slot = selectHelperSlot(sourcePK: sourcePK)
        let response: WarehouseParseResponse
        do {
            if let customParser {
                response = try customParser(request)
            } else {
                response = try helpers[slot].parse(request)
            }
        } catch let err as UsageIndexError {
            switch err {
            case .sourceMissing:
                response = .simple(.missing)
            case .sourceFormatUnsupported, .resourceLimited, .sourceUnreadable:
                response = .simple(.corruptOrOversized)
            case .sourceChanged:
                let retries = (sourceChangedRetries[sourcePK] ?? 0) + 1
                sourceChangedRetries[sourcePK] = retries
                if retries >= 3 {
                    sourceChangedRetries.removeValue(forKey: sourcePK)
                    activeRebuilds.removeValue(forKey: sourcePK)
                    return WarehouseIngestStepResult(processed: true, sourcePK: sourcePK, runtime: meta.runtime,
                                                     completedSource: true, dataChanged: false, readBytes: 0,
                                                     promotedParent: nil, awaitingNewline: true)
                }
                return WarehouseIngestStepResult(processed: true, sourcePK: sourcePK, runtime: meta.runtime,
                                                 completedSource: false, dataChanged: false, readBytes: 0, promotedParent: nil)
            default:
                throw err
            }
        }
        sourceChangedRetries.removeValue(forKey: sourcePK)

        // Maintain zstd helper slot affinity while multi-batch reading a compressed source
        if response.resolvedFormat == "zst" && !response.reachedEOF {
            pinnedZstSlots[sourcePK] = slot
        } else {
            pinnedZstSlots.removeValue(forKey: sourcePK)
        }

        switch response.disposition {
        case .missing:
            activeRebuilds.removeValue(forKey: sourcePK)
            try store.transaction {
                try store.execute("""
                    UPDATE source_cursor
                    SET status = 'missing_preserved', retry_after_ms = 0, last_error_code = 'sourceMissing'
                    WHERE source_pk = ?
                    """, [.integer(sourcePK)])
            }
            return WarehouseIngestStepResult(processed: true, sourcePK: sourcePK, runtime: meta.runtime,
                                             completedSource: true, dataChanged: false, readBytes: 0, promotedParent: nil)

        case .corruptOrOversized:
            activeRebuilds.removeValue(forKey: sourcePK)
            try store.transaction {
                let fails = cursor.failCount + 1
                let schedule: [Int64] = [60, 300, 1800, 7200, 86400]
                let delayMs = schedule[min(fails - 1, schedule.count - 1)] * 1000
                try store.execute("""
                    UPDATE source_cursor
                    SET status = 'corrupt_backoff', fail_count = ?, retry_after_ms = ?,
                        last_error_code = 'corruptOrOversized', last_parsed_at_ms = ?
                    WHERE source_pk = ?
                    """, [.integer(Int64(fails)), .integer(nowMs + delayMs), .integer(nowMs), .integer(sourcePK)])
            }
            return WarehouseIngestStepResult(processed: true, sourcePK: sourcePK, runtime: meta.runtime,
                                             completedSource: true, dataChanged: false, readBytes: 0, promotedParent: nil)

        case .deferredForParent:
            activeRebuilds.removeValue(forKey: sourcePK)
            guard let parentID = response.discoveredParentLogicalID, !parentID.isEmpty else {
                return WarehouseIngestStepResult(processed: true, sourcePK: sourcePK, runtime: meta.runtime,
                                                 completedSource: false, dataChanged: false, readBytes: 0, promotedParent: nil)
            }
            try store.transaction {
                try store.execute("UPDATE source_cursor SET parent_logical_id = ? WHERE source_pk = ?",
                                  [.text(parentID), .integer(sourcePK)])
            }
            let promoted = try resolveParentForDeferral(
                childPK: sourcePK, parentLogicalID: parentID, codexStateDB: codexStateDB
            )
            return WarehouseIngestStepResult(processed: true, sourcePK: sourcePK, runtime: meta.runtime,
                                             completedSource: false, dataChanged: false, readBytes: 0, promotedParent: promoted)

        case .requiresRebuild:
            activeRebuilds[sourcePK] = PendingSourceRebuild(sourcePK: sourcePK)
            try store.transaction {
                try store.execute("UPDATE source_cursor SET needs_rebuild = 1, status = 'pending' WHERE source_pk = ?",
                                  [.integer(sourcePK)])
            }
            return WarehouseIngestStepResult(processed: true, sourcePK: sourcePK, runtime: meta.runtime,
                                             completedSource: false, dataChanged: false, readBytes: 0, promotedParent: nil)

        case .formatSwitchedNoChange:
            activeRebuilds.removeValue(forKey: sourcePK)
            let stampJSON = encodeStamp(response.nextStamp)
            try store.transaction {
                try store.execute("""
                    UPDATE source_cursor
                    SET file_format = ?, stamp_json = ?, status = 'complete', needs_rebuild = 0,
                        fail_count = 0, retry_after_ms = 0, last_error_code = NULL, last_parsed_at_ms = ?
                    WHERE source_pk = ?
                    """, [.text(response.resolvedFormat), .text(stampJSON), .integer(nowMs), .integer(sourcePK)])
            }
            return WarehouseIngestStepResult(processed: true, sourcePK: sourcePK, runtime: meta.runtime,
                                             completedSource: true, dataChanged: false, readBytes: response.readBytes, promotedParent: nil)

        case .appended:
            if let rebuildBuffer {
                rebuildBuffer.absorb(response)
                if response.awaitingNewline {
                    // Unterminated tail line during rebuild: exit current tight pump to avoid 0ms spin loop;
                    // retry cleanly once the writer flushes the newline on next poll.
                    activeRebuilds.removeValue(forKey: sourcePK)
                    return WarehouseIngestStepResult(processed: true, sourcePK: sourcePK, runtime: meta.runtime,
                                                     completedSource: false, dataChanged: false, readBytes: response.readBytes,
                                                     promotedParent: nil, awaitingNewline: true)
                }
                guard response.reachedEOF else {
                    return WarehouseIngestStepResult(processed: true, sourcePK: sourcePK, runtime: meta.runtime,
                                                     completedSource: false, dataChanged: false, readBytes: response.readBytes, promotedParent: nil)
                }
                let invalidated = try commitFullRebuild(
                    sourcePK: sourcePK, meta: meta, buffer: rebuildBuffer,
                    resolvedFormat: response.resolvedFormat, stamp: response.nextStamp, nowMs: nowMs
                )
                activeRebuilds.removeValue(forKey: sourcePK)
                return WarehouseIngestStepResult(processed: true, sourcePK: sourcePK, runtime: meta.runtime,
                                                 completedSource: true, dataChanged: true, readBytes: response.readBytes,
                                                 promotedParent: nil, awaitingNewline: false, invalidatedSourcePKs: invalidated,
                                                 inferenceChanged: meta.runtime == "codex", leadershipChanged: true)
            } else {
                let commitRes = try commitIncrementalBatch(
                    sourcePK: sourcePK, cursor: cursor, meta: meta, response: response, nowMs: nowMs
                )
                return WarehouseIngestStepResult(processed: true, sourcePK: sourcePK, runtime: meta.runtime,
                                                 completedSource: response.reachedEOF, dataChanged: commitRes.dataChanged,
                                                 readBytes: response.readBytes, promotedParent: nil,
                                                 awaitingNewline: response.awaitingNewline,
                                                 invalidatedSourcePKs: commitRes.invalidatedSourcePKs,
                                                 inferenceChanged: commitRes.inferenceChanged,
                                                 leadershipChanged: commitRes.leadershipChanged)
            }
        }
    }

    // MARK: - Atomic Incremental Commit

    private func commitIncrementalBatch(
        sourcePK: Int64,
        cursor: WarehouseSourceCursor,
        meta: DiscoveredSourceMeta,
        response: WarehouseParseResponse,
        nowMs: Int64
    ) throws -> (dataChanged: Bool, inferenceChanged: Bool, leadershipChanged: Bool, invalidatedSourcePKs: [Int64]) {
        let stampJSON = encodeStamp(response.nextStamp)
        var dataChanged = false
        var inferenceChanged = false
        var leadershipChanged = false
        var invalidatedPKs: [Int64] = []

        try store.transaction {
            switch meta.runtime {
            case "codex":
                for bucket in response.codexUsageDeltas {
                    try upsertUsageBucket(sourcePK: sourcePK, runtime: "codex", delta: bucket)
                    dataChanged = true
                }
                if !response.rawTokenHashesAppended.isEmpty {
                    try store.appendSignatureChunks(sourcePK: sourcePK, kind: "token", newBytes: response.rawTokenHashesAppended)
                }
                if !response.rawInferenceHashesAppended.isEmpty {
                    try store.appendSignatureChunks(sourcePK: sourcePK, kind: "inference", newBytes: response.rawInferenceHashesAppended)
                }
            case "antigravity":
                for bucket in response.codexUsageDeltas {
                    try upsertUsageBucket(sourcePK: sourcePK, runtime: "antigravity", delta: bucket)
                    dataChanged = true
                }
            case "claude-code":
                let claudeRes = try filterAndRecordClaudeMessagesIncremental(
                    sourcePK: sourcePK, locatorRank: meta.locatorRank, deltas: response.claudeMessageDeltas
                )
                invalidatedPKs.append(contentsOf: claudeRes.displacedPeers)
                for bucket in claudeRes.accepted {
                    try upsertUsageBucket(sourcePK: sourcePK, runtime: "claude-code", delta: bucket)
                    dataChanged = true
                }
            default:
                break
            }

            for ts in response.toolSkillDeltas {
                try upsertToolSkill(sourcePK: sourcePK, runtime: meta.runtime, delta: ts)
                dataChanged = true
            }
            for inf in response.inferenceSamples {
                try insertInferenceSample(sourcePK: sourcePK, sample: inf)
                dataChanged = true
                inferenceChanged = true
            }
            for iv in response.leadershipIntervals {
                try upsertLeadershipInterval(sourcePK: sourcePK, interval: iv)
                dataChanged = true
                leadershipChanged = true
            }

            if let minInf = response.minInferenceCompletedMs {
                try updateMinInferenceRecordingStart(minInf)
                inferenceChanged = true
            }

            let nextSawToken = cursor.sawTokenEvent || response.sawTokenEvent
            let nextRawTokens = cursor.rawTokenEventCount + response.rawTokenEventsInBatch
            let nextRawInf = cursor.rawInferenceEventCount + response.rawInferenceEventsInBatch
            let nextTokenPrefix = max(cursor.forkPrefixTokens, response.nextTokenPrefix)
            let nextInfPrefix = max(cursor.forkPrefixInferences, response.nextInferencePrefix)
            let nextTokenLocked = cursor.tokenPrefixLocked || response.nextTokenPrefixLocked
            let nextInfLocked = cursor.inferencePrefixLocked || response.nextInferencePrefixLocked
            let nextStatus = response.reachedEOF ? "complete" : "pending"

            try store.execute("""
                UPDATE source_cursor
                SET file_format = ?, stamp_json = ?, logical_offset = ?, parser_state_json = ?,
                    saw_token_event = ?, raw_token_event_count = ?, raw_inference_event_count = ?,
                    fork_prefix_tokens = ?, fork_prefix_inferences = ?,
                    token_prefix_locked = ?, inference_prefix_locked = ?,
                    status = ?, needs_rebuild = 0, fail_count = 0, retry_after_ms = 0,
                    last_error_code = NULL, last_parsed_at_ms = ?
                WHERE source_pk = ?
                """, [
                    .text(response.resolvedFormat), .text(stampJSON),
                    .integer(Int64(response.nextLogicalOffset)), .text(response.nextParserStateJSON),
                    .integer(nextSawToken ? 1 : 0), .integer(Int64(nextRawTokens)), .integer(Int64(nextRawInf)),
                    .integer(Int64(nextTokenPrefix)), .integer(Int64(nextInfPrefix)),
                    .integer(nextTokenLocked ? 1 : 0), .integer(nextInfLocked ? 1 : 0),
                    .text(nextStatus), .integer(nowMs), .integer(sourcePK)
                ])

            if meta.runtime == "codex", response.reachedEOF,
               (response.rawTokenEventsInBatch > 0 || response.rawInferenceEventsInBatch > 0) {
                invalidatedPKs.append(contentsOf: try invalidateUnlockedForkChildren(parentLogicalID: meta.logicalID))
            }
        }
        return (dataChanged, inferenceChanged, leadershipChanged, invalidatedPKs)
    }

    // MARK: - Atomic Single-Source Memory-Buffered Rebuild (Zero DB is_staging)

    private func commitFullRebuild(
        sourcePK: Int64,
        meta: DiscoveredSourceMeta,
        buffer: PendingSourceRebuild,
        resolvedFormat: String,
        stamp: UsageFileStamp?,
        nowMs: Int64
    ) throws -> [Int64] {
        let stampJSON = encodeStamp(stamp)
        var invalidatedPKs: [Int64] = []
        try store.transaction {
            if meta.runtime == "claude-code" {
                invalidatedPKs.append(contentsOf: try commitClaudeRebuildAtomic(
                    sourcePK: sourcePK, locatorRank: meta.locatorRank, rebuiltMessages: buffer.claudeMessages
                ))
            } else {
                try store.execute("DELETE FROM dws_source_usage_15m WHERE source_pk = ?", [.integer(sourcePK)])
                try store.execute("DELETE FROM dws_source_tool_skill WHERE source_pk = ?", [.integer(sourcePK)])
                try store.execute("DELETE FROM dwd_inference_sample_35d WHERE source_pk = ?", [.integer(sourcePK)])
                try store.execute("DELETE FROM dwd_leadership_interval_35d WHERE source_pk = ?", [.integer(sourcePK)])
                try store.execute("DELETE FROM source_sig_chunk WHERE source_pk = ?", [.integer(sourcePK)])

                for bucket in buffer.usageByKey.values {
                    try upsertUsageBucket(sourcePK: sourcePK, runtime: meta.runtime, delta: bucket)
                }
                if meta.runtime == "codex" {
                    if !buffer.rawTokenHashes.isEmpty {
                        try store.appendSignatureChunks(sourcePK: sourcePK, kind: "token", newBytes: buffer.rawTokenHashes)
                    }
                    if !buffer.rawInferenceHashes.isEmpty {
                        try store.appendSignatureChunks(sourcePK: sourcePK, kind: "inference", newBytes: buffer.rawInferenceHashes)
                    }
                }
            }

            for ts in buffer.toolSkillByKey.values {
                try upsertToolSkill(sourcePK: sourcePK, runtime: meta.runtime, delta: ts)
            }
            for inf in buffer.inferences {
                try insertInferenceSample(sourcePK: sourcePK, sample: inf)
            }
            for iv in buffer.intervalsByUID.values {
                try upsertLeadershipInterval(sourcePK: sourcePK, interval: iv)
            }
            if let minInf = buffer.minInferenceCompletedMs {
                try updateMinInferenceRecordingStart(minInf)
            }

            try store.execute("""
                UPDATE source_cursor
                SET parent_logical_id = COALESCE(?, parent_logical_id),
                    file_format = ?, stamp_json = ?, logical_offset = ?, parser_state_json = ?,
                    saw_token_event = ?, raw_token_event_count = ?, raw_inference_event_count = ?,
                    fork_prefix_tokens = ?, fork_prefix_inferences = ?,
                    token_prefix_locked = ?, inference_prefix_locked = ?,
                    sig_epoch = sig_epoch + 1,
                    status = 'complete', needs_rebuild = 0, fail_count = 0, retry_after_ms = 0,
                    last_error_code = NULL, last_parsed_at_ms = ?
                WHERE source_pk = ?
                """, [
                    buffer.discoveredParentID.map(WarehouseSQLValue.text) ?? .null,
                    .text(resolvedFormat), .text(stampJSON),
                    .integer(Int64(buffer.nextOffset)), .text(buffer.nextParserStateJSON),
                    .integer(buffer.sawTokenEvent ? 1 : 0),
                    .integer(Int64(buffer.rawTokenEventCount)),
                    .integer(Int64(buffer.rawInferenceEventCount)),
                    .integer(Int64(buffer.forkPrefixTokens)),
                    .integer(Int64(buffer.forkPrefixInferences)),
                    .integer(buffer.tokenPrefixLocked ? 1 : 0),
                    .integer(buffer.inferencePrefixLocked ? 1 : 0),
                    .integer(nowMs), .integer(sourcePK)
                ])

            if meta.runtime == "codex" {
                invalidatedPKs.append(contentsOf: try invalidateDirectForkChildren(parentLogicalID: meta.logicalID))
            }
        }
        return invalidatedPKs
    }

    // MARK: - Claude Dedup (Incremental + Self-Collision-Free Ownership-Diff Rebuild)

    private func filterAndRecordClaudeMessagesIncremental(
        sourcePK: Int64,
        locatorRank: String,
        deltas: [WarehouseClaudeMessageDelta]
    ) throws -> (accepted: [WarehouseUsageBucketDelta], displacedPeers: [Int64]) {
        var accepted: [WarehouseUsageBucketDelta] = []
        var displacedPeers = Set<Int64>()

        for item in deltas {
            let alreadySeen = try store.scalar(
                "SELECT 1 FROM claude_msg_ref WHERE message_key = ? AND source_pk = ? LIMIT 1",
                [.text(item.messageKey), .integer(sourcePK)]
            ) != nil
            if alreadySeen { continue }

            let prevWinner = try store.rows(
                "SELECT source_pk, locator_rank FROM claude_msg_ref WHERE message_key = ? ORDER BY locator_rank ASC, source_pk ASC LIMIT 1",
                [.text(item.messageKey)], limit: 1
            ).first

            try store.execute(
                "INSERT INTO claude_msg_ref(message_key, source_pk, locator_rank) VALUES (?,?,?)",
                [.text(item.messageKey), .integer(sourcePK), .text(locatorRank)]
            )

            if let prevPK = prevWinner?[0].integer, let prevRank = prevWinner?[1].text {
                if locatorRank < prevRank || (locatorRank == prevRank && sourcePK < prevPK) {
                    accepted.append(item.bucket)
                    displacedPeers.insert(prevPK)
                }
            } else {
                accepted.append(item.bucket)
            }
        }

        for peerPK in displacedPeers {
            try store.execute(
                "UPDATE source_cursor SET needs_rebuild = 1, status = 'pending' WHERE source_pk = ? AND status <> 'missing_preserved'",
                [.integer(peerPK)]
            )
        }
        return (accepted, Array(displacedPeers))
    }

    /// Ownership-diff atomic rebuild: eliminates self-collision zeroing AND peer ping-pong loops (P0-2).
    @discardableResult
    private func commitClaudeRebuildAtomic(
        sourcePK: Int64,
        locatorRank: String,
        rebuiltMessages: [WarehouseClaudeMessageDelta]
    ) throws -> [Int64] {
        var oldWinnerByKey: [String: Int64] = [:]
        var oldBestOtherByKey: [String: Int64] = [:]
        try store.forEachRow("""
            SELECT r1.message_key, r2.source_pk
            FROM claude_msg_ref r1
            JOIN claude_msg_ref r2 ON r2.message_key = r1.message_key
            WHERE r1.source_pk = ?
            ORDER BY r1.message_key ASC, r2.locator_rank ASC, r2.source_pk ASC
            """, [.integer(sourcePK)]) { stmt in
            guard let key = WarehouseStore.colText(stmt, 0) else { return }
            let pk = sqlite3_column_int64(stmt, 1)
            if oldWinnerByKey[key] == nil {
                oldWinnerByKey[key] = pk
            }
            if pk != sourcePK && oldBestOtherByKey[key] == nil {
                oldBestOtherByKey[key] = pk
            }
        }

        try store.execute("DELETE FROM claude_msg_ref WHERE source_pk = ?", [.integer(sourcePK)])
        try store.execute("DELETE FROM dws_source_usage_15m WHERE source_pk = ?", [.integer(sourcePK)])
        try store.execute("DELETE FROM dws_source_tool_skill WHERE source_pk = ?", [.integer(sourcePK)])
        try store.execute("DELETE FROM dwd_leadership_interval_35d WHERE source_pk = ?", [.integer(sourcePK)])

        var affectedPeers = Set<Int64>()
        let newKeySet = Set(rebuiltMessages.map(\.messageKey))

        // Promote runner-up ONLY when `sourcePK` previously won a key that it no longer owns
        for (key, oldWinner) in oldWinnerByKey where oldWinner == sourcePK && !newKeySet.contains(key) {
            if let runnerUp = oldBestOtherByKey[key] {
                affectedPeers.insert(runnerUp)
            }
        }

        // Re-insert rebuilt keys; mark a peer ONLY when `sourcePK` newly preempts that peer
        var seenInSelf = Set<String>()
        for item in rebuiltMessages {
            guard seenInSelf.insert(item.messageKey).inserted else { continue }
            let bestPeer = try store.rows("""
                SELECT source_pk, locator_rank FROM claude_msg_ref
                WHERE message_key = ? AND source_pk <> ?
                ORDER BY locator_rank ASC, source_pk ASC LIMIT 1
                """, [.text(item.messageKey), .integer(sourcePK)], limit: 1).first

            try store.execute(
                "INSERT INTO claude_msg_ref(message_key, source_pk, locator_rank) VALUES (?,?,?)",
                [.text(item.messageKey), .integer(sourcePK), .text(locatorRank)]
            )
            if let peerPK = bestPeer?[0].integer, let peerRank = bestPeer?[1].text {
                if locatorRank < peerRank || (locatorRank == peerRank && sourcePK < peerPK) {
                    try upsertUsageBucket(sourcePK: sourcePK, runtime: "claude-code", delta: item.bucket)
                    if oldWinnerByKey[item.messageKey] != sourcePK {
                        affectedPeers.insert(peerPK)
                    }
                }
            } else {
                try upsertUsageBucket(sourcePK: sourcePK, runtime: "claude-code", delta: item.bucket)
            }
        }

        for peerPK in affectedPeers {
            try store.execute(
                "UPDATE source_cursor SET needs_rebuild = 1, status = 'pending' WHERE source_pk = ? AND status <> 'missing_preserved'",
                [.integer(peerPK)]
            )
        }
        return Array(affectedPeers)
    }

    /// Maintenance/test helper when a Claude file is permanently purged and its shared refs should promote peers.
    @discardableResult
    func releaseClaudeSourceAndPromotePeers(sourcePK: Int64) throws -> [Int64] {
        var promoted: [Int64] = []
        try store.transaction {
            promoted = try commitClaudeRebuildAtomic(sourcePK: sourcePK, locatorRank: "", rebuiltMessages: [])
            try store.execute("DELETE FROM source_cursor WHERE source_pk = ?", [.integer(sourcePK)])
        }
        return promoted
    }

    // MARK: - Fork Resolution & Invalidation

    private func resolveParentForDeferral(
        childPK: Int64,
        parentLogicalID: String,
        codexStateDB: URL?
    ) throws -> DiscoveredSourceMeta? {
        var parentCursor = try store.loadCursor(runtime: "codex", logicalID: parentLogicalID)
        var parentMeta: DiscoveredSourceMeta?
        if let codexStateDB {
            parentMeta = try? detector.lookupSingleCodexThread(databaseURL: codexStateDB, logicalID: parentLogicalID)
        }
        if parentCursor == nil, let parentMeta {
            let pk = try store.transaction { try store.upsertDiscoveredSource(parentMeta) }
            parentCursor = try store.loadCursor(sourcePK: pk)
        }
        guard let parentCursor, parentCursor.status == "pending" else {
            return nil // Complete, missing_preserved, corrupt_backoff, or unknown -> do not deadlock child
        }
        guard !(try hasForkCycle(childPK: childPK, parentPK: parentCursor.sourcePK, maxDepth: 32)) else {
            return nil
        }
        return parentMeta
    }

    private func hasForkCycle(childPK: Int64, parentPK: Int64, maxDepth: Int) throws -> Bool {
        if childPK == parentPK { return true }
        var visited = Set<Int64>([childPK])
        var currentPK = parentPK
        for _ in 0..<maxDepth {
            if !visited.insert(currentPK).inserted { return true }
            guard let cur = try store.loadCursor(sourcePK: currentPK),
                  let nextParent = cur.parentLogicalID, !nextParent.isEmpty,
                  let nextCursor = try store.loadCursor(runtime: cur.runtime, logicalID: nextParent) else {
                return false
            }
            currentPK = nextCursor.sourcePK
        }
        return true
    }

    private func invalidateDirectForkChildren(parentLogicalID: String) throws -> [Int64] {
        let affected = try store.rows("""
            SELECT source_pk FROM source_cursor
            WHERE runtime = 'codex' AND parent_logical_id = ? AND status <> 'missing_preserved'
            """, [.text(parentLogicalID)], limit: 1000).compactMap { $0[0].integer }
        guard !affected.isEmpty else { return [] }
        try store.execute("""
            UPDATE source_cursor
            SET needs_rebuild = 1, token_prefix_locked = 0, inference_prefix_locked = 0,
                fork_prefix_tokens = 0, fork_prefix_inferences = 0, status = 'pending'
            WHERE runtime = 'codex' AND parent_logical_id = ? AND status <> 'missing_preserved'
            """, [.text(parentLogicalID)])
        return affected
    }

    private func invalidateUnlockedForkChildren(parentLogicalID: String) throws -> [Int64] {
        let affected = try store.rows("""
            SELECT source_pk FROM source_cursor
            WHERE runtime = 'codex' AND parent_logical_id = ?
              AND (token_prefix_locked = 0 OR inference_prefix_locked = 0)
              AND status <> 'missing_preserved'
            """, [.text(parentLogicalID)], limit: 1000).compactMap { $0[0].integer }
        guard !affected.isEmpty else { return [] }
        try store.execute("""
            UPDATE source_cursor
            SET needs_rebuild = 1, status = 'pending'
            WHERE runtime = 'codex' AND parent_logical_id = ?
              AND (token_prefix_locked = 0 OR inference_prefix_locked = 0)
              AND status <> 'missing_preserved'
            """, [.text(parentLogicalID)])
        return affected
    }

    // MARK: - Low-Level SQL Upserts

    private func upsertUsageBucket(sourcePK: Int64, runtime: String, delta: WarehouseUsageBucketDelta) throws {
        try store.execute("""
            INSERT INTO dws_source_usage_15m(
                source_pk, runtime, utc_15m_bucket, model, service_tier, is_long_context,
                project_key, project_name,
                input_tokens, cached_input_tokens, cache_write_tokens,
                output_tokens, reasoning_output_tokens, total_tokens,
                billable_cached_tokens, billable_cache_write_tokens, billable_cache_write_1h_tokens,
                event_count, last_active_ms
            ) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(source_pk, utc_15m_bucket, model, service_tier, is_long_context, project_key)
            DO UPDATE SET
                input_tokens = input_tokens + excluded.input_tokens,
                cached_input_tokens = cached_input_tokens + excluded.cached_input_tokens,
                cache_write_tokens = cache_write_tokens + excluded.cache_write_tokens,
                output_tokens = output_tokens + excluded.output_tokens,
                reasoning_output_tokens = reasoning_output_tokens + excluded.reasoning_output_tokens,
                total_tokens = total_tokens + excluded.total_tokens,
                billable_cached_tokens = billable_cached_tokens + excluded.billable_cached_tokens,
                billable_cache_write_tokens = billable_cache_write_tokens + excluded.billable_cache_write_tokens,
                billable_cache_write_1h_tokens = billable_cache_write_1h_tokens + excluded.billable_cache_write_1h_tokens,
                event_count = event_count + excluded.event_count,
                last_active_ms = MAX(last_active_ms, excluded.last_active_ms),
                project_name = excluded.project_name
            """, [
                .integer(sourcePK), .text(runtime), .integer(delta.utc15mBucket),
                .text(delta.model), .text(delta.serviceTier), .integer(delta.isLongContext ? 1 : 0),
                .text(delta.projectKey), .text(delta.projectName),
                .integer(delta.inputTokens), .integer(delta.cachedInputTokens), .integer(delta.cacheWriteTokens),
                .integer(delta.outputTokens), .integer(delta.reasoningOutputTokens), .integer(delta.totalTokens),
                .integer(delta.billableCachedTokens), .integer(delta.billableCacheWriteTokens),
                .integer(delta.billableCacheWrite1hTokens),
                .integer(Int64(delta.eventCount)), .integer(delta.lastActiveMs)
            ])
    }

    private func upsertToolSkill(sourcePK: Int64, runtime: String, delta: WarehouseToolSkillDelta) throws {
        try store.execute("""
            INSERT INTO dws_source_tool_skill(
                source_pk, runtime, item_kind, item_key, display_name, source_label, skill_path, call_count, last_seen_ms
            ) VALUES (?,?,?,?,?,?,?,?,?)
            ON CONFLICT(source_pk, item_kind, item_key) DO UPDATE SET
                call_count = call_count + excluded.call_count,
                last_seen_ms = MAX(last_seen_ms, excluded.last_seen_ms),
                skill_path = COALESCE(excluded.skill_path, skill_path)
            """, [
                .integer(sourcePK), .text(runtime), .text(delta.itemKind), .text(delta.itemKey),
                .text(delta.displayName), .text(delta.sourceLabel),
                delta.skillPath.map(WarehouseSQLValue.text) ?? .null,
                .integer(Int64(delta.callCount)), .integer(delta.lastSeenMs)
            ])
    }

    private func insertInferenceSample(sourcePK: Int64, sample: WarehouseInferenceSample) throws {
        let safeInput = max(0, sample.inputTokens)
        let safeCached = min(max(0, sample.cachedInputTokens), safeInput)
        try store.execute("""
            INSERT OR REPLACE INTO dwd_inference_sample_35d(
                source_pk, seq, completed_at_ms, model, effort, duration_ms, output_tokens, reasoning_tokens,
                input_tokens, cached_input_tokens
            ) VALUES (?,?,?,?,?,?,?,?,?,?)
            """, [
                .integer(sourcePK), .integer(Int64(sample.seq)), .integer(sample.completedAtMs),
                .text(sample.model), .text(sample.effort), .integer(sample.durationMs),
                .integer(sample.outputTokens), .integer(sample.reasoningTokens),
                .integer(safeInput), .integer(safeCached)
            ])
    }

    private func upsertLeadershipInterval(sourcePK: Int64, interval: WarehouseLeadershipInterval) throws {
        try store.execute("""
            INSERT INTO dwd_leadership_interval_35d(
                source_pk, interval_uid, runtime, worker_id, worker_kind,
                project_key, project_name, start_ms, end_ms, quality, is_autonomous
            ) VALUES (?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(source_pk, interval_uid) DO UPDATE SET
                start_ms = MIN(start_ms, excluded.start_ms),
                end_ms = MAX(end_ms, excluded.end_ms),
                project_key = excluded.project_key,
                project_name = excluded.project_name
            """, [
                .integer(sourcePK), .text(interval.intervalUID), .text(interval.runtime),
                .text(interval.workerID), .text(interval.workerKind),
                .text(interval.projectKey), .text(interval.projectName),
                .integer(interval.startMs), .integer(interval.endMs),
                .text(interval.quality), .integer(interval.isAutonomous ? 1 : 0)
            ])
    }

    private func updateMinInferenceRecordingStart(_ ms: Int64) throws {
        let sec = Double(ms) / 1000.0
        if let existing = try store.meta("inference_recording_start").flatMap(Double.init), existing <= sec {
            return
        }
        try store.setMeta("inference_recording_start", value: String(sec))
    }

    private func selectHelperSlot(sourcePK: Int64) -> Int {
        if let pinned = pinnedZstSlots[sourcePK] { return pinned }
        let slot = nextSlot % helpers.count
        nextSlot = (nextSlot + 1) % helpers.count
        return slot
    }

    private func encodeStamp(_ stamp: UsageFileStamp?) -> String {
        guard let stamp, let data = try? JSONEncoder().encode(stamp) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}
