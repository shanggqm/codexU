import Foundation

enum HomeDataKind: String, CaseIterable, Hashable {
    case quota, local, tasks, leadership
}

struct HomeDataKey: Hashable {
    let scope: RuntimeScope?
    let kind: HomeDataKind
}

struct HomeLoadStatus: Equatable {
    enum Phase { case waiting, refreshing, ready, cached, background, unavailable }
    var phase: Phase = .waiting
    var observedAt: Date?
    // A disk snapshot may contain summaries only, or full historical details (v2).
    // A completed in-memory history remains usable while the next refresh is waiting or has failed.
    var hasDetails: Bool = false
    var historyError: UsageIndexError?
    var isTodayPending: Bool = false
    var missingSources: Int = 0
    var isBackfilling: Bool = false
    var pendingBackfillSources: Int = 0

    var isWaiting: Bool { phase == .waiting || phase == .refreshing }

    mutating func begin() { phase = observedAt == nil ? .waiting : .refreshing }
    mutating func finish(at date: Date?) {
        if let date {
            observedAt = date
            phase = .ready
        } else {
            phase = observedAt == nil ? .unavailable : .cached
        }
    }

    func label(_ language: WidgetLanguage, kind: HomeDataKind) -> String {
        if let historyError {
            switch historyError {
            case .diskFull:
                return language.text("历史缓存空间不足 · 正在回收", "History cache full · reclaiming space")
            case .indexBusy:
                return language.text("历史索引被占用 · 稍后重试", "History index in use · retrying")
            case .resourceLimited:
                return language.text("历史处理暂缓 · 稍后重试", "History processing paused · retrying")
            case .unsupportedSchema:
                return language.text("历史缓存版本不兼容", "History cache version unsupported")
            default:
                return language.text("历史读取失败 · 稍后重试", "History read failed · retrying")
            }
        }
        if isTodayPending, let observedAt {
            let stamp = Self.shortDateTime(observedAt)
            return language.text("截至 \(stamp) · 正在同步今日", "As of \(stamp) · syncing today")
        }
        switch phase {
        case .waiting:
            return language.text("正在读取", "Reading")
        case .refreshing:
            return language.text("上次结果 · 更新中", "Previous result · updating")
        case .ready:
            if isBackfilling {
                if pendingBackfillSources > 0 {
                    return language.text(
                        "今日已同步 · 历史补齐中（剩 \(pendingBackfillSources)）",
                        "Today synced · backfilling (\(pendingBackfillSources) left)"
                    )
                }
                return language.text("今日已同步 · 历史补齐中", "Today synced · backfilling history")
            }
            if missingSources > 0 {
                return language.text("已更新 · \(missingSources) 项原始日志缺失", "Updated · \(missingSources) source logs missing")
            }
            return language.text("已更新", "Updated")
        case .cached:
            return language.text("上次结果", "Previous result")
        case .background:
            if pendingBackfillSources > 0 {
                return observedAt == nil
                    ? language.text("历史补全中（剩 \(pendingBackfillSources)）", "Preparing history (\(pendingBackfillSources) left)")
                    : language.text("上次完整结果 · 历史补全中（剩 \(pendingBackfillSources)）", "Last complete result · backfilling (\(pendingBackfillSources) left)")
            }
            return observedAt == nil
                ? language.text("历史统计正在补全", "History is being prepared")
                : language.text("上次完整结果 · 历史补全中", "Last complete result · preparing history")
        case .unavailable:
            return language.text("暂未取得数据 · 可重试", "Data unavailable · retry")
        }
    }

    private static func shortDateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }

    static func aggregate(_ statuses: [HomeLoadStatus]) -> HomeLoadStatus {
        guard !statuses.isEmpty else { return HomeLoadStatus() }
        let hasReady = statuses.contains { $0.phase == .ready }
        let hasCached = statuses.contains { $0.phase == .cached }
        let hasWaitingOrRefreshing = statuses.contains(where: \.isWaiting)
        let hasBackground = statuses.contains { $0.phase == .background }
        let allUnavailable = statuses.allSatisfy { $0.phase == .unavailable }
        let allWaiting = statuses.allSatisfy { $0.phase == .waiting }

        let phase: Phase
        if hasReady && !hasWaitingOrRefreshing {
            phase = .ready
        } else if (hasReady || hasCached) && hasWaitingOrRefreshing {
            phase = .refreshing
        } else if hasCached {
            phase = .cached
        } else if allWaiting {
            phase = .waiting
        } else if hasWaitingOrRefreshing {
            phase = .waiting
        } else if hasBackground {
            phase = .background
        } else if allUnavailable {
            phase = .unavailable
        } else {
            phase = .cached
        }

        let observedAt = statuses.compactMap(\.observedAt).max()
        let hasDetails = statuses.contains(where: \.hasDetails)
        let missingSources = statuses.reduce(0) { $0 + $1.missingSources }
        let isBackfilling = statuses.contains(where: \.isBackfilling)
        let pendingBackfillSources = statuses.reduce(0) { $0 + $1.pendingBackfillSources }
        let withData = statuses.filter { $0.observedAt != nil || $0.hasDetails }
        let isTodayPending = !withData.isEmpty && withData.allSatisfy(\.isTodayPending)
        let historyError: UsageIndexError? = (observedAt == nil && !hasDetails)
            ? statuses.compactMap(\.historyError).first
            : nil

        return HomeLoadStatus(
            phase: phase,
            observedAt: observedAt,
            hasDetails: hasDetails,
            historyError: historyError,
            isTodayPending: isTodayPending,
            missingSources: missingSources,
            isBackfilling: isBackfilling,
            pendingBackfillSources: pendingBackfillSources
        )
    }
}

