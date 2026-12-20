import Darwin
import Foundation

private struct WarehouseParseFrame: Codable {
    let id: String
    let chunk: Data?
    let end: Bool
    let error: String?
}

/// Persistent isolated helper process slot for warehouse single-pass parsing + zstd decoding.
/// Never invoke on the main thread; owns at most one child process per slot.
final class WarehouseParseHelper {
    static let maximumFrame = 256 * 1024
    static let maximumResponse = 4 * 1024 * 1024
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var ownsGroup = false

    deinit { terminate() }

    func stop() { terminate() }

    func parse(_ request: WarehouseParseRequest, timeout: Double = 6) throws -> WarehouseParseResponse {
        let encoded = try JSONEncoder().encode(request)
        guard encoded.count + 1 <= Self.maximumFrame else { throw UsageIndexError.resourceLimited }
        let deadline = ProcessInfo.processInfo.systemUptime + min(max(timeout, 0.5), 10)
        var completedCleanError = false
        do {
            try start()
            guard let input, let output, let process else { throw UsageIndexError.resourceLimited }
            var packet = encoded; packet.append(10)
            var sent = 0
            var pending = Data()
            var response = Data()
            var bytes = [UInt8](repeating: 0, count: 32 * 1024)
            while ProcessInfo.processInfo.systemUptime < deadline {
                if getpgid(process.processIdentifier) == process.processIdentifier { ownsGroup = true }
                if sent < packet.count {
                    let count = packet.withUnsafeBytes { buf in
                        Darwin.write(input.fileDescriptor, buf.baseAddress!.advanced(by: sent), packet.count - sent)
                    }
                    if count > 0 { sent += count }
                    else if count < 0, errno != EINTR, errno != EAGAIN, errno != EWOULDBLOCK {
                        throw UsageIndexError.sourceChanged
                    }
                }
                let count = bytes.withUnsafeMutableBytes { Darwin.read(output.fileDescriptor, $0.baseAddress!, $0.count) }
                if count > 0 {
                    pending.append(contentsOf: bytes.prefix(count))
                    while let newline = pending.firstIndex(of: 10) {
                        let length = pending.distance(from: pending.startIndex, to: newline)
                        guard length <= Self.maximumFrame else { throw UsageIndexError.resourceLimited }
                        let frame = try JSONDecoder().decode(WarehouseParseFrame.self, from: pending.prefix(length))
                        pending.removeSubrange(pending.startIndex...newline)
                        guard frame.id == request.id else { throw UsageIndexError.sourceChanged }
                        if let err = frame.error {
                            guard frame.end, frame.chunk == nil, response.isEmpty, pending.isEmpty,
                                  sent == packet.count else { throw UsageIndexError.cacheInvalid }
                            completedCleanError = true
                            throw UsageIndexError(rawValue: err) ?? .databaseFailure
                        }
                        if let chunk = frame.chunk {
                            guard chunk.count <= Self.maximumResponse - response.count else {
                                throw UsageIndexError.resourceLimited
                            }
                            response.append(chunk)
                        }
                        if frame.end {
                            return try JSONDecoder().decode(WarehouseParseResponse.self, from: response)
                        }
                    }
                    guard pending.count <= Self.maximumFrame else { throw UsageIndexError.resourceLimited }
                } else if count == 0 {
                    throw UsageIndexError.sourceChanged
                } else if errno != EINTR, errno != EAGAIN, errno != EWOULDBLOCK {
                    throw UsageIndexError.sourceChanged
                }
                var fds = [
                    pollfd(fd: output.fileDescriptor, events: Int16(POLLIN), revents: 0),
                    pollfd(fd: input.fileDescriptor, events: sent < packet.count ? Int16(POLLOUT) : 0, revents: 0)
                ]
                _ = Darwin.poll(&fds, 2, 10)
            }
            throw UsageIndexError.cancelled
        } catch {
            if !completedCleanError { terminate() }
            throw error
        }
    }

    private func start() throws {
        if let process {
            if process.isRunning && input != nil && output != nil {
                return
            }
            terminate()
        }
        guard let executable = Bundle.main.executableURL else { throw UsageIndexError.sourceChanged }
        let child = Process()
        child.executableURL = executable
        child.arguments = ["--warehouse-parse-helper"]
        let incoming = Pipe(), outgoing = Pipe()
        child.standardInput = incoming
        child.standardOutput = outgoing
        child.standardError = FileHandle.nullDevice
        do {
            try child.run()
        } catch {
            try? incoming.fileHandleForReading.close()
            try? incoming.fileHandleForWriting.close()
            try? outgoing.fileHandleForReading.close()
            try? outgoing.fileHandleForWriting.close()
            throw UsageIndexError.sourceChanged
        }
        try? incoming.fileHandleForReading.close()
        try? outgoing.fileHandleForWriting.close()
        process = child
        input = incoming.fileHandleForWriting
        output = outgoing.fileHandleForReading
        ownsGroup = false
        guard fcntl(incoming.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else {
            terminate(); throw UsageIndexError.sourceChanged
        }
        for handle in [input, output].compactMap({ $0 }) {
            let fd = handle.fileDescriptor
            let flags = fcntl(fd, F_GETFL)
            guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
                terminate(); throw UsageIndexError.sourceChanged
            }
        }
    }

