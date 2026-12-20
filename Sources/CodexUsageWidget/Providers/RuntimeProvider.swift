import Foundation

struct RuntimeLoadContext {
    let now: Date
    let homeDirectory: URL
    let cacheDirectory: URL
    let statistics: StatisticsContext

    static func live(
        now: Date = Date(),
        statisticsPreference: StatisticsTimeZonePreference = .default
    ) -> RuntimeLoadContext {
        let environment = ProcessInfo.processInfo.environment
        let home = environment["CODEXU_HOME_OVERRIDE"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser
        let cache = environment["CODEXU_CACHE_OVERRIDE"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("codexU", isDirectory: true)
            ?? home.appendingPathComponent("Library/Caches/codexU", isDirectory: true)
        return RuntimeLoadContext(
            now: now,
            homeDirectory: home,
            cacheDirectory: cache,
            statistics: StatisticsContext(preference: statisticsPreference, now: now)
        )
    }
}

protocol RuntimeUsageProvider {
    var scope: RuntimeScope { get }
    func loadSnapshot(context: RuntimeLoadContext) -> RuntimeUsageSnapshot
    func loadQuotaSnapshot(context: RuntimeLoadContext) -> RuntimeUsageSnapshot
    func loadLocalSnapshot(context: RuntimeLoadContext) -> RuntimeUsageSnapshot
    func loadTaskBoard(context: RuntimeLoadContext) -> TaskBoard?
}

extension RuntimeUsageProvider {
    // Compatibility for external/test providers; production providers override both
    // methods so quota requests never enter the history parsing path.
    func loadQuotaSnapshot(context: RuntimeLoadContext) -> RuntimeUsageSnapshot {
        loadSnapshot(context: context)
    }

    func loadLocalSnapshot(context: RuntimeLoadContext) -> RuntimeUsageSnapshot {
        loadSnapshot(context: context)
    }
}

struct RuntimeProviderRegistry {
    let providers: [any RuntimeUsageProvider]

    init(providers: [any RuntimeUsageProvider]? = nil) {
        let baseProviders = providers ?? [
            CodexRuntimeProvider(),
            ClaudeCodeRuntimeProvider(),
            AntigravityRuntimeProvider()
        ]
        let filters = ProcessInfo.processInfo.environment["CODEXU_RUNTIME_FILTER"]?
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            ?? []
        if filters.isEmpty {
            self.providers = baseProviders
        } else {
            self.providers = baseProviders.filter { provider in
                filters.contains(provider.scope.runtimeId) || filters.contains(provider.scope.rawValue.lowercased())
            }
        }
    }

    func provider(for scope: RuntimeScope) -> (any RuntimeUsageProvider)? {
        providers.first { $0.scope == scope }
    }
}

struct CodexRuntimeProvider: RuntimeUsageProvider {
    let scope: RuntimeScope = .codex

    func loadSnapshot(context: RuntimeLoadContext) -> RuntimeUsageSnapshot {
        let snapshot = CodexUsageReader().load(context: context)
        return runtimeSnapshot(snapshot)
    }

    func loadQuotaSnapshot(context: RuntimeLoadContext) -> RuntimeUsageSnapshot {
        runtimeSnapshot(CodexUsageReader().loadQuota(context: context))
    }

    func loadLocalSnapshot(context: RuntimeLoadContext) -> RuntimeUsageSnapshot {
        runtimeSnapshot(CodexUsageReader().loadLocal(context: context))
    }

    private func runtimeSnapshot(_ snapshot: UsageSnapshot) -> RuntimeUsageSnapshot {
        let status: RuntimeMenuStatus
        if snapshot.quotaReadSucceeded {
            status = .available
        } else if snapshot.local != nil {
            status = .localOnly
        } else {
            status = .unavailable
        }

        return RuntimeUsageSnapshot(
            scope: scope,
            snapshot: snapshot,
            status: status,
            quotaSourceLabel: "Codex app-server + local records",
            usageSourceLabel: "Codex local state"
        )
    }

    func loadTaskBoard(context: RuntimeLoadContext) -> TaskBoard? {
        CodexUsageReader().loadTaskBoard(context: context)
    }
}
