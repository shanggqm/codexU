import Foundation

struct AntigravityRuntimeProvider: RuntimeUsageProvider {
    let scope: RuntimeScope = .antigravity

    func loadSnapshot(context: RuntimeLoadContext) -> RuntimeUsageSnapshot {
        let quotaResult = AntigravityQuotaReader().read(context: context)
        let local = (try? WarehouseScheduler.runBoundedSync(context: context, deadlineSeconds: 8))?.antigravity
        let board = AntigravityTaskReader().loadTaskBoard(context: context)
        return makeSnapshot(context: context, quotaResult: quotaResult, local: local, taskBoard: board)
    }

    func loadQuotaSnapshot(context: RuntimeLoadContext) -> RuntimeUsageSnapshot {
        let quotaResult = AntigravityQuotaReader().read(context: context)
        return makeSnapshot(context: context, quotaResult: quotaResult, local: nil, taskBoard: nil)
    }

    func loadLocalSnapshot(context: RuntimeLoadContext) -> RuntimeUsageSnapshot {
        let local = (try? WarehouseScheduler.runBoundedSync(context: context, deadlineSeconds: 8))?.antigravity
        let messages = local == nil ? ["暂无 Antigravity 本机用量记录"] : []
        let snapshot = UsageSnapshot(
            refreshedAt: local?.lastUpdatedAt ?? context.now,
            account: AccountInfo(type: "local", planType: "Antigravity", emailPresent: false),
            limitId: scope.runtimeId,
            limitName: "Antigravity local",
            quotaReadSucceeded: false,
            fiveHourQuota: nil,
            sevenDayQuota: nil,
            monthlyQuota: nil,
            credits: nil,
            cloudLifetimeTokens: nil,
            local: local,
            taskBoard: nil,
            messages: messages,
            quotaGroups: nil
        )
        return RuntimeUsageSnapshot(
            scope: scope,
            snapshot: snapshot,
            status: local == nil ? .unavailable : .localOnly,
            quotaSourceLabel: "Local records; quota needs agy CLI",
            usageSourceLabel: "Local warehouse"
        )
    }

    func loadTaskBoard(context: RuntimeLoadContext) -> TaskBoard? {
        AntigravityTaskReader().loadTaskBoard(context: context)
    }

    private func makeSnapshot(
        context: RuntimeLoadContext,
        quotaResult: AntigravityQuotaReadResult,
        local: LocalUsage?,
        taskBoard: TaskBoard?
    ) -> RuntimeUsageSnapshot {
        var messages: [String] = []
        let hasLocalRoots = !AntigravitySourceRoots.existingRoots(home: context.homeDirectory).isEmpty
        if local == nil && !hasLocalRoots {
            messages.append("暂无 Antigravity 本机用量记录")
        }

        switch quotaResult {
        case let .available(primary, allGroups, _):
            let snapshot = UsageSnapshot(
                refreshedAt: context.now,
                account: AccountInfo(type: "google", planType: "Antigravity", emailPresent: false),
                limitId: primary.id,
                limitName: primary.name,
                quotaReadSucceeded: true,
                fiveHourQuota: primary.fiveHourQuota,
                sevenDayQuota: primary.sevenDayQuota,
                monthlyQuota: nil,
                credits: nil,
                cloudLifetimeTokens: nil,
                local: local,
                taskBoard: taskBoard,
                messages: messages,
                quotaGroups: allGroups
            )
            return RuntimeUsageSnapshot(
                scope: scope,
                snapshot: snapshot,
                status: .available,
                quotaSourceLabel: "agy usage + local records",
                usageSourceLabel: "Local warehouse"
            )

        case let .stale(primary, allGroups, capturedAt, _):
            messages.append("agy usage 超时，已保留上次结果")
            let snapshot = UsageSnapshot(
                refreshedAt: capturedAt,
                account: AccountInfo(type: "google", planType: "Antigravity", emailPresent: false),
                limitId: primary.id,
                limitName: primary.name,
                quotaReadSucceeded: true,
                fiveHourQuota: primary.fiveHourQuota,
                sevenDayQuota: primary.sevenDayQuota,
                monthlyQuota: nil,
                credits: nil,
                cloudLifetimeTokens: nil,
                local: local,
                taskBoard: taskBoard,
                messages: messages,
                quotaGroups: allGroups
            )
            return RuntimeUsageSnapshot(
                scope: scope,
                snapshot: snapshot,
                status: .stale,
                quotaSourceLabel: "agy usage · stale",
                usageSourceLabel: "Local warehouse"
            )

        case .noBucketsOnPlan:
            messages.append("当前套餐无 5h/7d 独立配额桶")
            let snapshot = UsageSnapshot(
                refreshedAt: context.now,
                account: AccountInfo(type: "workspace_or_no_buckets", planType: "workspace_or_no_buckets", emailPresent: false),
                limitId: scope.runtimeId,
                limitName: "Antigravity plan",
                quotaReadSucceeded: true,
                fiveHourQuota: nil,
                sevenDayQuota: nil,
                monthlyQuota: nil,
                credits: nil,
                cloudLifetimeTokens: nil,
                local: local,
                taskBoard: taskBoard,
                messages: messages,
                quotaGroups: nil
            )
            return RuntimeUsageSnapshot(
                scope: scope,
                snapshot: snapshot,
                status: .available,
                quotaSourceLabel: "No 5h/7d buckets on plan",
                usageSourceLabel: "Local warehouse"
            )

        case .cliMissing:
            messages.append("未检测到 agy CLI")
            let snapshot = UsageSnapshot(
                refreshedAt: local?.lastUpdatedAt ?? context.now,
                account: nil,
                limitId: scope.runtimeId,
                limitName: "Antigravity local",
                quotaReadSucceeded: false,
                fiveHourQuota: nil,
                sevenDayQuota: nil,
                monthlyQuota: nil,
                credits: nil,
                cloudLifetimeTokens: nil,
                local: local,
                taskBoard: taskBoard,
                messages: messages,
                quotaGroups: nil
            )
            return RuntimeUsageSnapshot(
                scope: scope,
                snapshot: snapshot,
                status: (local != nil || hasLocalRoots) ? .localOnly : .unavailable,
                quotaSourceLabel: "Local records; quota needs agy CLI",
                usageSourceLabel: "Local warehouse"
            )

        case let .failed(_, reason):
            messages.append(reason)
            let snapshot = UsageSnapshot(
                refreshedAt: local?.lastUpdatedAt ?? context.now,
                account: nil,
                limitId: scope.runtimeId,
                limitName: "Antigravity local",
                quotaReadSucceeded: false,
                fiveHourQuota: nil,
                sevenDayQuota: nil,
                monthlyQuota: nil,
                credits: nil,
                cloudLifetimeTokens: nil,
                local: local,
                taskBoard: taskBoard,
                messages: messages,
                quotaGroups: nil
            )
            return RuntimeUsageSnapshot(
                scope: scope,
                snapshot: snapshot,
                status: (local != nil || hasLocalRoots) ? .localOnly : .unavailable,
                quotaSourceLabel: "Local records; agy quota unavailable",
                usageSourceLabel: "Local warehouse"
            )
        }
    }
}
