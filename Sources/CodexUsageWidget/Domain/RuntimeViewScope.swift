import Foundation

enum RuntimeViewScope: String, CaseIterable, Identifiable, Codable, Equatable, Hashable {
    case all
    case codex
    case claudeCode
    case antigravity

    var id: String { rawValue }
    var isAll: Bool { self == .all }

    init(_ scope: RuntimeScope) {
        switch scope {
        case .codex:
            self = .codex
        case .claudeCode:
            self = .claudeCode
        case .antigravity:
            self = .antigravity
        }
    }

    var concreteScope: RuntimeScope? {
        switch self {
        case .all:
            return nil
        case .codex:
            return .codex
        case .claudeCode:
            return .claudeCode
        case .antigravity:
            return .antigravity
        }
    }

    var persistedIdentifier: String {
        concreteScope?.runtimeId ?? "all"
    }

    var displayName: String {
        concreteScope?.displayName ?? "All"
    }

    func localizedDisplayName(_ language: WidgetLanguage) -> String {
        switch self {
        case .all:
            return language.text("全部", "All")
        case .codex:
            return "Codex"
        case .claudeCode:
            return "Claude Code"
        case .antigravity:
            return "Antigravity"
        }
    }

    static func storedIdentifier(_ raw: String) -> RuntimeViewScope? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized == "all" {
            return .all
        }
        return RuntimeScope.storedIdentifier(normalized).map(Self.init)
    }

    static func availableScopes(for visibleScopes: [RuntimeScope]) -> [RuntimeViewScope] {
        let ordered = visibleScopes.isEmpty ? [.codex] : visibleScopes
        if ordered.count >= 2 {
            return [.all] + ordered.map(Self.init)
        }
        return ordered.map(Self.init)
    }

    static func resolved(
        preferred: RuntimeViewScope,
        visibleScopes: [RuntimeScope],
        defaultWhenMultiRuntime: RuntimeViewScope = .all
    ) -> RuntimeViewScope {
        let available = availableScopes(for: visibleScopes)
        if available.contains(preferred) {
            return preferred
        }
        if available.contains(defaultWhenMultiRuntime) {
            return defaultWhenMultiRuntime
        }
        return available.first ?? .codex
    }
}

enum UsageTrendDimension: String, CaseIterable, Identifiable, Equatable {
    case model
    case runtime

    var id: String { rawValue }
}

struct BottleneckQuota: Equatable {
    let scope: RuntimeScope
    let groupName: String?
    let windowLabel: String
    let remainingPercent: Double
    let resetsAt: Date?
}

struct RuntimeQuotaOverviewRow: Identifiable, Equatable {
    let scope: RuntimeScope
    let status: RuntimeMenuStatus
    let quotaReadSucceeded: Bool
    let fiveHour: RateWindow?
    let sevenDay: RateWindow?
    let monthly: RateWindow?
    let quotaGroups: [QuotaGroupSnapshot]?

    var id: String { scope.runtimeId }

    var isAuthoritativelyUnlimited: Bool {
        quotaReadSucceeded
            && fiveHour == nil
            && sevenDay == nil
            && monthly == nil
            && (quotaGroups?.allSatisfy { !$0.hasAnyWindow } ?? true)
    }

    var secondaryGroupSummary: String? {
        quotaGroups?
            .first(where: { !$0.isPrimary && $0.hasAnyWindow })
            .flatMap { group in
                guard let pct = group.lowestRemainingPercent else { return nil }
                return "3P \(formatQuotaCompactPercent(pct))"
            }
    }

    var lowestRemainingPercent: Double? {
        var candidates: [Double] = []
        if let groups = quotaGroups, !groups.isEmpty {
            for group in groups {
                if let p = group.fiveHourQuota?.remainingPercent { candidates.append(p) }
                if let p = group.sevenDayQuota?.remainingPercent { candidates.append(p) }
            }
        } else {
            if let p = fiveHour?.remainingPercent { candidates.append(p) }
            if let p = sevenDay?.remainingPercent { candidates.append(p) }
        }
        if let p = monthly?.remainingPercent { candidates.append(p) }
        return candidates.min()
    }
}