struct HomePresentation {
    let snapshot: MultiRuntimeUsageSnapshot
    let statuses: [HomeDataKey: HomeLoadStatus]
    let isRefreshing: Bool

    func sectionStatus(scope: RuntimeScope?, kind: HomeDataKind) -> HomeLoadStatus {
        statuses[HomeDataKey(scope: scope, kind: kind)] ?? HomeLoadStatus()
    }

    func sectionStatus(viewScope: RuntimeViewScope, visibleScopes: [RuntimeScope], kind: HomeDataKind) -> HomeLoadStatus {
        if kind == .leadership {
            return sectionStatus(scope: nil, kind: .leadership)
        }
        if let concrete = viewScope.concreteScope {
            return sectionStatus(scope: concrete, kind: kind)
        }
        let scopes = visibleScopes.isEmpty ? RuntimeScope.allCases : visibleScopes
        return HomeLoadStatus.aggregate(scopes.map { sectionStatus(scope: $0, kind: kind) })
    }
}

extension LocalUsage {
    // The aggregate is used for the home total. Never regroup every historical
    // project, tool, event or day on the main thread when a quota reply arrives.
    var homeSummary: LocalUsage {
        LocalUsage(
            lifetimeTokens: lifetimeTokens, todayTokens: todayTokens,
            sevenDayTokens: sevenDayTokens, threadCount: threadCount,
            lastUpdatedAt: lastUpdatedAt, dailyBuckets: [], recentThreads: [],
            detailedUsage: detailedUsage, usageTrend: nil, inferencePerformance: nil,
            projectBoard: nil, toolUsages: [], skillUsages: [],
            isTodayPending: isTodayPending,
            historyMissingSources: historyMissingSources
        )
    }
}

extension UsageSnapshot {
    func replacingLocal(_ local: LocalUsage?, observedAt: Date? = nil) -> UsageSnapshot {
        UsageSnapshot(
            refreshedAt: observedAt ?? refreshedAt, account: account,
            limitId: limitId, limitName: limitName, quotaReadSucceeded: quotaReadSucceeded,
            fiveHourQuota: fiveHourQuota, sevenDayQuota: sevenDayQuota,
            monthlyQuota: monthlyQuota, credits: credits, cloudLifetimeTokens: cloudLifetimeTokens,
            local: local, taskBoard: taskBoard, messages: messages, quotaGroups: quotaGroups
        )
    }
}

extension TaskBoard {
    // Display caches and fast reads contain only the visible page. Preserve
    // counts of unmaterialized records when adding current live observations.
    func mergingHomeTasks(_ live: CodexTaskLiveSnapshot) -> TaskBoard {
        let isPartialPage = columns.contains(where: { $0.count > $0.items.count })
        let liveRecords: [String: TaskLiveRecord]
        if isPartialPage {
            // Only known visible IDs can change a partial page's counts. Look
            // them up directly so a large live dictionary does not enter the
            // main-thread rendering path or hide updates to visible cards.
            var visibleRecords: [String: TaskLiveRecord] = [:]
            for column in columns.prefix(4) {
                for item in column.items.prefix(6) {
                    if let id = item.threadID, let record = live.records[id] {
                        visibleRecords[id] = record
                    }
                }
            }
            liveRecords = visibleRecords
        } else {
            liveRecords = Dictionary(uniqueKeysWithValues: live.records.prefix(24).map { ($0.key, $0.value) })
        }
        let boundedLive = CodexTaskLiveSnapshot(
            connectionMode: live.connectionMode,
            records: liveRecords,
            refreshedAt: live.refreshedAt
        )
        let merged = merging(boundedLive)
        let hidden = Dictionary(uniqueKeysWithValues: columns.map { ($0.id, max(0, $0.count - $0.items.count)) })
        return TaskBoard(refreshedAt: merged.refreshedAt, columns: merged.columns.map {
            TaskColumn(id: $0.id, title: $0.title, count: $0.count + (hidden[$0.id] ?? 0), items: Array($0.items.prefix(6)))
        })
    }
}