    private func terminate() {
        let proc = process
        process = nil
        if let proc, proc.isRunning {
            let pid = proc.processIdentifier
            if getpgid(pid) == pid { ownsGroup = true }
            if ownsGroup { _ = Darwin.kill(-pid, SIGKILL) }
            else { _ = Darwin.kill(pid, SIGKILL) }
            // Reap briefly so immediate start() never races with an asynchronously dying child.
            let deadline = ProcessInfo.processInfo.systemUptime + 0.2
            var status: Int32 = 0
            while ProcessInfo.processInfo.systemUptime < deadline {
                let waited = Darwin.waitpid(pid, &status, WNOHANG)
                if waited == pid || (waited < 0 && errno == ECHILD) || !proc.isRunning {
                    break
                }
                usleep(2_000)
            }
        }
        try? input?.close(); try? output?.close()
        input = nil; output = nil
        ownsGroup = false
    }

    // MARK: - Child Process Entrypoint & Direct Synchronous Runner (also used in unit self-tests)

    static func runChild() -> Int32 {
        guard setpgid(0, 0) == 0 || getpgrp() == getpid() else { return 2 }
        var pending = Data()
        do {
            var incoming = [UInt8](repeating: 0, count: 32 * 1024)
            while true {
                let count = Darwin.read(STDIN_FILENO, &incoming, incoming.count)
                if count == 0 { break }
                if count < 0 { if errno == EINTR { continue }; return 1 }
                pending.append(contentsOf: incoming.prefix(count))
                while let newline = pending.firstIndex(of: 10) {
                    let length = pending.distance(from: pending.startIndex, to: newline)
                    guard length <= maximumFrame else { return 2 }
                    try autoreleasepool {
                        let req = try JSONDecoder().decode(WarehouseParseRequest.self, from: pending.prefix(length))
                        pending.removeSubrange(pending.startIndex...newline)
                        do {
                            let res = try executeInProcess(req)
                            try sendResponse(id: req.id, response: res)
                        } catch let err as UsageIndexError {
                            try sendError(id: req.id, code: err.rawValue)
                        } catch {
                            try sendError(id: req.id, code: UsageIndexError.databaseFailure.rawValue)
                        }
                    }
                }
                guard pending.count <= maximumFrame else { return 2 }
            }
            return 0
        } catch {
            return 1
        }
    }

    static func executeInProcess(_ request: WarehouseParseRequest) throws -> WarehouseParseResponse {
        guard request.rawLocator.utf8.count <= 16384, request.id.utf8.count <= 128 else {
            throw UsageIndexError.resourceLimited
        }
        let originalURL = URL(fileURLWithPath: request.rawLocator)
        let preparedURL: URL
        do {
            preparedURL = try UsageSourceAccess.prepare(originalURL)
        } catch let err as UsageIndexError {
            switch err {
            case .sourceMissing:
                return .simple(.missing)
            case .sourceFormatUnsupported, .resourceLimited, .sourceUnreadable, .diskFull:
                return .simple(.corruptOrOversized)
            default:
                throw err
            }
        }

        let resolvedFormat = UsageSourceAccess.isCompressedDecoded(preparedURL) ? "zst" : "jsonl"
        let targetEnd: UInt64
        let modifiedSec: Int64
        let modifiedNsec: Int64
        do {
            let fd = UsageSourceAccess.open(preparedURL)
            guard fd >= 0 else { throw UsageIndexError.sourceMissing }
            defer { Darwin.close(fd) }
            var st = stat()
            guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size >= 0 else {
                throw UsageIndexError.sourceUnreadable
            }
            targetEnd = UInt64(st.st_size)
            if let decodedIdentity = UsageSourceAccess.identity(preparedURL) {
                modifiedSec = decodedIdentity.1
                modifiedNsec = decodedIdentity.2
            } else {
                modifiedSec = Int64(st.st_mtimespec.tv_sec)
                modifiedNsec = Int64(st.st_mtimespec.tv_nsec)
            }
        }

        // Format switch & prefix integrity verification (preserves UsageFileStamp protection)
        let effectiveRebuild = request.forceRebuild
        if !effectiveRebuild, let prev = request.previousStamp {
            if targetEnd < request.startLogicalOffset {
                return .simple(.requiresRebuild, format: resolvedFormat)
            }
            let prefixStamp = try UsageFileStamp.capture(url: preparedURL, committedOffset: request.startLogicalOffset)
            if request.expectedFormat == "jsonl" && resolvedFormat == "zst" {
                guard prev.validatesContentPrefix(of: prefixStamp) else {
                    return .simple(.requiresRebuild, format: resolvedFormat)
                }
                if targetEnd == request.startLogicalOffset {
                    try UsageSourceAccess.verify(preparedURL)
                    return .simple(.formatSwitchedNoChange, format: resolvedFormat, stamp: prefixStamp,
                                   offset: request.startLogicalOffset, parserStateJSON: request.parserStateJSON,
                                   reachedEOF: true,
                                   forkPrefixTokens: request.forkPrefixTokens,
                                   forkPrefixInferences: request.forkPrefixInferences,
                                   tokenPrefixLocked: request.tokenPrefixLocked,
                                   inferencePrefixLocked: request.inferencePrefixLocked)
                }
            } else {
                guard prev.validatesPrefix(of: prefixStamp) else {
                    return .simple(.requiresRebuild, format: resolvedFormat)
                }
                if prev.size == prefixStamp.size && (prev.modifiedSeconds != prefixStamp.modifiedSeconds
                    || prev.modifiedNanoseconds != prefixStamp.modifiedNanoseconds) {
                    return .simple(.requiresRebuild, format: resolvedFormat)
                }
                if targetEnd == request.startLogicalOffset {
                    try UsageSourceAccess.verify(preparedURL)
                    return .simple(.appended, format: resolvedFormat, stamp: prefixStamp,
                                   offset: request.startLogicalOffset, parserStateJSON: request.parserStateJSON,
                                   reachedEOF: true,
                                   forkPrefixTokens: request.forkPrefixTokens,
                                   forkPrefixInferences: request.forkPrefixInferences,
                                   tokenPrefixLocked: request.tokenPrefixLocked,
                                   inferencePrefixLocked: request.inferencePrefixLocked)
                }
            }
        }

        let startOffset: UInt64 = effectiveRebuild ? 0 : request.startLogicalOffset
        if targetEnd == 0 && startOffset == 0 {
            try UsageSourceAccess.verify(preparedURL)
            let emptyStamp = try UsageFileStamp.capture(url: preparedURL, committedOffset: 0)
            return .simple(.appended, format: resolvedFormat, stamp: emptyStamp, offset: 0,
                           parserStateJSON: request.parserStateJSON, reachedEOF: true,
                           forkPrefixTokens: request.forkPrefixTokens,
                           forkPrefixInferences: request.forkPrefixInferences,
                           tokenPrefixLocked: request.tokenPrefixLocked,
                           inferencePrefixLocked: request.inferencePrefixLocked)
        }

        if request.runtime == "codex" {
            return try parseCodexBatch(
                request: request, preparedURL: preparedURL, resolvedFormat: resolvedFormat,
                targetEnd: targetEnd, effectiveRebuild: effectiveRebuild
            )
        } else if request.runtime == "claude-code" {
            return try parseClaudeBatch(
                request: request, preparedURL: preparedURL, resolvedFormat: resolvedFormat,
                targetEnd: targetEnd, modifiedSec: modifiedSec, modifiedNsec: modifiedNsec,
                effectiveRebuild: effectiveRebuild
            )
        } else if request.runtime == "antigravity" {
            return try parseAntigravityBatch(
                request: request, preparedURL: preparedURL, resolvedFormat: resolvedFormat,
                targetEnd: targetEnd, effectiveRebuild: effectiveRebuild
            )
        } else {
            throw UsageIndexError.cacheInvalid
        }
    }

