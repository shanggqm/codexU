import Foundation

enum WarehouseTriggerReason: Equatable {
    case appOpen
    case manualRefresh
    case periodicTick
    case dayRollover
    case timeZoneOrPricingChanged
    case visibilityChanged(Bool)
}

/// Application-lifetime single-writer owner of `warehouse/v1/mart.sqlite`.
/// Orchestrates:
/// - T0.5 immediate pre-ingest read (<15ms, guarded by `last_hot_scan_day`)
/// - T1 P0 hot-today priority ingest (target 1-2s)
/// - T2 P1/P2 reverse-chronological backfill with milestone publications (7d / 30d / complete)
/// - T3 adaptive periodic O(1) stat polling (60s visible / 300s hidden, 0 SQLite writes when idle) + daily T+1 compaction.
final class WarehouseScheduler {
    static let shared = WarehouseScheduler()

    private let writer = DispatchQueue(label: "codexU.warehouse.writer", qos: .utility, autoreleaseFrequency: .workItem)
    private var context: RuntimeLoadContext?
    private var contextKey: String?
    private var epoch: UInt64 = 0
    private var store: WarehouseStore?
    private var worker: WarehouseIngestWorker?
    private var builder: WarehouseViewBuilder?
    private let detector = WarehouseChangeDetector()

    private var onUpdate: ((WarehouseViewPublication) -> Void)?
    private var onBatchUpdate: ((WarehouseViewBatchPublication) -> Void)?
    private var onFailure: ((UsageIndexError) -> Void)?
    private var visibleScopes: [RuntimeScope] = RuntimeScope.allCases
    private var lastPerRuntimeLocals: [RuntimeScope: LocalUsage] = [:]

    private var lastStatFingerprint = WarehouseStatFingerprint()
    private var projectPathByKey: [String: String] = [:]
    private var locatorByKey: [String: DiscoveredSourceMeta] = [:]
    private var hotQueue: [DiscoveredSourceMeta] = []
    private var backfillQueue: [DiscoveredSourceMeta] = []
    private var pendingByKey: [String: DiscoveredSourceMeta] = [:]

    private struct ViewCacheKey: Equatable {
        let dayKey: String
        let timeZoneID: String
        let forceTodayPending: Bool
        let baselineMs: Int64?
        let pricingGeneration: UInt64
    }

    private var isVisible = true
    private var pumpScheduled = false
    private var timer: DispatchSourceTimer?
    private var idleHelperReclaimWork: DispatchWorkItem?
    private var lastMilestonePublishUptime: TimeInterval = 0
    private var hotPhasePendingForToday = true
    private var lastHotScanAt: Date?
    private var pendingReconcileDay: String?
    private var publishedRuntimesWithData = Set<RuntimeScope>()
    private var pricingGeneration: UInt64 = 0
    private var cachedViewKey: ViewCacheKey?
    private var cachedRuntimePubs: [RuntimeScope: WarehouseViewPublication] = [:]
    private var cachedLeadership: (snapshot: LeadershipDashboardSnapshot?, missingSources: Int)?
    private var cachedInferenceHistory: ModelInferencePerformanceHistory?
    private var hasCachedInference = false
    private var cachedAggregateLocal: LocalUsage?
    private var cachedAggregateScopes: [RuntimeScope] = []
    private var dirtyRuntimes = Set<RuntimeScope>(RuntimeScope.allCases)
    private var dirtyInference = true
    private var dirtyLeadership = true
    private var dirtyAggregate = true
    private let convergedLock = NSLock()
    private var _convergedState = false
    private var convergedState: Bool {
        get {
            convergedLock.lock()
            defer { convergedLock.unlock() }
            return _convergedState
        }
        set {
            convergedLock.lock()
            _convergedState = newValue
            convergedLock.unlock()
        }
    }

    private let foregroundPollSeconds: Double = 60
    private let backgroundPollSeconds: Double = 300

    var isFullyConverged: Bool {
        convergedState
    }

    func subscribe(
        context: RuntimeLoadContext,
        forceHotCheck: Bool = false,
        onFailure: ((UsageIndexError) -> Void)? = nil,
        onUpdate: @escaping (WarehouseViewPublication) -> Void
    ) {
        subscribeInternal(
            context: context,
            visibleScopes: nil,
            forceHotCheck: forceHotCheck,
            onFailure: onFailure,
            onBatchUpdate: nil,
            onUpdate: onUpdate
        )
    }

    func subscribeBatch(
        context: RuntimeLoadContext,
        visibleScopes: [RuntimeScope]? = nil,
        forceHotCheck: Bool = false,
        onFailure: ((UsageIndexError) -> Void)? = nil,
        onBatchUpdate: @escaping (WarehouseViewBatchPublication) -> Void
    ) {
        subscribeInternal(
            context: context,
            visibleScopes: visibleScopes,
            forceHotCheck: forceHotCheck,
            onFailure: onFailure,
            onBatchUpdate: onBatchUpdate,
            onUpdate: nil
        )
    }

