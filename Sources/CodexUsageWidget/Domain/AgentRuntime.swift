import Foundation

enum RuntimeScope: String, CaseIterable, Identifiable, Codable, Equatable, Hashable {
    case codex
    case claudeCode
    case antigravity

    var id: String { rawValue }

    static func storedIdentifier(_ value: String) -> RuntimeScope? {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allCases.first { scope in
            scope.rawValue.lowercased() == normalized || scope.runtimeId.lowercased() == normalized
        }
    }

    var runtimeId: String {
        switch self {
        case .codex:
            return "codex"
        case .claudeCode:
            return "claude-code"
        case .antigravity:
            return "antigravity"
        }
    }

    var displayName: String {
        switch self {
        case .codex:
            return "Codex"
        case .claudeCode:
            return "Claude Code"
        case .antigravity:
            return "Antigravity"
        }
    }
}

struct QuotaGroupSnapshot: Identifiable, Equatable {
    let id: String
    let name: String
    let isPrimary: Bool
    let fiveHourQuota: RateWindow?
    let sevenDayQuota: RateWindow?
    let modelSummary: String?

    var hasAnyWindow: Bool {
        fiveHourQuota != nil || sevenDayQuota != nil
    }

    var lowestRemainingPercent: Double? {
        [fiveHourQuota?.remainingPercent, sevenDayQuota?.remainingPercent]
            .compactMap { $0 }
            .min()
    }
}

enum RuntimeMenuStatus: String, Codable, Equatable {
    case available
    case localOnly
    case snapshotNeeded
    case stale
    case unavailable

    func localized(_ language: WidgetLanguage) -> String {
        switch self {
        case .available:
            return language.text("可用", "Available")
        case .localOnly:
            return language.text("本机统计", "Local only")
        case .snapshotNeeded:
            return language.text("需要快照", "Snapshot needed")
        case .stale:
            return language.text("快照过期", "Stale")
        case .unavailable:
            return language.text("暂不可用", "Unavailable")
        }
    }
}

struct RuntimeMenuSummary: Identifiable, Equatable {
    let scope: RuntimeScope
    let displayName: String
    let status: RuntimeMenuStatus
    let fiveHourRemainingPercent: Double?
    let fiveHourResetsAt: Date?
    let sevenDayRemainingPercent: Double?
    let sevenDayResetsAt: Date?
    let monthlyRemainingPercent: Double?
    let monthlyResetsAt: Date?
    let todayTokens: Int64?
    let sourceLabel: String
    let secondaryQuotaSummary: String?

    init(
        scope: RuntimeScope,
        displayName: String,
        status: RuntimeMenuStatus,
        fiveHourRemainingPercent: Double?,
        fiveHourResetsAt: Date?,
        sevenDayRemainingPercent: Double?,
        sevenDayResetsAt: Date?,
        monthlyRemainingPercent: Double?,
        monthlyResetsAt: Date?,
        todayTokens: Int64?,
        sourceLabel: String,
        secondaryQuotaSummary: String? = nil
    ) {
        self.scope = scope
        self.displayName = displayName
        self.status = status
        self.fiveHourRemainingPercent = fiveHourRemainingPercent
        self.fiveHourResetsAt = fiveHourResetsAt
        self.sevenDayRemainingPercent = sevenDayRemainingPercent
        self.sevenDayResetsAt = sevenDayResetsAt
        self.monthlyRemainingPercent = monthlyRemainingPercent
        self.monthlyResetsAt = monthlyResetsAt
        self.todayTokens = todayTokens
        self.sourceLabel = sourceLabel
        self.secondaryQuotaSummary = secondaryQuotaSummary
    }

    var id: String { scope.runtimeId }
}

struct RuntimeUsageSnapshot: Identifiable, Equatable {
    let scope: RuntimeScope
    let snapshot: UsageSnapshot
    let status: RuntimeMenuStatus
    let quotaSourceLabel: String
    let usageSourceLabel: String

    var id: String { scope.runtimeId }
    var displayName: String { scope.displayName }

    var todayTokens: Int64? {
        guard snapshot.local?.isTodayPending != true else { return nil }
        return preferredRuntimeTodayTokens(
            detailed: snapshot.local?.detailedUsage?.today.tokens.visibleTotalTokens,
            fallback: snapshot.local?.todayTokens
        )
    }