    // MARK: - Codex Single-Pass Parse & Pre-Aggregation

    private static func parseCodexBatch(
        request: WarehouseParseRequest,
        preparedURL: URL,
        resolvedFormat: String,
        targetEnd: UInt64,
        effectiveRebuild: Bool
    ) throws -> WarehouseParseResponse {
        var checkpoint: CodexIndexCheckpoint
        if effectiveRebuild || request.parserStateJSON.isEmpty || request.parserStateJSON == "{}" {
            checkpoint = CodexIndexCheckpoint()
            checkpoint.cursor.offset = 0
        } else {
            checkpoint = (try? JSONDecoder().decode(CodexIndexCheckpoint.self, from: Data(request.parserStateJSON.utf8)))
                ?? CodexIndexCheckpoint()
            checkpoint.cursor.offset = request.startLogicalOffset
        }

        let batch = try UsageStreamParser.readCodex(
            url: preparedURL, targetEnd: targetEnd, checkpoint: checkpoint, maximumLines: 1000
        )

        // Defer before writing any buckets if a newly discovered fork parent wasn't checked yet (R2-P1-3).
        if let foundParent = batch.checkpoint.forkedFromID, !foundParent.isEmpty,
           foundParent != request.knownParentLogicalID {
            try UsageSourceAccess.verify(preparedURL)
            return .simple(.deferredForParent, format: resolvedFormat, discoveredParent: foundParent)
        }

        var nextCheckpoint = batch.checkpoint
        var openTurns = nextCheckpoint.openTurns ?? BoundedOpenTurns()
        let sourceMeta = UsageSourceMetadata(
            model: request.threadModel,
            project: request.projectPath,
            parentLogicalID: nextCheckpoint.forkedFromID,
            createdAt: request.createdAtSec > 0 ? request.createdAtSec : nil,
            sourceKind: request.sourceKind,
            automationID: request.automationID
        )
        let now = Date()
        var intervals: [WarehouseLeadershipInterval] = []
        for turn in batch.turnEvents {
            if turn.isStart {
                openTurns.recordStart(turnID: turn.turnID, at: turn.date.timeIntervalSince1970)
            } else {
                let start = openTurns.consumeStart(turnID: turn.turnID)
                if let iv = UsageLeadershipAdapter.interval(
                    event: turn, start: start, logicalID: request.logicalID, metadata: sourceMeta, now: now
                ) {
                    let endMs = Int64(iv.endAt.timeIntervalSince1970 * 1000)
                    let startMs = Int64(iv.startAt.timeIntervalSince1970 * 1000)
                    if endMs >= request.detailCutoffMs && endMs > startMs {
                        intervals.append(WarehouseLeadershipInterval(
                            intervalUID: iv.id,
                            runtime: "codex",
                            workerID: iv.workerID,
                            workerKind: iv.workerKind.rawValue,
                            projectKey: iv.projectID,
                            projectName: request.projectName,
                            startMs: startMs,
                            endMs: endMs,
                            quality: iv.quality == .fact ? "fact" : "derived",
                            isAutonomous: iv.isAutonomous
                        ))
                    }
                }
            }
        }
        nextCheckpoint.openTurns = openTurns.entries.isEmpty ? nil : openTurns

        // Token stream: raw hashes + independent Fork lock + 15m bucket pre-aggregation with billable clamp
        var rawTokenHashes = Data(capacity: batch.deltas.count * 16)
        var tokenPrefix = request.forkPrefixTokens
        var tokenLocked = request.tokenPrefixLocked
        var tokenIdx = request.startTokenIndex
        let pricing = ModelPricingCatalog.shared

        struct BucketKey: Hashable {
            let bucket: Int64
            let model: String
            let tier: String
            let isLong: Bool
            let projectKey: String
        }
        var usageMap: [BucketKey: WarehouseUsageBucketDelta] = [:]

        for delta in batch.deltas {
            let hash16 = delta.eventIdentity.encoded16Bytes()
            rawTokenHashes.append(hash16)
            var skip = false
            if !tokenLocked && request.parentTotalTokenCount > 0 {
                if let parentHash = slice16(request.parentTokenHashesWindow, index: tokenIdx - request.startTokenIndex) {
                    if hash16 == parentHash {
                        skip = true
                        tokenPrefix = tokenIdx + 1
                    } else {
                        tokenLocked = true // True content divergence: safe to permanently lock
                    }
                }
                // Note: if tokenIdx >= parentTotalTokenCount, parent stream ended — NEVER lock!
            }
            tokenIdx += 1
            if skip { continue }

            let effectiveModel = normalizedModelName(delta.model ?? request.threadModel)
            let tier = normalizedServiceTier(delta.serviceTier)
            let price = pricing.price(for: effectiveModel)
            let input = max(0, delta.tokens.inputTokens)
            let billableCached = min(input, max(0, delta.tokens.cachedInputTokens))
            let billableWrite = min(input - billableCached, max(0, delta.tokens.cacheWriteInputTokens))
            let isLong = price.longContextThreshold.map { input > $0 } ?? false
            let occurredMs = Int64(delta.date.timeIntervalSince1970 * 1000)
            let bucket15m = floorDiv(occurredMs, 900_000)

            let key = BucketKey(bucket: bucket15m, model: effectiveModel, tier: tier, isLong: isLong, projectKey: request.projectKey)
            if var existing = usageMap[key] {
                existing.inputTokens += delta.tokens.inputTokens
                existing.cachedInputTokens += delta.tokens.cachedInputTokens
                existing.cacheWriteTokens += delta.tokens.cacheWriteInputTokens
                existing.outputTokens += delta.tokens.outputTokens
                existing.reasoningOutputTokens += delta.tokens.reasoningOutputTokens
                existing.totalTokens += delta.tokens.totalTokens
                existing.billableCachedTokens += billableCached
                existing.billableCacheWriteTokens += billableWrite
                existing.eventCount += 1
                existing.lastActiveMs = max(existing.lastActiveMs, occurredMs)
                usageMap[key] = existing
            } else {
                usageMap[key] = WarehouseUsageBucketDelta(
                    utc15mBucket: bucket15m,
                    model: effectiveModel,
                    serviceTier: tier,
                    isLongContext: isLong,
                    projectKey: request.projectKey,
                    projectName: request.projectName,
                    inputTokens: delta.tokens.inputTokens,
                    cachedInputTokens: delta.tokens.cachedInputTokens,
                    cacheWriteTokens: delta.tokens.cacheWriteInputTokens,
                    outputTokens: delta.tokens.outputTokens,
                    reasoningOutputTokens: delta.tokens.reasoningOutputTokens,
                    totalTokens: delta.tokens.totalTokens,
                    billableCachedTokens: billableCached,
                    billableCacheWriteTokens: billableWrite,
                    eventCount: 1,
                    lastActiveMs: occurredMs
                )
            }
        }

        // Inference stream: independent Fork lock + 35d bounded DWD + global minInferenceCompletedMs
        var rawInfHashes = Data(capacity: batch.inferenceSamples.count * 16)
        var infPrefix = request.forkPrefixInferences
        var infLocked = request.inferencePrefixLocked
        var infIdx = request.startInferenceIndex
        var compactInferences: [WarehouseInferenceSample] = []
        var minInfMs: Int64?

        for sample in batch.inferenceSamples {
            let hash16 = sample.eventIdentity.encoded16Bytes()
            rawInfHashes.append(hash16)
            var skip = false
            if !infLocked && request.parentTotalInferenceCount > 0 {
                if let parentHash = slice16(request.parentInferenceHashesWindow, index: infIdx - request.startInferenceIndex) {
                    if hash16 == parentHash {
                        skip = true
                        infPrefix = infIdx + 1
                    } else {
                        infLocked = true
                    }
                }
            }
            let seq = infIdx
            infIdx += 1
            if skip { continue }

            guard sample.durationSeconds >= modelInferenceMinimumCallDurationSeconds,
                  sample.outputTokens > 0 else { continue }
            let completedMs = Int64(sample.completedAt.timeIntervalSince1970 * 1000)
            minInfMs = minInfMs.map { min($0, completedMs) } ?? completedMs
            if completedMs >= request.detailCutoffMs {
                let safeInput = max(0, sample.inputTokens)
                let safeCached = min(max(0, sample.cachedInputTokens), safeInput)
                compactInferences.append(WarehouseInferenceSample(
                    seq: seq,
                    completedAtMs: completedMs,
                    model: sample.model,
                    effort: sample.effort,
                    durationMs: max(100, Int64((sample.durationSeconds * 1000).rounded())),
                    outputTokens: sample.outputTokens,
                    reasoningTokens: max(0, sample.reasoningOutputTokens),
                    inputTokens: safeInput,
                    cachedInputTokens: safeCached
                ))
            }
        }

        // Tool & Skill deltas
        var tsList: [WarehouseToolSkillDelta] = []
        let fallbackLastMs = usageMap.values.map(\.lastActiveMs).max() ?? Int64(now.timeIntervalSince1970 * 1000)
        for (name, count) in batch.toolCalls where count > 0 {
            tsList.append(WarehouseToolSkillDelta(
                itemKind: "tool", itemKey: name, displayName: name,
                sourceLabel: toolCategory(for: name), skillPath: nil,
                callCount: count, lastSeenMs: fallbackLastMs
            ))
        }
        var skillMap: [String: WarehouseToolSkillDelta] = [:]
        for load in batch.skillLoads {
            let ms = Int64((load.date ?? now).timeIntervalSince1970 * 1000)
            if var cur = skillMap[load.path] {
                cur.callCount += 1
                cur.lastSeenMs = max(cur.lastSeenMs, ms)
                skillMap[load.path] = cur
            } else {
                skillMap[load.path] = WarehouseToolSkillDelta(
                    itemKind: "skill", itemKey: load.path, displayName: skillName(from: load.path),
                    sourceLabel: skillSourceLabel(from: load.path), skillPath: load.path,
                    callCount: 1, lastSeenMs: ms
                )
            }
        }
        tsList.append(contentsOf: skillMap.values)

        try UsageSourceAccess.verify(preparedURL)
        let finalStamp = try UsageFileStamp.capture(url: preparedURL, committedOffset: nextCheckpoint.cursor.offset)
        let stateData = try JSONEncoder().encode(nextCheckpoint)
        guard stateData.count <= 256 * 1024 else { throw UsageIndexError.resourceLimited }

        return WarehouseParseResponse(
            disposition: .appended,
            resolvedFormat: resolvedFormat,
            nextStamp: finalStamp,
            nextLogicalOffset: nextCheckpoint.cursor.offset,
            reachedEOF: batch.reachedTarget && !batch.awaitingNewline,
            awaitingNewline: batch.awaitingNewline,
            nextParserStateJSON: String(decoding: stateData, as: UTF8.self),
            discoveredParentLogicalID: nextCheckpoint.forkedFromID,
            readBytes: batch.readBytes,
            codexUsageDeltas: Array(usageMap.values),
            claudeMessageDeltas: [],
            toolSkillDeltas: tsList,
            inferenceSamples: compactInferences,
            leadershipIntervals: intervals,
            minInferenceCompletedMs: minInfMs,
            rawTokenHashesAppended: rawTokenHashes,
            rawInferenceHashesAppended: rawInfHashes,
            rawTokenEventsInBatch: batch.deltas.count,
            rawInferenceEventsInBatch: batch.inferenceSamples.count,
            sawTokenEvent: nextCheckpoint.sawTokenEvent,
            nextTokenPrefix: tokenPrefix,
            nextInferencePrefix: infPrefix,
            nextTokenPrefixLocked: tokenLocked,
            nextInferencePrefixLocked: infLocked
        )
    }