    private func subscribeInternal(
        context: RuntimeLoadContext,
        visibleScopes: [RuntimeScope]? = nil,
        forceHotCheck: Bool = false,
        onFailure: ((UsageIndexError) -> Void)? = nil,
        onBatchUpdate: ((WarehouseViewBatchPublication) -> Void)? = nil,
        onUpdate: ((WarehouseViewPublication) -> Void)? = nil
    ) {
        writer.async {
            if let visibleScopes {
                let normalized = visibleScopes.isEmpty ? RuntimeScope.allCases : visibleScopes
                self.visibleScopes = normalized
            }
            self.onBatchUpdate = onBatchUpdate
            self.onUpdate = onUpdate
            self.onFailure = onFailure
            let nextKey = context.homeDirectory.standardizedFileURL.path + "\n"
                + context.cacheDirectory.path + "\n"
                + context.statistics.resolvedIdentifier + "\n"
                + context.statistics.dayKey(for: context.now)
            let prevContext = self.context
            self.context = context

            if self.contextKey == nextKey && self.store != nil {
                // Same day & timezone: explicit refresh checks hot sources immediately; silent no-op publishes right away (P1-4).
                let mode: WarehouseDetectionMode = forceHotCheck ? .hotTodayOnly : .diffIfStatChanged
                self.runDetectAndSchedule(mode: mode, epoch: self.epoch, notifyIfIdle: true)
                return
            }

            let sameRoot = prevContext?.homeDirectory.standardizedFileURL == context.homeDirectory.standardizedFileURL
                && prevContext?.cacheDirectory == context.cacheDirectory
            self.contextKey = nextKey

            if sameRoot, self.store != nil {
                // Distinguish pure timezone switch (0 SQLite writes even across dateline, AC-07) from same-TZ day rollover (P1-3).
                let tzChanged = prevContext.map {
                    $0.statistics.resolvedIdentifier != context.statistics.resolvedIdentifier
                } ?? false
                if tzChanged {
                    self.publishViews(
                        epoch: self.epoch,
                        forceTodayPending: self.hotPhasePendingForToday,
                        baselineDate: self.hotPhasePendingForToday ? self.lastHotScanAt : nil
                    )
                    return
                }
                let dayChanged = prevContext.map {
                    $0.statistics.dayKey(for: $0.now) != context.statistics.dayKey(for: context.now)
                } ?? false
                if dayChanged {
                    self.hotPhasePendingForToday = true
                    self.publishViews(epoch: self.epoch, forceTodayPending: true, baselineDate: self.lastHotScanAt)
                    self.runDetectAndSchedule(mode: .hotTodayOnly, epoch: self.epoch, notifyIfIdle: true)
                } else {
                    self.publishViews(
                        epoch: self.epoch,
                        forceTodayPending: self.hotPhasePendingForToday,
                        baselineDate: self.hotPhasePendingForToday ? self.lastHotScanAt : nil
                    )
                }
                return
            }

            // Fresh open or root directory switch
            self.epoch &+= 1
            let activeEpoch = self.epoch
            self.teardownLocked()
            self.openAndBootstrap(context: context, epoch: activeEpoch)
        }
    }

    func trigger(_ reason: WarehouseTriggerReason) {
        writer.async {
            guard self.store != nil, let baseContext = self.context else { return }
            let live = self.liveContext(from: baseContext)
            self.context = live
            let activeEpoch = self.epoch
            switch reason {
            case .visibilityChanged(let visible):
                self.isVisible = visible
                self.rescheduleTimer(epoch: activeEpoch)
                if visible {
                    if !self.hotQueue.isEmpty || !self.backfillQueue.isEmpty {
                        self.schedulePump(epoch: activeEpoch)
                    } else {
                        self.runDetectAndSchedule(mode: .diffIfStatChanged, epoch: activeEpoch)
                    }
                } else {
                    if !self.hotQueue.isEmpty || !self.backfillQueue.isEmpty {
                        self.schedulePump(epoch: activeEpoch)
                    } else {
                        self.scheduleIdleHelperReclaimIfIdle(epoch: activeEpoch)
                    }
                }
            case .appOpen, .manualRefresh:
                self.runDetectAndSchedule(mode: .hotTodayOnly, epoch: activeEpoch, notifyIfIdle: true)
            case .dayRollover:
                self.invalidateAllViewCaches()
                self.hotPhasePendingForToday = true
                self.publishViews(epoch: activeEpoch, forceTodayPending: true, baselineDate: self.lastHotScanAt)
                self.runDetectAndSchedule(mode: .hotTodayOnly, epoch: activeEpoch, notifyIfIdle: true)
            case .timeZoneOrPricingChanged:
                self.pricingGeneration &+= 1
                self.invalidateAllViewCaches()
                self.publishViews(
                    epoch: activeEpoch,
                    forceTodayPending: self.hotPhasePendingForToday,
                    baselineDate: self.hotPhasePendingForToday ? self.lastHotScanAt : nil
                )
            case .periodicTick:
                let todayKey = live.statistics.dayKey(for: live.now)
                let lastReconcile = try? self.store?.meta("last_reconcile_day")
                let mode: WarehouseDetectionMode = (lastReconcile != todayKey && (self.isVisible || !self.convergedState))
                    ? .dailyReconcile
                    : .diffIfStatChanged
                self.runDetectAndSchedule(mode: mode, epoch: activeEpoch)
            }
        }
    }

    func setVisibleScopes(_ scopes: [RuntimeScope]) {
        writer.async {
            let normalized = scopes.isEmpty ? RuntimeScope.allCases : scopes
            guard normalized != self.visibleScopes else { return }
            self.visibleScopes = normalized
            guard self.store != nil, let builder = self.builder, let context = self.context else { return }
            self.publishAggregateOnly(
                builder: builder,
                context: context,
                epoch: self.epoch,
                forceTodayPending: self.hotPhasePendingForToday,
                baselineDate: self.hotPhasePendingForToday ? self.lastHotScanAt : nil
            )
        }
    }

    func stop(completion: (() -> Void)? = nil) {
        writer.async {
            self.epoch &+= 1
            self.contextKey = nil
            self.onUpdate = nil
            self.onBatchUpdate = nil
            self.onFailure = nil
            self.lastPerRuntimeLocals.removeAll()
            self.teardownLocked()
            completion?()
        }
    }