    var summary: RuntimeMenuSummary {
        let secondarySummary: String? = snapshot.quotaGroups?
            .first(where: { !$0.isPrimary && $0.hasAnyWindow })
            .flatMap { group in
                guard let pct = group.lowestRemainingPercent else { return nil }
                let formatted = pct > 0 && pct < 1 ? "<1%" : "\(Int(pct.rounded()))%"
                return "\(group.name) \(formatted)"
            }
        return RuntimeMenuSummary(
            scope: scope,
            displayName: displayName,
            status: status,
            fiveHourRemainingPercent: snapshot.fiveHourQuota?.remainingPercent,
            fiveHourResetsAt: snapshot.fiveHourQuota?.resetsAt,
            sevenDayRemainingPercent: snapshot.sevenDayQuota?.remainingPercent,
            sevenDayResetsAt: snapshot.sevenDayQuota?.resetsAt,
            monthlyRemainingPercent: snapshot.monthlyQuota?.remainingPercent,
            monthlyResetsAt: snapshot.monthlyQuota?.resetsAt,
            todayTokens: todayTokens,
            sourceLabel: quotaSourceLabel,
            secondaryQuotaSummary: secondarySummary
        )
    }

    func replacingTaskBoard(_ taskBoard: TaskBoard?) -> RuntimeUsageSnapshot {
        RuntimeUsageSnapshot(
            scope: scope,
            snapshot: snapshot.replacingTaskBoard(taskBoard),
            status: status,
            quotaSourceLabel: quotaSourceLabel,
            usageSourceLabel: usageSourceLabel
        )
    }
}

enum RuntimeQuotaContinuity {
    static func reconcile(
        previous: [RuntimeUsageSnapshot],
        incoming: [RuntimeUsageSnapshot]
    ) -> [RuntimeUsageSnapshot] {
        let previousByScope = Dictionary(uniqueKeysWithValues: previous.map { ($0.scope, $0) })

        return incoming.map { next in
            guard !next.snapshot.quotaReadSucceeded,
                  let last = previousByScope[next.scope],
                  last.status == .available || last.status == .stale,
                  last.snapshot.fiveHourQuota != nil
                    || last.snapshot.sevenDayQuota != nil
                    || last.snapshot.monthlyQuota != nil
            else {
                return next
            }

            return RuntimeUsageSnapshot(
                scope: next.scope,
                snapshot: next.snapshot.replacingQuotaWindows(
                    fiveHourQuota: last.snapshot.fiveHourQuota,
                    sevenDayQuota: last.snapshot.sevenDayQuota,
                    monthlyQuota: last.snapshot.monthlyQuota,
                    credits: last.snapshot.credits,
                    quotaReadSucceeded: false,
                    quotaGroups: last.snapshot.quotaGroups
                ),
                status: .stale,
                quotaSourceLabel: last.quotaSourceLabel.hasSuffix(" · stale")
                    ? last.quotaSourceLabel
                    : "\(last.quotaSourceLabel) · stale",
                usageSourceLabel: next.usageSourceLabel
            )
        }
    }
}

func preferredRuntimeTodayTokens(detailed: Int64?, fallback: Int64?) -> Int64? {
    detailed ?? fallback
}

struct MultiRuntimeUsageSnapshot: Equatable {
    let refreshedAt: Date
    let runtimes: [RuntimeUsageSnapshot]
    let aggregate: UsageSnapshot
    let leadership: LeadershipDashboardSnapshot
    let statisticsIdentity: StatisticsIdentity

    static let empty = MultiRuntimeUsageSnapshot(
        refreshedAt: Date(),
        runtimes: [],
        aggregate: .empty,
        leadership: .empty,
        statisticsIdentity: .empty()
    )

    var totalTodayTokens: Int64 {
        runtimes.reduce(Int64(0)) { total, runtime in
            total + (runtime.todayTokens ?? 0)
        }
    }

    func totalTodayTokens(for scopes: [RuntimeScope]) -> Int64? {
        let values = scopes.compactMap { runtime(for: $0)?.todayTokens }
        guard !values.isEmpty else { return nil }
        return values.reduce(Int64(0), +)
    }

    func runtime(for scope: RuntimeScope) -> RuntimeUsageSnapshot? {
        runtimes.first { $0.scope == scope }
    }

    func displaySnapshot(for scope: RuntimeScope) -> UsageSnapshot {
        runtime(for: scope)?.snapshot ?? runtimes.first?.snapshot ?? aggregate
    }

    func displaySnapshot(for viewScope: RuntimeViewScope) -> UsageSnapshot {
        switch viewScope {
        case .all:
            return aggregate
        case .codex:
            return displaySnapshot(for: RuntimeScope.codex)
        case .claudeCode:
            return displaySnapshot(for: RuntimeScope.claudeCode)
        case .antigravity:
            return displaySnapshot(for: RuntimeScope.antigravity)
        }
    }

    func defaultScope(preferred: RuntimeScope, allowedScopes: [RuntimeScope] = RuntimeScope.allCases) -> RuntimeScope {
        let allowed = allowedScopes.isEmpty ? RuntimeScope.allCases : allowedScopes
        if allowed.contains(preferred), runtime(for: preferred) != nil {
            return preferred
        }
        if let available = allowed.first(where: { scope in
            runtime(for: scope)?.status != .unavailable
        }) {
            return available
        }
        return allowed.first ?? preferred
    }
}
