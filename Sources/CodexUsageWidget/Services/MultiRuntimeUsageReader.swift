import Foundation

final class MultiRuntimeUsageReader {
    private let registry: RuntimeProviderRegistry
    private let aggregator: AgentUsageAggregator

    init(
        registry: RuntimeProviderRegistry = RuntimeProviderRegistry(),
        aggregator: AgentUsageAggregator = AgentUsageAggregator()
    ) {
        self.registry = registry
        self.aggregator = aggregator
    }

    func load(
        statisticsPreference: StatisticsTimeZonePreference = .default,
        generation: UInt64 = 0
    ) -> MultiRuntimeUsageSnapshot {
        let span = PerformanceMonitor.shared.begin(.runtimeLoad)
        let context = RuntimeLoadContext.live(statisticsPreference: statisticsPreference)
        let activeScopes = registry.providers.map(\.scope)
        let synced = try? WarehouseScheduler.runBoundedSync(
            context: context,
            deadlineSeconds: 12,
            aggregateScopes: activeScopes
        )
        let runtimeSnapshots = registry.providers.map { provider -> RuntimeUsageSnapshot in
            if let synced {
                let quota = provider.loadQuotaSnapshot(context: context)
                let tasks = provider.loadTaskBoard(context: context)
                let warehouseLocal: LocalUsage?
                switch provider.scope {
                case .codex:
                    warehouseLocal = synced.codex
                case .claudeCode:
                    warehouseLocal = synced.claude
                case .antigravity:
                    warehouseLocal = synced.antigravity
                }
                if let warehouseLocal {
                    let merged = quota.snapshot
                        .replacingLocal(warehouseLocal, observedAt: warehouseLocal.lastUpdatedAt ?? context.now)
                        .replacingTaskBoard(tasks)
                    return RuntimeUsageSnapshot(
                        scope: provider.scope,
                        snapshot: merged,
                        status: merged.quotaReadSucceeded ? quota.status : .localOnly,
                        quotaSourceLabel: quota.quotaSourceLabel,
                        usageSourceLabel: "Local warehouse"
                    )
                }
                if provider.scope == .antigravity {
                    // Avoid invoking `agy usage --json` a second time when local records are absent.
                    let merged = quota.snapshot.replacingTaskBoard(tasks)
                    return RuntimeUsageSnapshot(
                        scope: provider.scope,
                        snapshot: merged,
                        status: merged.quotaReadSucceeded ? quota.status : .unavailable,
                        quotaSourceLabel: quota.quotaSourceLabel,
                        usageSourceLabel: ""
                    )
                }
            }
            return provider.loadSnapshot(context: context)
        }
        let refreshedAt = Date()
        let aggregate = aggregator.aggregate(
            runtimeSnapshots,
            scopes: activeScopes,
            at: refreshedAt,
            statistics: context.statistics,
            precomputedWarehouseLocal: synced?.aggregate
        )
        let leadership = synced?.leadership ?? LeadershipDataReader().load(context: context)
        let snapshot = MultiRuntimeUsageSnapshot(
            refreshedAt: refreshedAt,
            runtimes: runtimeSnapshots,
            aggregate: aggregate,
            leadership: leadership,
            statisticsIdentity: StatisticsIdentity(
                preference: context.statistics.preference,
                resolvedIdentifier: context.statistics.resolvedIdentifier,
                generation: generation,
                now: context.now
            )
        )
        PerformanceMonitor.shared.end(span)
        return snapshot
    }

    func loadTaskBoard(
        scope: RuntimeScope,
        statisticsPreference: StatisticsTimeZonePreference = .default
    ) -> TaskBoard? {
        let span = PerformanceMonitor.shared.begin(.taskLoad)
        let context = RuntimeLoadContext.live(statisticsPreference: statisticsPreference)
        let board = registry.provider(for: scope)?.loadTaskBoard(context: context)
        PerformanceMonitor.shared.end(span, success: board != nil)
        return board
    }

    func loadQuota(scope: RuntimeScope, context: RuntimeLoadContext) -> RuntimeUsageSnapshot? {
        registry.provider(for: scope)?.loadQuotaSnapshot(context: context)
    }

    // The caller serializes local loads: legacy analytics caches have one owner.
    func loadLocal(scope: RuntimeScope, context: RuntimeLoadContext) -> RuntimeUsageSnapshot? {
        registry.provider(for: scope)?.loadLocalSnapshot(context: context)
    }
}
