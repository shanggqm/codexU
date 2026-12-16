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
        let synced = try? WarehouseScheduler.runBoundedSync(context: context, deadlineSeconds: 12)
        let runtimeSnapshots = registry.providers.map { provider -> RuntimeUsageSnapshot in
            if let synced {
                let quota = provider.loadQuotaSnapshot(context: context)
                let tasks = provider.loadTaskBoard(context: context)
                let warehouseLocal: LocalUsage? = (provider.scope == .codex) ? synced.codex : synced.claude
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
            }
            return provider.loadSnapshot(context: context)
        }
        let refreshedAt = Date()
        let aggregate = aggregator.aggregate(runtimeSnapshots, at: refreshedAt)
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