    /// Diagnostic action: wipes `warehouse/v1/<root>` and starts a clean reverse-chronological rebuild.
    func rebuildWarehouse(context: RuntimeLoadContext) {
        writer.async {
            self.epoch &+= 1
            let activeEpoch = self.epoch
            self.teardownLocked()
            let dir = WarehouseStore.warehouseDirectory(context: context)
            try? FileManager.default.removeItem(at: dir)
            self.context = context
            self.openAndBootstrap(context: context, epoch: activeEpoch)
        }
    }

    /// Synchronous bounded catch-up used by `--dump-json` and self-tests.
    static func runBoundedSync(
        context: RuntimeLoadContext,
        deadlineSeconds: Double = 8,
        mode: WarehouseDetectionMode = .dailyReconcile,
        aggregateScopes: [RuntimeScope] = RuntimeScope.allCases
    ) throws -> (codex: LocalUsage?, claude: LocalUsage?, antigravity: LocalUsage?, aggregate: LocalUsage?, leadership: LeadershipDashboardSnapshot?, dbBytes: Int64) {
        let dir = WarehouseStore.warehouseDirectory(context: context)
        let store = try WarehouseStore(directory: dir)
        let detector = WarehouseChangeDetector()
        let worker = WarehouseIngestWorker(store: store, detector: detector)
        defer { worker.stopHelpers() }
        let builder = WarehouseViewBuilder(store: store)
        try builder.migrateLegacyInferenceRecordingStart(home: context.homeDirectory)

        let known = try store.allCursorDigests()
        let detection = try detector.detect(context: context, previous: WarehouseStatFingerprint(), knownCursors: known, mode: mode)
        try worker.markDisappeared(detection.disappearedPKs)

        let codexDB = WarehouseChangeDetector.resolveCodexStateDB(home: context.homeDirectory)
        var locatorMap = detection.locatorByKey
        var hotQueue = detection.hotSources
        var backfillQueue = detection.backfillSources
        let deadline = ProcessInfo.processInfo.systemUptime + deadlineSeconds

        func enqueueInvalidated(_ pks: [Int64], intoHot: Bool) {
            for pk in pks {
                guard let cur = try? store.loadCursor(sourcePK: pk) else { continue }
                let k = "\(cur.runtime):\(cur.logicalID)"
                let resolved: DiscoveredSourceMeta? = locatorMap[k]
                    ?? (cur.runtime == "codex" ? codexDB.flatMap { try? detector.lookupSingleCodexThread(databaseURL: $0, logicalID: cur.logicalID) } : nil)
                guard let meta = resolved else { continue }
                locatorMap[k] = meta
                if intoHot {
                    if !hotQueue.contains(where: { $0.runtime == meta.runtime && $0.logicalID == meta.logicalID }) {
                        hotQueue.append(meta)
                    }
                } else {
                    if !backfillQueue.contains(where: { $0.runtime == meta.runtime && $0.logicalID == meta.logicalID }) {
                        backfillQueue.append(meta)
                    }
                }
            }
        }

        var processedHot = false
        while !hotQueue.isEmpty && ProcessInfo.processInfo.systemUptime < deadline {
            let meta = hotQueue.removeFirst()
            processedHot = true
            let res = try worker.processOneBatch(meta: meta, codexStateDB: codexDB, now: context.now)
            if !res.invalidatedSourcePKs.isEmpty {
                enqueueInvalidated(res.invalidatedSourcePKs, intoHot: true)
            }
            if let promoted = res.promotedParent {
                hotQueue.removeAll { $0.runtime == promoted.runtime && $0.logicalID == promoted.logicalID }
                backfillQueue.removeAll { $0.runtime == promoted.runtime && $0.logicalID == promoted.logicalID }
                hotQueue.insert(meta, at: 0)
                hotQueue.insert(promoted, at: 0)
            } else if !res.completedSource && !res.awaitingNewline {
                hotQueue.insert(meta, at: 0)
            }
        }
        let todayKey = context.statistics.dayKey(for: context.now)
        let prevHotDay = try store.meta("last_hot_scan_day")
        if hotQueue.isEmpty && (processedHot || prevHotDay != todayKey) {
            try store.setMeta("last_hot_scan_day", value: todayKey)
            try store.setMeta("last_hot_scan_at_ms", value: String(Int64(context.now.timeIntervalSince1970 * 1000)))
        }
        while !backfillQueue.isEmpty && ProcessInfo.processInfo.systemUptime < deadline {
            let meta = backfillQueue.removeFirst()
            let res = try worker.processOneBatch(meta: meta, codexStateDB: codexDB, now: context.now)
            if !res.invalidatedSourcePKs.isEmpty {
                enqueueInvalidated(res.invalidatedSourcePKs, intoHot: false)
            }
            if let promoted = res.promotedParent {
                backfillQueue.removeAll { $0.runtime == promoted.runtime && $0.logicalID == promoted.logicalID }
                backfillQueue.insert(meta, at: 0)
                backfillQueue.insert(promoted, at: 0)
            } else if !res.completedSource && !res.awaitingNewline {
                backfillQueue.insert(meta, at: 0)
            }
        }
        let prevReconcileDay = try store.meta("last_reconcile_day")
        if hotQueue.isEmpty && backfillQueue.isEmpty && detection.scanComplete && prevReconcileDay != todayKey {
            try store.setMeta("last_reconcile_day", value: todayKey)
        }
        let todayDone = (try store.meta("last_hot_scan_day")) == context.statistics.dayKey(for: context.now)
        let codex = try builder.buildLocalUsage(scope: .codex, context: context, projectPathByKey: detection.projectPathByKey, isTodayPending: !todayDone).local
        let claude = try builder.buildLocalUsage(scope: .claudeCode, context: context, projectPathByKey: detection.projectPathByKey, isTodayPending: !todayDone).local
        let antigravity = try builder.buildLocalUsage(scope: .antigravity, context: context, projectPathByKey: detection.projectPathByKey, isTodayPending: !todayDone).local
        var perRuntime: [RuntimeScope: LocalUsage] = [:]
        if let codex { perRuntime[.codex] = codex }
        if let claude { perRuntime[.claudeCode] = claude }
        if let antigravity { perRuntime[.antigravity] = antigravity }
        let aggregate = try builder.buildAggregateLocalUsage(
            scopes: aggregateScopes,
            perRuntimeLocals: perRuntime,
            context: context,
            projectPathByKey: detection.projectPathByKey,
            isTodayPending: !todayDone
        )
        let lead = try builder.buildLeadership(context: context, isTodayPending: !todayDone).snapshot
        return (codex, claude, antigravity, aggregate, lead, store.databaseByteSize())
    }