struct AggregateQuotaSummary: Equatable {
    let rows: [RuntimeQuotaOverviewRow]
    let availableQuotaCount: Int
    let totalRuntimeCount: Int
    let lowestFiveHour: RateWindow?
    let lowestSevenDay: RateWindow?
    let lowestMonthly: RateWindow?
    let bottleneck: BottleneckQuota?
    let earliestResetAt: Date?
    let allAuthoritativelyUnlimited: Bool
    let aggregateStatus: RuntimeMenuStatus

    static func build(
        from runtimes: [RuntimeUsageSnapshot],
        visibleScopes: [RuntimeScope],
        now: Date = Date()
    ) -> AggregateQuotaSummary {
        let orderedScopes = visibleScopes.isEmpty ? RuntimeScope.allCases : visibleScopes
        let byScope = Dictionary(uniqueKeysWithValues: runtimes.map { ($0.scope, $0) })
        let ordered = orderedScopes.map { scope in
            byScope[scope] ?? RuntimeUsageSnapshot(
                scope: scope,
                snapshot: .empty,
                status: .unavailable,
                quotaSourceLabel: "",
                usageSourceLabel: ""
            )
        }

        var rows: [RuntimeQuotaOverviewRow] = []
        var availableCount = 0
        var fiveHourCandidates: [RateWindow] = []
        var sevenDayCandidates: [RateWindow] = []
        var monthlyCandidates: [RateWindow] = []
        var allBottlenecks: [BottleneckQuota] = []
        var futureResets: [Date] = []
        var fallbackResets: [Date] = []

        func considerWindow(
            _ window: RateWindow?,
            scope: RuntimeScope,
            groupName: String?,
            label: String,
            bucket: inout [RateWindow]
        ) {
            guard let window else { return }
            bucket.append(window)
            allBottlenecks.append(BottleneckQuota(
                scope: scope,
                groupName: groupName,
                windowLabel: label,
                remainingPercent: window.remainingPercent,
                resetsAt: window.resetsAt
            ))
            if let reset = window.resetsAt {
                if reset >= now {
                    futureResets.append(reset)
                } else {
                    fallbackResets.append(reset)
                }
            }
        }

        for rt in ordered {
            let snap = rt.snapshot
            let row = RuntimeQuotaOverviewRow(
                scope: rt.scope,
                status: rt.status,
                quotaReadSucceeded: snap.quotaReadSucceeded,
                fiveHour: snap.fiveHourQuota,
                sevenDay: snap.sevenDayQuota,
                monthly: snap.monthlyQuota,
                quotaGroups: snap.quotaGroups
            )
            rows.append(row)

            let hasAnyLiveWindow = snap.fiveHourQuota != nil
                || snap.sevenDayQuota != nil
                || snap.monthlyQuota != nil
                || (snap.quotaGroups?.contains(where: \.hasAnyWindow) == true)
            if hasAnyLiveWindow || row.isAuthoritativelyUnlimited {
                availableCount += 1
            }

            if let groups = snap.quotaGroups, !groups.isEmpty {
                for group in groups {
                    let gLabel: String? = group.isPrimary ? nil : group.name
                    considerWindow(group.fiveHourQuota, scope: rt.scope, groupName: gLabel, label: "5h", bucket: &fiveHourCandidates)
                    considerWindow(group.sevenDayQuota, scope: rt.scope, groupName: gLabel, label: "7d", bucket: &sevenDayCandidates)
                }
            } else {
                considerWindow(snap.fiveHourQuota, scope: rt.scope, groupName: nil, label: "5h", bucket: &fiveHourCandidates)
                considerWindow(snap.sevenDayQuota, scope: rt.scope, groupName: nil, label: "7d", bucket: &sevenDayCandidates)
            }
            considerWindow(snap.monthlyQuota, scope: rt.scope, groupName: nil, label: "mo", bucket: &monthlyCandidates)
        }

        func minWindow(_ list: [RateWindow]) -> RateWindow? {
            list.min { lhs, rhs in
                if lhs.remainingPercent != rhs.remainingPercent {
                    return lhs.remainingPercent < rhs.remainingPercent
                }
                return (lhs.resetsAt ?? .distantFuture) < (rhs.resetsAt ?? .distantFuture)
            }
        }

        let bottleneck = allBottlenecks.min { lhs, rhs in
            if lhs.remainingPercent != rhs.remainingPercent {
                return lhs.remainingPercent < rhs.remainingPercent
            }
            if lhs.scope.runtimeId != rhs.scope.runtimeId {
                return lhs.scope.runtimeId < rhs.scope.runtimeId
            }
            if lhs.windowLabel != rhs.windowLabel {
                return lhs.windowLabel < rhs.windowLabel
            }
            return (lhs.groupName ?? "") < (rhs.groupName ?? "")
        }

        let allUnlimited = !rows.isEmpty
            && allBottlenecks.isEmpty
            && rows.contains(where: \.isAuthoritativelyUnlimited)
            && rows.allSatisfy { $0.isAuthoritativelyUnlimited || $0.status == .available }

        let aggregateStatus: RuntimeMenuStatus
        if ordered.contains(where: { $0.status == .available }) {
            aggregateStatus = .available
        } else if ordered.contains(where: { $0.status == .stale }) {
            aggregateStatus = .stale
        } else if ordered.contains(where: { $0.status == .localOnly || $0.status == .snapshotNeeded }) {
            aggregateStatus = .localOnly
        } else {
            aggregateStatus = .unavailable
        }

        return AggregateQuotaSummary(
            rows: rows,
            availableQuotaCount: availableCount,
            totalRuntimeCount: rows.count,
            lowestFiveHour: minWindow(fiveHourCandidates),
            lowestSevenDay: minWindow(sevenDayCandidates),
            lowestMonthly: minWindow(monthlyCandidates),
            bottleneck: bottleneck,
            earliestResetAt: futureResets.min() ?? fallbackResets.min(),
            allAuthoritativelyUnlimited: allUnlimited,
            aggregateStatus: aggregateStatus
        )
    }
}