    // MARK: - Claude Single-Pass Parse (Per-Message Return for Exact Cross-File Dedup)

    private static func parseClaudeBatch(
        request: WarehouseParseRequest,
        preparedURL: URL,
        resolvedFormat: String,
        targetEnd: UInt64,
        modifiedSec: Int64,
        modifiedNsec: Int64,
        effectiveRebuild: Bool
    ) throws -> WarehouseParseResponse {
        var checkpoint: ClaudeIndexCheckpoint
        if effectiveRebuild || request.parserStateJSON.isEmpty || request.parserStateJSON == "{}" {
            checkpoint = ClaudeIndexCheckpoint()
            checkpoint.cursor.offset = 0
        } else {
            checkpoint = (try? JSONDecoder().decode(ClaudeIndexCheckpoint.self, from: Data(request.parserStateJSON.utf8)))
                ?? ClaudeIndexCheckpoint()
            if checkpoint.usedFallbackTimestamp, let prev = request.previousStamp,
               prev.modifiedSeconds != modifiedSec || prev.modifiedNanoseconds != modifiedNsec {
                return .simple(.requiresRebuild, format: resolvedFormat)
            }
            checkpoint.cursor.offset = request.startLogicalOffset
        }

        let modDate = Date(timeIntervalSince1970: Double(modifiedSec) + Double(modifiedNsec) / 1_000_000_000)
        let parsed = try ClaudeIncrementalAdapter.read(
            url: preparedURL, targetEnd: targetEnd, checkpoint: checkpoint,
            modificationDate: modDate, maximumLines: 400
        )

        let pricing = ModelPricingCatalog.shared
        var msgDeltas: [WarehouseClaudeMessageDelta] = []
        for (idx, delta) in parsed.deltas.enumerated() {
            let msgKey = delta.messageId.map { "message:\($0)" }
                ?? "line:\(request.startLogicalOffset):\(idx)"
            let effectiveModel = normalizedModelName(delta.model)
            let tier = normalizedServiceTier(delta.serviceTier)
            let price = pricing.price(for: effectiveModel)
            let input = max(0, delta.tokens.inputTokens)
            let billableCached = min(input, max(0, delta.tokens.cachedInputTokens))
            let billableWrite = min(input - billableCached, max(0, delta.tokens.cacheWriteInputTokens))
            let billableWrite1h = min(billableWrite, max(0, delta.tokens.cacheWrite1hInputTokens))
            let isLong = price.longContextThreshold.map { input > $0 } ?? false
            let occurredMs = Int64(delta.date.timeIntervalSince1970 * 1000)
            let bucket15m = floorDiv(occurredMs, 900_000)
            let projPath = delta.projectPath.isEmpty ? "Claude Code" : delta.projectPath
            let projKey = UsageLeadershipAdapter.projectID(runtime: "claude-code", path: delta.projectPath)
            let projName = delta.projectPath.isEmpty ? "Claude Code" : URL(fileURLWithPath: projPath).lastPathComponent

            msgDeltas.append(WarehouseClaudeMessageDelta(
                messageKey: msgKey,
                bucket: WarehouseUsageBucketDelta(
                    utc15mBucket: bucket15m,
                    model: effectiveModel,
                    serviceTier: tier,
                    isLongContext: isLong,
                    projectKey: projKey,
                    projectName: projName,
                    inputTokens: delta.tokens.inputTokens,
                    cachedInputTokens: delta.tokens.cachedInputTokens,
                    cacheWriteTokens: delta.tokens.cacheWriteInputTokens,
                    outputTokens: delta.tokens.outputTokens,
                    reasoningOutputTokens: delta.tokens.reasoningOutputTokens,
                    totalTokens: delta.tokens.totalTokens,
                    billableCachedTokens: billableCached,
                    billableCacheWriteTokens: billableWrite,
                    billableCacheWrite1hTokens: billableWrite1h,
                    eventCount: 1,
                    lastActiveMs: occurredMs
                )
            ))
        }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        var tsList: [WarehouseToolSkillDelta] = []
        for (name, count) in parsed.tools where count > 0 {
            tsList.append(WarehouseToolSkillDelta(
                itemKind: "tool", itemKey: name, displayName: name,
                sourceLabel: claudeToolCategory(for: name), skillPath: nil,
                callCount: count, lastSeenMs: nowMs
            ))
        }
        var skillMap: [String: WarehouseToolSkillDelta] = [:]
        for load in parsed.skills {
            let key = load.path ?? "claude-skill:\(load.name)"
            let ms = Int64((load.date ?? modDate).timeIntervalSince1970 * 1000)
            if var cur = skillMap[key] {
                cur.callCount += 1
                cur.lastSeenMs = max(cur.lastSeenMs, ms)
                skillMap[key] = cur
            } else {
                skillMap[key] = WarehouseToolSkillDelta(
                    itemKind: "skill", itemKey: key, displayName: load.name,
                    sourceLabel: "Claude Code transcript", skillPath: load.path,
                    callCount: 1, lastSeenMs: ms
                )
            }
        }
        tsList.append(contentsOf: skillMap.values)

        var intervals: [WarehouseLeadershipInterval] = []
        for iv in parsed.intervals {
            let startMs = Int64(iv.startAt.timeIntervalSince1970 * 1000)
            let endMs = Int64(iv.endAt.timeIntervalSince1970 * 1000)
            guard endMs >= request.detailCutoffMs, endMs > startMs else { continue }
            let projName = parsed.checkpoint.leaderProject.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0).lastPathComponent } ?? "Claude Code"
            intervals.append(WarehouseLeadershipInterval(
                intervalUID: iv.id,
                runtime: "claude-code",
                workerID: iv.workerID,
                workerKind: iv.workerKind.rawValue,
                projectKey: iv.projectID,
                projectName: projName,
                startMs: startMs,
                endMs: endMs,
                quality: iv.quality == .fact ? "fact" : "derived",
                isAutonomous: iv.isAutonomous
            ))
        }

        try UsageSourceAccess.verify(preparedURL)
        let finalStamp = try UsageFileStamp.capture(url: preparedURL, committedOffset: parsed.checkpoint.cursor.offset)
        let stateData = try JSONEncoder().encode(parsed.checkpoint)
        guard stateData.count <= 256 * 1024 else { throw UsageIndexError.resourceLimited }

        return WarehouseParseResponse(
            disposition: .appended,
            resolvedFormat: resolvedFormat,
            nextStamp: finalStamp,
            nextLogicalOffset: parsed.checkpoint.cursor.offset,
            reachedEOF: parsed.reachedTarget && !parsed.awaitingNewline,
            awaitingNewline: parsed.awaitingNewline,
            nextParserStateJSON: String(decoding: stateData, as: UTF8.self),
            discoveredParentLogicalID: nil,
            readBytes: parsed.readBytes,
            codexUsageDeltas: [],
            claudeMessageDeltas: msgDeltas,
            toolSkillDeltas: tsList,
            inferenceSamples: [],
            leadershipIntervals: intervals,
            minInferenceCompletedMs: nil,
            rawTokenHashesAppended: Data(),
            rawInferenceHashesAppended: Data(),
            rawTokenEventsInBatch: msgDeltas.count,
            rawInferenceEventsInBatch: 0,
            sawTokenEvent: !msgDeltas.isEmpty,
            nextTokenPrefix: 0,
            nextInferencePrefix: 0,
            nextTokenPrefixLocked: false,
            nextInferencePrefixLocked: false
        )
    }

    // MARK: - Antigravity Single-Pass Incremental Parse

    private struct AntigravityParserState: Codable {
        var cursor = UsageStreamCursor()
        var openTurnStartMs: Int64?
        var openTurnLastStepMs: Int64?
        var subagentFirstMs: Int64?
        var subagentLastMs: Int64?
    }

    private static let agyMaxStepGapMs: Int64 = 10 * 60 * 1_000
    private static let agyMaxMainSpanMs: Int64 = 2 * 3_600 * 1_000
    private static let agyMaxSubagentSpanMs: Int64 = 4 * 3_600 * 1_000
    private static let agyMinSpanMs: Int64 = 1_000

    private static func parseAntigravityBatch(
        request: WarehouseParseRequest,
        preparedURL: URL,
        resolvedFormat: String,
        targetEnd: UInt64,
        effectiveRebuild: Bool
    ) throws -> WarehouseParseResponse {
        var state: AntigravityParserState
        if effectiveRebuild || request.parserStateJSON.isEmpty || request.parserStateJSON == "{}" {
            state = AntigravityParserState()
            state.cursor.offset = 0
        } else {
            state = (try? JSONDecoder().decode(AntigravityParserState.self, from: Data(request.parserStateJSON.utf8)))
                ?? AntigravityParserState()
            state.cursor.offset = request.startLogicalOffset
        }

        struct BucketKey: Hashable {
            let utc15mBucket: Int64
            let model: String
            let isLongContext: Bool
        }
        var usageMap: [BucketKey: WarehouseUsageBucketDelta] = [:]
        var toolSkillMap: [String: WarehouseToolSkillDelta] = [:]
        var leadershipByUID: [String: WarehouseLeadershipInterval] = [:]
        var sawTokenEvent = false
        var rawTokenEvents = 0

        let isSubagent = request.sourceKind == "subagent"
        let workerKind = isSubagent ? "subagent" : "main"
        let workerID = "antigravity:\(workerKind):\(request.logicalID)"
        let pricing = ModelPricingCatalog.shared

        func emitMainSpan(startMs: Int64, endMs: Int64) {
            let clampedEnd = min(endMs, startMs + agyMaxMainSpanMs)
            guard clampedEnd >= request.detailCutoffMs, clampedEnd - startMs >= agyMinSpanMs else { return }
            let uid = "agy:\(request.logicalID):turn:\(startMs)"
            leadershipByUID[uid] = WarehouseLeadershipInterval(
                intervalUID: uid,
                runtime: "antigravity",
                workerID: workerID,
                workerKind: "main",
                projectKey: request.projectKey,
                projectName: request.projectName,
                startMs: startMs,
                endMs: clampedEnd,
                quality: "derived",
                isAutonomous: false
            )
        }

        let batch = try UsageStreamParser.read(
            url: preparedURL,
            targetEnd: targetEnd,
            cursor: state.cursor,
            maximumLines: 400,
            projectLargeJSON: false
        ) { lineData, _ in
            guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let type = obj["type"] as? String else { return }
            let createdMs = (obj["created_at"] as? String).flatMap(AntigravityDateParser.parseEpochMs)

            // 1. Disjoint Token accounting: input_tokens (uncached) + cache_read_tokens (cached)
            if type == "PLANNER_RESPONSE" || type == "CHECKPOINT", let tsMs = createdMs {
                let uncached = max(Int64(0), (obj["input_tokens"] as? NSNumber)?.int64Value ?? 0)
                let cached = max(Int64(0), (obj["cache_read_tokens"] as? NSNumber)?.int64Value ?? 0)
                let output = max(Int64(0), (obj["output_tokens"] as? NSNumber)?.int64Value ?? 0)
                let totalInput = uncached + cached
                let totalTokens = totalInput + output
                if totalTokens > 0 {
                    sawTokenEvent = true
                    rawTokenEvents += 1
                    let model = (type == "PLANNER_RESPONSE")
                        ? AntigravityModelNormalizer.normalize(obj["model"] as? String)
                        : ""
                    let bucket = floorDiv(tsMs, 900_000)
                    let price = pricing.price(for: model.isEmpty ? nil : model)
                    let isLong = price.longContextThreshold.map { totalInput > $0 } ?? false
                    let bk = BucketKey(utc15mBucket: bucket, model: model, isLongContext: isLong)
                    var delta = usageMap[bk] ?? WarehouseUsageBucketDelta(
                        utc15mBucket: bucket,
                        model: model,
                        serviceTier: "default",
                        isLongContext: isLong,
                        projectKey: request.projectKey,
                        projectName: request.projectName,
                        inputTokens: 0,
                        cachedInputTokens: 0,
                        cacheWriteTokens: 0,
                        outputTokens: 0,
                        reasoningOutputTokens: 0,
                        totalTokens: 0,
                        billableCachedTokens: 0,
                        billableCacheWriteTokens: 0,
                        eventCount: 0,
                        lastActiveMs: 0
                    )
                    delta.inputTokens += totalInput
                    delta.cachedInputTokens += cached
                    delta.billableCachedTokens += cached
                    delta.outputTokens += output
                    delta.totalTokens += totalTokens
                    delta.eventCount += 1
                    delta.lastActiveMs = max(delta.lastActiveMs, tsMs)
                    usageMap[bk] = delta
                }
            }

            // 2. Sanitized tool names & SKILL.md reads (never persist prompts/args/thinking)
            if type == "PLANNER_RESPONSE", let toolCalls = obj["tool_calls"] as? [[String: Any]] {
                let tsMs = createdMs ?? 0
                for call in toolCalls {
                    guard let name = (call["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !name.isEmpty else { continue }
                    let toolKey = "tool:\(name)"
                    var td = toolSkillMap[toolKey] ?? WarehouseToolSkillDelta(
                        itemKind: "tool",
                        itemKey: name,
                        displayName: name,
                        sourceLabel: antigravityToolCategory(for: name),
                        skillPath: nil,
                        callCount: 0,
                        lastSeenMs: 0
                    )
                    td.callCount += 1
                    td.lastSeenMs = max(td.lastSeenMs, tsMs)
                    toolSkillMap[toolKey] = td

                    if let args = call["args"] as? [String: Any],
                       let skill = AntigravitySkillPathParser.extract(toolName: name, args: args) {
                        let skillKey = "skill:\(skill.path)"
                        var sd = toolSkillMap[skillKey] ?? WarehouseToolSkillDelta(
                            itemKind: "skill",
                            itemKey: skill.path,
                            displayName: skill.name,
                            sourceLabel: skill.sourceLabel,
                            skillPath: skill.path,
                            callCount: 0,
                            lastSeenMs: 0
                        )
                        sd.callCount += 1
                        sd.lastSeenMs = max(sd.lastSeenMs, tsMs)
                        toolSkillMap[skillKey] = sd
                    }
                }
            }

            // 3. Derived AI Leadership intervals with 10-min step-gap split
            if let tsMs = createdMs {
                if isSubagent {
                    state.subagentFirstMs = state.subagentFirstMs.map { min($0, tsMs) } ?? tsMs
                    state.subagentLastMs = state.subagentLastMs.map { max($0, tsMs) } ?? tsMs
                } else if type == "USER_INPUT" {
                    if let s = state.openTurnStartMs, let e = state.openTurnLastStepMs {
                        emitMainSpan(startMs: s, endMs: e)
                    }
                    state.openTurnStartMs = tsMs
                    state.openTurnLastStepMs = tsMs
                } else if type == "PLANNER_RESPONSE" || type == "GENERIC" || type == "CHECKPOINT" {
                    if let s = state.openTurnStartMs, let last = state.openTurnLastStepMs {
                        if tsMs >= last {
                            if tsMs - last > agyMaxStepGapMs {
                                emitMainSpan(startMs: s, endMs: last)
                                state.openTurnStartMs = tsMs
                                state.openTurnLastStepMs = tsMs
                            } else {
                                state.openTurnLastStepMs = tsMs
                            }
                        }
                    }
                }
            }
        }

        state.cursor = batch.cursor

        if isSubagent, let s = state.subagentFirstMs, let e = state.subagentLastMs {
            let clampedEnd = min(e, s + agyMaxSubagentSpanMs)
            if clampedEnd >= request.detailCutoffMs, clampedEnd - s >= agyMinSpanMs {
                let uid = "agy:\(request.logicalID):lifecycle"
                leadershipByUID[uid] = WarehouseLeadershipInterval(
                    intervalUID: uid,
                    runtime: "antigravity",
                    workerID: workerID,
                    workerKind: "subagent",
                    projectKey: request.projectKey,
                    projectName: request.projectName,
                    startMs: s,
                    endMs: clampedEnd,
                    quality: "derived",
                    isAutonomous: true
                )
            }
        } else if let s = state.openTurnStartMs, let e = state.openTurnLastStepMs {
            emitMainSpan(startMs: s, endMs: e)
        }

        let stateData = try JSONEncoder().encode(state)
        guard stateData.count <= 256 * 1024 else { throw UsageIndexError.resourceLimited }
        let nextStateJSON = String(decoding: stateData, as: UTF8.self)
        let nextStamp = try UsageFileStamp.capture(url: preparedURL, committedOffset: state.cursor.offset)
        try UsageSourceAccess.verify(preparedURL)

        return WarehouseParseResponse(
            disposition: .appended,
            resolvedFormat: resolvedFormat,
            nextStamp: nextStamp,
            nextLogicalOffset: state.cursor.offset,
            reachedEOF: batch.reachedTarget && !batch.awaitingNewline,
            awaitingNewline: batch.awaitingNewline,
            nextParserStateJSON: nextStateJSON,
            discoveredParentLogicalID: nil,
            readBytes: batch.readBytes,
            codexUsageDeltas: Array(usageMap.values),
            claudeMessageDeltas: [],
            toolSkillDeltas: Array(toolSkillMap.values),
            inferenceSamples: [],
            leadershipIntervals: Array(leadershipByUID.values),
            minInferenceCompletedMs: nil,
            rawTokenHashesAppended: Data(),
            rawInferenceHashesAppended: Data(),
            rawTokenEventsInBatch: rawTokenEvents,
            rawInferenceEventsInBatch: 0,
            sawTokenEvent: sawTokenEvent,
            nextTokenPrefix: 0,
            nextInferencePrefix: 0,
            nextTokenPrefixLocked: true,
            nextInferencePrefixLocked: true
        )
    }

    // MARK: - Helpers

    private static func slice16(_ window: Data?, index: Int) -> Data? {
        guard let window, index >= 0 else { return nil }
        let start = window.startIndex + index * 16
        let end = start + 16
        guard end <= window.endIndex else { return nil }
        return window[start..<end]
    }

    private static func floorDiv(_ a: Int64, _ b: Int64) -> Int64 {
        let q = a / b
        let r = a % b
        return (r != 0 && (a < 0) != (b < 0)) ? q - 1 : q
    }

    private static func normalizedModelName(_ raw: String?) -> String {
        raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func normalizedServiceTier(_ raw: String?) -> String {
        let t = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return t.isEmpty ? "default" : t
    }

    private static func sendResponse(id: String, response: WarehouseParseResponse) throws {
        let payload = try JSONEncoder().encode(response)
        guard payload.count <= maximumResponse else { throw UsageIndexError.resourceLimited }
        let chunkSize = 128 * 1024
        var offset = 0
        repeat {
            let end = min(offset + chunkSize, payload.count)
            let chunk = payload.subdata(in: offset..<end)
            let frame = WarehouseParseFrame(id: id, chunk: chunk, end: end == payload.count, error: nil)
            try writeFrame(frame)
            offset = end
        } while offset < payload.count
    }

    private static func sendError(id: String, code: String) throws {
        try writeFrame(WarehouseParseFrame(id: id, chunk: nil, end: true, error: code))
    }

    private static func writeFrame(_ frame: WarehouseParseFrame) throws {
        var data = try JSONEncoder().encode(frame); data.append(10)
        try data.withUnsafeBytes { buf in
            guard let base = buf.baseAddress else { return }
            var offset = 0
            while offset < data.count {
                let n = Darwin.write(STDOUT_FILENO, base.advanced(by: offset), data.count - offset)
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { throw UsageIndexError.sourceChanged }
                offset += n
            }
        }
    }
}