    // MARK: - Internal Lifecycle & Pump

    private func openAndBootstrap(context: RuntimeLoadContext, epoch: UInt64) {
        do {
            let dir = WarehouseStore.warehouseDirectory(context: context)
            let store = try WarehouseStore(directory: dir)
            let worker = WarehouseIngestWorker(store: store, detector: detector)
            let builder = WarehouseViewBuilder(store: store)
            self.store = store
            self.worker = worker
            self.builder = builder
            self.lastStatFingerprint = WarehouseStatFingerprint()

            try builder.migrateLegacyInferenceRecordingStart(home: context.homeDirectory)

            // Check pricing longContextThreshold signature: rate changes are free (<15ms), threshold changes trigger gentle rebuild.
            let currentThresholdSig = ModelPricingCatalog.shared.thresholdSignature
            let savedThresholdSig = try store.meta("pricing_threshold_hash")
            if let savedThresholdSig, savedThresholdSig != currentThresholdSig {
                try store.transaction {
                    try store.execute("UPDATE source_cursor SET needs_rebuild = 1, status = 'pending' WHERE status <> 'missing_preserved'")
                    try store.setMeta("pricing_threshold_hash", value: currentThresholdSig)
                }
            } else if savedThresholdSig == nil {
                try store.setMeta("pricing_threshold_hash", value: currentThresholdSig)
            }

            // T0.5: Immediately publish existing warehouse views (~15ms) guarded by `last_hot_scan_day` (R2-P1-1)
            let todayKey = context.statistics.dayKey(for: context.now)
            let lastHotDay = try store.meta("last_hot_scan_day")
            self.hotPhasePendingForToday = (lastHotDay != todayKey)
            let baselineDate: Date? = (try store.meta("last_hot_scan_at_ms")).flatMap(Int64.init).map {
                Date(timeIntervalSince1970: Double($0) / 1000.0)
            }
            self.lastHotScanAt = baselineDate
            let hasReconcileDay = (try store.meta("last_reconcile_day")) != nil
            let pendingCount = (try store.scalar("SELECT COUNT(*) FROM source_cursor WHERE status = 'pending'")) ?? 1
            self.convergedState = hasReconcileDay && pendingCount == 0
            self.publishViews(epoch: epoch, forceTodayPending: self.hotPhasePendingForToday, baselineDate: baselineDate)

            // T1: Immediately run P0 hot-today detection (<2ms) before full backfill
            self.runDetectAndSchedule(mode: .hotTodayOnly, epoch: epoch, notifyIfIdle: true)
            self.rescheduleTimer(epoch: epoch)
        } catch let err as UsageIndexError {
            reportError(err, epoch: epoch)
        } catch {
            reportError(.databaseFailure, epoch: epoch)
        }
    }

    private func liveContext(from base: RuntimeLoadContext, now: Date = Date()) -> RuntimeLoadContext {
        RuntimeLoadContext(
            now: now,
            homeDirectory: base.homeDirectory,
            cacheDirectory: base.cacheDirectory,
            statistics: StatisticsContext(preference: base.statistics.preference, now: now)
        )
    }