func formatQuotaCompactPercent(_ value: Double?) -> String {
    guard let value else { return "--" }
    let clamped = max(0, min(100, value))
    if clamped > 0, clamped < 1 {
        return "<1%"
    }
    return "\(Int(clamped.rounded()))%"
}

func canonicalAggregateProjectKey(
    rawKey: String,
    rawName: String,
    fullPath: String
) -> (key: String, displayName: String, fullPath: String) {
    let trimmedPath = fullPath.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalizedKey = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
    let pathCandidate: String
    if !trimmedPath.isEmpty {
        pathCandidate = trimmedPath
    } else if normalizedKey.hasPrefix("/") {
        pathCandidate = normalizedKey
    } else {
        pathCandidate = ""
    }
    if !pathCandidate.isEmpty {
        let standardized = URL(fileURLWithPath: pathCandidate).standardizedFileURL.path
        let stripped = (standardized.count > 1 && standardized.hasSuffix("/"))
            ? String(standardized.dropLast())
            : standardized
        let name = URL(fileURLWithPath: stripped).lastPathComponent
        return (stripped, name.isEmpty ? stripped : name, stripped)
    }
    if normalizedKey.isEmpty
        || normalizedKey == "uncategorized"
        || normalizedKey.hasSuffix(":uncategorized")
    {
        return ("uncategorized", "未归类", "")
    }
    let fallbackName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
    return (normalizedKey, fallbackName.isEmpty ? "未归类" : fallbackName, "")
}