    private func runDetectAndSchedule(mode: WarehouseDetectionMode, epoch: UInt64, notifyIfIdle: Bool = false) {
        guard self.epoch == epoch, let store, let baseContext = self.context, let worker else { return }
        let context = liveContext(from: baseContext)
        self.context = context
        do {
            let known = try store.allCursorDigests()
            let detection = try detector.detect(
                context: context, previous: lastStatFingerprint, knownCursors: known, mode: mode
            )
            // Keep project path & source locator lookup fresh in memory without writing to SQLite
            for (k, v) in detection.projectPathByKey { projectPathByKey[k] = v }
            for (k, v) in detection.locatorByKey { locatorByKey[k] = v }

            if mode != .hotTodayOnly && detection.scanComplete {
                lastStatFingerprint = detection.newFingerprint
            }

            if !detection.disappearedPKs.isEmpty {
                try worker.markDisappeared(detection.disappearedPKs)
                invalidateAllViewCaches()
            }

            for meta in detection.hotSources {
                let key = "\(meta.runtime):\(meta.logicalID)"
                if pendingByKey[key] == nil {
                    pendingByKey[key] = meta
                    hotQueue.append(meta)
                }
            }
            for meta in detection.backfillSources {
                let key = "\(meta.runtime):\(meta.logicalID)"
                if pendingByKey[key] == nil {
                    pendingByKey[key] = meta
                    backfillQueue.append(meta)
                }
            }

            if mode == .hotTodayOnly && hotQueue.isEmpty {
                // Today had 0 changes -> only write last_hot_scan_day when still pending; otherwise avoid redundant DB writes.
                if hotPhasePendingForToday {
                    markHotTodayComplete(context: context, epoch: epoch)
                } else if notifyIfIdle {
                    publishViews(epoch: epoch, forceTodayPending: false)
                }
                // Now kick off regular diff/reconcile for any historical delta
                let todayKey = context.statistics.dayKey(for: context.now)
                let lastReconcile = try store.meta("last_reconcile_day")
                let nextMode: WarehouseDetectionMode = (lastReconcile != todayKey) ? .dailyReconcile : .diffIfStatChanged
                runDetectAndSchedule(mode: nextMode, epoch: epoch, notifyIfIdle: false)
                return
            }

            if mode == .dailyReconcile && detection.scanComplete {
                let todayKey = context.statistics.dayKey(for: context.now)
                if (try store.meta("last_reconcile_day")) != todayKey {
                    if hotQueue.isEmpty && backfillQueue.isEmpty {
                        try store.runDailyCompaction(nowMs: Int64(context.now.timeIntervalSince1970 * 1000))
                        try store.setMeta("last_reconcile_day", value: todayKey)
                        pendingReconcileDay = nil
                        invalidateAllViewCaches()
                    } else {
                        pendingReconcileDay = todayKey
                    }
                }
            }

            if !hotQueue.isEmpty || !backfillQueue.isEmpty {
                convergedState = false
                // Publish updated pending queue counts right away so large backfills show immediate progress.
                publishViews(
                    epoch: epoch,
                    forceTodayPending: hotPhasePendingForToday,
                    baselineDate: hotPhasePendingForToday ? lastHotScanAt : nil
                )
                schedulePump(epoch: epoch)
            } else {
                convergedState = ((try? store.meta("last_reconcile_day")) != nil)
                    && (((try? store.scalar("SELECT COUNT(*) FROM source_cursor WHERE status = 'pending'")) ?? 1) == 0)
                if notifyIfIdle {
                    publishViews(
                        epoch: epoch,
                        forceTodayPending: hotPhasePendingForToday,
                        baselineDate: hotPhasePendingForToday ? lastHotScanAt : nil
                    )
                }
                scheduleIdleHelperReclaimIfIdle(epoch: epoch)
            }
        } catch let err as UsageIndexError {
            reportError(err, epoch: epoch)
        } catch {
            reportError(.databaseFailure, epoch: epoch)
        }
    }

    private func enqueueInvalidatedSources(_ sourcePKs: [Int64], intoHot: Bool, codexStateDB: URL?) {
        guard let store else { return }
        for pk in sourcePKs {
            guard let cur = try? store.loadCursor(sourcePK: pk) else { continue }
            let k = "\(cur.runtime):\(cur.logicalID)"
            let resolved: DiscoveredSourceMeta? = locatorByKey[k]
                ?? (cur.runtime == "codex" ? codexStateDB.flatMap { try? detector.lookupSingleCodexThread(databaseURL: $0, logicalID: cur.logicalID) } : nil)
            guard let meta = resolved else { continue }
            locatorByKey[k] = meta
            if pendingByKey[k] == nil {
                pendingByKey[k] = meta
                if intoHot {
                    hotQueue.append(meta)
                } else {
                    backfillQueue.append(meta)
                }
            }
        }
    }

    private func schedulePump(epoch: UInt64) {
        guard self.epoch == epoch, !pumpScheduled else { return }
        idleHelperReclaimWork?.cancel()
        idleHelperReclaimWork = nil
        pumpScheduled = true
        let delay: TimeInterval
        if !hotQueue.isEmpty {
            delay = 0.0
        } else if isVisible {
            delay = 0.002
        } else {
            let lowEnergy = ProcessInfo.processInfo.isLowPowerModeEnabled
                || ProcessInfo.processInfo.thermalState == .serious
                || ProcessInfo.processInfo.thermalState == .critical
            delay = lowEnergy ? 0.12 : 0.035
        }
        writer.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.pumpScheduled = false
            self.pumpOneStep(epoch: epoch)
        }
    }

    private func pumpOneStep(epoch: UInt64) {
        guard self.epoch == epoch, let store, let worker, let context else { return }
        guard !hotQueue.isEmpty || !backfillQueue.isEmpty else {
            scheduleIdleHelperReclaimIfIdle(epoch: epoch)
            return
        }

        let isHotTick = !hotQueue.isEmpty
        let lowEnergy = ProcessInfo.processInfo.isLowPowerModeEnabled
            || ProcessInfo.processInfo.thermalState == .serious
            || ProcessInfo.processInfo.thermalState == .critical
        let maxSteps: Int
        let tickBudget: TimeInterval
        if isHotTick {
            maxSteps = 24
            tickBudget = 0.045
        } else if isVisible {
            maxSteps = 16
            tickBudget = 0.035
        } else if lowEnergy {
            maxSteps = 1
            tickBudget = 0.010
        } else {
            maxSteps = 4
            tickBudget = 0.012
        }

        let codexDB = WarehouseChangeDetector.resolveCodexStateDB(home: context.homeDirectory)
        let tickDeadline = ProcessInfo.processInfo.systemUptime + tickBudget
        var steps = 0
        var anyDataChanged = false
        var unlockedNewRuntime = false
        var finishedHotNow = false
        var finishedBackfillNow = false
        var lastStepDate = Date()

        while steps < maxSteps {
            if steps > 0 && ProcessInfo.processInfo.systemUptime >= tickDeadline {
                break
            }
            let nextMeta: DiscoveredSourceMeta
            let wasHot: Bool
            if !hotQueue.isEmpty {
                nextMeta = hotQueue.removeFirst()
                wasHot = true
            } else if !backfillQueue.isEmpty {
                nextMeta = backfillQueue.removeFirst()
                wasHot = false
            } else {
                break
            }

            steps += 1
            let key = "\(nextMeta.runtime):\(nextMeta.logicalID)"

            do {
                let stepNow = Date()
                lastStepDate = stepNow
                let res = try worker.processOneBatch(meta: nextMeta, codexStateDB: codexDB, now: stepNow)
                if res.dataChanged || res.completedSource {
                    if let affectedScope = RuntimeScope.storedIdentifier(nextMeta.runtime) {
                        dirtyRuntimes.insert(affectedScope)
                        if res.dataChanged && !publishedRuntimesWithData.contains(affectedScope) {
                            unlockedNewRuntime = true
                        }
                    } else {
                        dirtyRuntimes = Set(RuntimeScope.allCases)
                    }
                    dirtyAggregate = true
                    // A source transitioning to missing/corrupt alters leadership missingSources count even without interval rows.
                    if !res.dataChanged && res.readBytes == 0 {
                        dirtyLeadership = true
                    }
                }
                if res.dataChanged {
                    anyDataChanged = true
                }
                if res.inferenceChanged {
                    dirtyInference = true
                    dirtyRuntimes.insert(.codex)
                    dirtyAggregate = true
                }
                if res.leadershipChanged {
                    dirtyLeadership = true
                }
                if !res.invalidatedSourcePKs.isEmpty {
                    enqueueInvalidatedSources(res.invalidatedSourcePKs, intoHot: wasHot, codexStateDB: codexDB)
                }
                if let promoted = res.promotedParent {
                    let pKey = "\(promoted.runtime):\(promoted.logicalID)"
                    hotQueue.removeAll { $0.runtime == promoted.runtime && $0.logicalID == promoted.logicalID }
                    backfillQueue.removeAll { $0.runtime == promoted.runtime && $0.logicalID == promoted.logicalID }
                    pendingByKey[pKey] = promoted
                    // Put child back behind its promoted parent (always ahead of child to prevent livelock)
                    if wasHot {
                        hotQueue.insert(nextMeta, at: 0)
                        hotQueue.insert(promoted, at: 0)
                    } else {
                        backfillQueue.insert(nextMeta, at: 0)
                        backfillQueue.insert(promoted, at: 0)
                    }
                } else if res.awaitingNewline {
                    // Unterminated tail line (actively streaming): exit tight pump to avoid 0ms spin loop; next poll resumes cleanly.
                    pendingByKey.removeValue(forKey: key)
                } else if !res.completedSource {
                    if wasHot { hotQueue.insert(nextMeta, at: 0) }
                    else { backfillQueue.insert(nextMeta, at: 0) }
                } else {
                    pendingByKey.removeValue(forKey: key)
                }

                if wasHot && hotQueue.isEmpty {
                    finishedHotNow = true
                    break
                }
                if !wasHot && backfillQueue.isEmpty {
                    finishedBackfillNow = true
                    break
                }
            } catch let err as UsageIndexError {
                pendingByKey.removeValue(forKey: key)
                reportError(err, epoch: epoch)
                return
            } catch {
                pendingByKey.removeValue(forKey: key)
                reportError(.databaseFailure, epoch: epoch)
                return
            }
        }

        do {
            if finishedHotNow {
                // P0 hot partition finished! Publish real today immediately (target 1-2s)
                let live = liveContext(from: context, now: lastStepDate)
                self.context = live
                markHotTodayComplete(context: live, epoch: epoch)
                // Follow up with non-hot diff/reconcile once P0 is published
                let todayKey = live.statistics.dayKey(for: live.now)
                let lastReconcile = try store.meta("last_reconcile_day")
                let followMode: WarehouseDetectionMode = (lastReconcile != todayKey) ? .dailyReconcile : .diffIfStatChanged
                runDetectAndSchedule(mode: followMode, epoch: epoch)
            } else if finishedBackfillNow {
                if let reconcileDay = pendingReconcileDay {
                    try store.runDailyCompaction(nowMs: Int64(lastStepDate.timeIntervalSince1970 * 1000))
                    try store.setMeta("last_reconcile_day", value: reconcileDay)
                    pendingReconcileDay = nil
                    invalidateAllViewCaches()
                }
                convergedState = ((try? store.meta("last_reconcile_day")) != nil)
                    && (((try? store.scalar("SELECT COUNT(*) FROM source_cursor WHERE status = 'pending'")) ?? 1) == 0)
                publishViews(
                    epoch: epoch,
                    forceTodayPending: hotPhasePendingForToday,
                    baselineDate: hotPhasePendingForToday ? lastHotScanAt : nil
                )
            } else if unlockedNewRuntime || anyDataChanged {
                // Publish immediately when a runtime surfaces its very first data, or every ~2s during backfill.
                let nowUptime = ProcessInfo.processInfo.systemUptime
                if unlockedNewRuntime || nowUptime - lastMilestonePublishUptime >= 2.0 {
                    lastMilestonePublishUptime = nowUptime
                    publishViews(
                        epoch: epoch,
                        forceTodayPending: hotPhasePendingForToday,
                        baselineDate: hotPhasePendingForToday ? lastHotScanAt : nil
                    )
                }
            }

            if !hotQueue.isEmpty || !backfillQueue.isEmpty {
                schedulePump(epoch: epoch)
            } else {
                scheduleIdleHelperReclaimIfIdle(epoch: epoch)
            }
        } catch let err as UsageIndexError {
            reportError(err, epoch: epoch)
        } catch {
            reportError(.databaseFailure, epoch: epoch)
        }
    }

    private func markHotTodayComplete(context: RuntimeLoadContext, epoch: UInt64) {
        guard let store else { return }
        let now = context.now
        let todayKey = context.statistics.dayKey(for: now)
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        try? store.transaction {
            try store.setMeta("last_hot_scan_day", value: todayKey)
            try store.setMeta("last_hot_scan_at_ms", value: String(nowMs))
        }
        lastHotScanAt = now
        hotPhasePendingForToday = false
        publishViews(epoch: epoch, forceTodayPending: false)
    }

    private func publishViews(epoch: UInt64, forceTodayPending: Bool, baselineDate: Date? = nil) {
        guard self.epoch == epoch, let builder, let context else { return }
        do {
            let publishNow = Date()
            let liveContext = RuntimeLoadContext(
                now: publishNow,
                homeDirectory: context.homeDirectory,
                cacheDirectory: context.cacheDirectory,
                statistics: StatisticsContext(preference: context.statistics.preference, now: publishNow)
            )
            let baselineMs = baselineDate.map { Int64($0.timeIntervalSince1970 * 1000) }
            let viewKey = ViewCacheKey(
                dayKey: liveContext.statistics.dayKey(for: publishNow),
                timeZoneID: liveContext.statistics.resolvedIdentifier,
                forceTodayPending: forceTodayPending,
                baselineMs: baselineMs,
                pricingGeneration: pricingGeneration
            )
            if cachedViewKey != viewKey {
                invalidateAllViewCaches()
                cachedViewKey = viewKey
            }

            let leadResult: (snapshot: LeadershipDashboardSnapshot?, missingSources: Int)
            if dirtyLeadership || cachedLeadership == nil {
                leadResult = try builder.buildLeadership(
                    context: liveContext, isTodayPending: forceTodayPending, baselineDate: baselineDate
                )
                cachedLeadership = leadResult
                dirtyLeadership = false
            } else {
                leadResult = cachedLeadership!
            }

            let converged = hotQueue.isEmpty && backfillQueue.isEmpty && convergedState
            var pendingByRuntime: [String: Int] = [:]
            for item in hotQueue { pendingByRuntime[item.runtime, default: 0] += 1 }
            for item in backfillQueue { pendingByRuntime[item.runtime, default: 0] += 1 }
            let totalPendingBackfill = hotQueue.count + backfillQueue.count
            var perRuntimePubs: [WarehouseViewPublication] = []
            perRuntimePubs.reserveCapacity(RuntimeScope.allCases.count)
            var perRuntimeLocals: [RuntimeScope: LocalUsage] = [:]

            for scope in RuntimeScope.allCases {
                let scopePending = pendingByRuntime[scope.runtimeId] ?? 0
                let needsRebuild = dirtyRuntimes.contains(scope)
                    || cachedRuntimePubs[scope] == nil
                    || (scope == .codex && dirtyInference)
                let pub: WarehouseViewPublication
                if needsRebuild {
                    let precomputedInf: (valid: Bool, value: ModelInferencePerformanceHistory?)?
                    if scope == .codex && !dirtyInference && hasCachedInference {
                        precomputedInf = (true, cachedInferenceHistory)
                    } else {
                        precomputedInf = nil
                    }
                    let built = try builder.buildLocalUsage(
                        scope: scope, context: liveContext,
                        projectPathByKey: projectPathByKey,
                        isTodayPending: forceTodayPending,
                        baselineDate: baselineDate,
                        precomputedInference: precomputedInf
                    )
                    if scope == .codex && precomputedInf == nil {
                        cachedInferenceHistory = built.local?.inferencePerformance
                        hasCachedInference = true
                        dirtyInference = false
                    }
                    pub = WarehouseViewPublication(
                        scope: scope,
                        local: built.local,
                        leadership: scope == .codex ? leadResult.snapshot : nil,
                        coverage: built.coverage,
                        leadershipMissingSources: leadResult.missingSources,
                        observedAt: built.local?.lastUpdatedAt ?? liveContext.now,
                        isTodayPending: forceTodayPending,
                        isFullyConverged: converged,
                        pendingBackfillSources: scopePending
                    )
                    cachedRuntimePubs[scope] = pub
                    dirtyRuntimes.remove(scope)
                } else {
                    let cached = cachedRuntimePubs[scope]!
                    pub = WarehouseViewPublication(
                        scope: scope,
                        local: cached.local,
                        leadership: scope == .codex ? leadResult.snapshot : nil,
                        coverage: cached.coverage,
                        leadershipMissingSources: leadResult.missingSources,
                        observedAt: cached.observedAt,
                        isTodayPending: forceTodayPending,
                        isFullyConverged: converged,
                        pendingBackfillSources: scopePending
                    )
                    cachedRuntimePubs[scope] = pub
                }
                if let local = pub.local {
                    perRuntimeLocals[scope] = local
                    publishedRuntimesWithData.insert(scope)
                }
                perRuntimePubs.append(pub)
            }

            self.lastPerRuntimeLocals = perRuntimeLocals
            let activeScopes = self.visibleScopes
            let aggregateLocal: LocalUsage?
            if dirtyAggregate || cachedAggregateScopes != activeScopes || (cachedAggregateLocal == nil && !perRuntimeLocals.isEmpty) {
                aggregateLocal = try builder.buildAggregateLocalUsage(
                    scopes: activeScopes,
                    perRuntimeLocals: perRuntimeLocals,
                    context: liveContext,
                    projectPathByKey: projectPathByKey,
                    isTodayPending: forceTodayPending,
                    baselineDate: baselineDate
                )
                cachedAggregateLocal = aggregateLocal
                cachedAggregateScopes = activeScopes
                dirtyAggregate = false
            } else {
                aggregateLocal = cachedAggregateLocal
            }

            if let onBatchUpdate {
                let batch = WarehouseViewBatchPublication(
                    perRuntime: perRuntimePubs,
                    aggregateLocal: aggregateLocal,
                    aggregateScopes: activeScopes,
                    leadership: leadResult.snapshot,
                    leadershipMissingSources: leadResult.missingSources,
                    observedAt: perRuntimePubs.map(\.observedAt).max() ?? liveContext.now,
                    isTodayPending: forceTodayPending,
                    isFullyConverged: converged,
                    isAggregateOnly: false,
                    pendingBackfillSources: totalPendingBackfill
                )
                onBatchUpdate(batch)
            } else if let onUpdate {
                for pub in perRuntimePubs {
                    onUpdate(pub)
                }
            }
        } catch let err as UsageIndexError {
            reportError(err, epoch: epoch)
        } catch {
            reportError(.databaseFailure, epoch: epoch)
        }
    }

    private func publishAggregateOnly(
        builder: WarehouseViewBuilder,
        context: RuntimeLoadContext,
        epoch: UInt64,
        forceTodayPending: Bool,
        baselineDate: Date? = nil
    ) {
        guard self.epoch == epoch, let onBatchUpdate else { return }
        do {
            let publishNow = Date()
            let liveContext = RuntimeLoadContext(
                now: publishNow,
                homeDirectory: context.homeDirectory,
                cacheDirectory: context.cacheDirectory,
                statistics: StatisticsContext(preference: context.statistics.preference, now: publishNow)
            )
            let activeScopes = self.visibleScopes
            let aggregateLocal = try builder.buildAggregateLocalUsage(
                scopes: activeScopes,
                perRuntimeLocals: self.lastPerRuntimeLocals,
                context: liveContext,
                projectPathByKey: projectPathByKey,
                isTodayPending: forceTodayPending,
                baselineDate: baselineDate
            )
            let converged = hotQueue.isEmpty && backfillQueue.isEmpty && convergedState
            let batch = WarehouseViewBatchPublication(
                perRuntime: [],
                aggregateLocal: aggregateLocal,
                aggregateScopes: activeScopes,
                leadership: nil,
                leadershipMissingSources: 0,
                observedAt: aggregateLocal?.lastUpdatedAt ?? liveContext.now,
                isTodayPending: forceTodayPending,
                isFullyConverged: converged,
                isAggregateOnly: true
            )
            onBatchUpdate(batch)
        } catch {
            // Best-effort lightweight recompute; main thread already holds memory-aggregated fallback.
        }
    }

    private func rescheduleTimer(epoch: UInt64) {
        timer?.cancel()
        let interval = isVisible ? foregroundPollSeconds : backgroundPollSeconds
        let t = DispatchSource.makeTimerSource(queue: writer)
        t.schedule(deadline: .now() + interval, repeating: interval, leeway: .seconds(5))
        t.setEventHandler { [weak self] in
            guard let self, self.epoch == epoch else { return }
            self.trigger(.periodicTick)
        }
        t.resume()
        timer = t
    }

    private func reportError(_ error: UsageIndexError, epoch: UInt64) {
        guard self.epoch == epoch else { return }
        guard ![.cancelled, .sourceChanged, .sourceMissing, .sourceUnreadable, .sourceFormatUnsupported].contains(error) else {
            return
        }
        onFailure?(error)
    }

    private func invalidateAllViewCaches() {
        cachedViewKey = nil
        cachedRuntimePubs.removeAll(keepingCapacity: false)
        cachedLeadership = nil
        cachedInferenceHistory = nil
        hasCachedInference = false
        cachedAggregateLocal = nil
        cachedAggregateScopes = []
        dirtyRuntimes = Set(RuntimeScope.allCases)
        dirtyInference = true
        dirtyLeadership = true
        dirtyAggregate = true
    }

    private func scheduleIdleHelperReclaimIfIdle(epoch: UInt64) {
        idleHelperReclaimWork?.cancel()
        idleHelperReclaimWork = nil
        guard self.epoch == epoch, hotQueue.isEmpty, backfillQueue.isEmpty else { return }
        let delay: TimeInterval = isVisible ? 120.0 : 30.0
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.epoch == epoch else { return }
            self.idleHelperReclaimWork = nil
            guard self.hotQueue.isEmpty, self.backfillQueue.isEmpty else { return }
            self.worker?.stopHelpers()
            if !self.isVisible {
                self.locatorByKey.removeAll(keepingCapacity: false)
            }
        }
        idleHelperReclaimWork = work
        writer.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func teardownLocked() {
        timer?.cancel(); timer = nil
        idleHelperReclaimWork?.cancel(); idleHelperReclaimWork = nil
        pumpScheduled = false
        hotQueue.removeAll()
        backfillQueue.removeAll()
        pendingByKey.removeAll()
        locatorByKey.removeAll()
        lastHotScanAt = nil
        pendingReconcileDay = nil
        publishedRuntimesWithData.removeAll()
        convergedState = false
        invalidateAllViewCaches()
        worker?.stopHelpers()
        worker = nil
        builder = nil
        store = nil
    }
}
