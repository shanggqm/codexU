import Foundation

enum RuntimeLegacyQuotaCompatibility {
    static func secondaryWindow(in snapshot: UsageSnapshot) -> RateWindow? {
        snapshot.sevenDayQuota
    }
}

func dumpJSON(_ snapshot: MultiRuntimeUsageSnapshot) {
    let codexSnapshot = snapshot.runtime(for: .codex)?.snapshot
    var aggregateObject = runtimeJSONObject(snapshot.aggregate)
    let quotaSummary = AggregateQuotaSummary.build(
        from: snapshot.runtimes,
        visibleScopes: snapshot.runtimes.map(\.scope),
        now: snapshot.refreshedAt
    )
    aggregateObject["quotaSummary"] = aggregateQuotaSummaryJSONObject(quotaSummary)

    var object: [String: Any] = [
        "schemaVersion": 2,
        "refreshedAt": runtimeISOString(snapshot.refreshedAt) ?? "",
        "aggregate": aggregateObject,
        "runtimes": snapshot.runtimes.map { runtimeJSONObject($0) },
        "leadership": leadershipJSONObject(snapshot.leadership),
        "compat": [
            "codex": codexSnapshot.map { runtimeJSONObject($0) } ?? NSNull()
        ] as [String: Any]
    ]

    if let codexSnapshot {
        object.merge(runtimeLegacyJSONObject(codexSnapshot)) { current, _ in current }
    }

    if let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
       let text = String(data: data, encoding: .utf8) {
        print(text)
    }
}

private func aggregateQuotaSummaryJSONObject(_ summary: AggregateQuotaSummary) -> [String: Any] {
    [
        "availableQuotaCount": summary.availableQuotaCount,
        "totalRuntimeCount": summary.totalRuntimeCount,
        "aggregateStatus": summary.aggregateStatus.rawValue,
        "allAuthoritativelyUnlimited": summary.allAuthoritativelyUnlimited,
        "lowestFiveHour": summary.lowestFiveHour.map(runtimeJSONObject) ?? NSNull(),
        "lowestSevenDay": summary.lowestSevenDay.map(runtimeJSONObject) ?? NSNull(),
        "lowestMonthly": summary.lowestMonthly.map(runtimeJSONObject) ?? NSNull(),
        "earliestResetAt": runtimeJSONValue(runtimeISOString(summary.earliestResetAt)),
        "bottleneck": summary.bottleneck.map { b in
            [
                "scope": b.scope.runtimeId,
                "groupName": runtimeJSONValue(b.groupName),
                "windowLabel": b.windowLabel,
                "remainingPercent": b.remainingPercent,
                "resetsAt": runtimeJSONValue(runtimeISOString(b.resetsAt))
            ] as [String: Any]
        } ?? NSNull(),
        "runtimes": summary.rows.map { row in
            [
                "scope": row.scope.runtimeId,
                "status": row.status.rawValue,
                "quotaReadSucceeded": row.quotaReadSucceeded,
                "isAuthoritativelyUnlimited": row.isAuthoritativelyUnlimited,
                "fiveHour": row.fiveHour.map(runtimeJSONObject) ?? NSNull(),
                "sevenDay": row.sevenDay.map(runtimeJSONObject) ?? NSNull(),
                "monthly": row.monthly.map(runtimeJSONObject) ?? NSNull(),
                "secondaryGroupSummary": runtimeJSONValue(row.secondaryGroupSummary)
            ] as [String: Any]
        }
    ]
}

private func leadershipJSONObject(_ snapshot: LeadershipDashboardSnapshot) -> [String: Any] {
    let today = snapshot.todayReport
    return [
        "modelVersion": snapshot.modelVersion,
        "refreshedAt": runtimeISOString(snapshot.refreshedAt) ?? "",
        "defaultReport": snapshot.defaultReport.map { leadershipJSONObject($0) } ?? NSNull(),
        "today": today.map { report in
            [
                "agentCount": runtimeJSONValue(report.agentCount),
                "aiHours": runtimeJSONValue(report.aiHours)
            ] as [String: Any]
        } ?? NSNull(),
        "reports": snapshot.reports.map { leadershipJSONObject($0) }
    ] as [String: Any]
}

private func leadershipJSONObject(_ report: LeadershipReport) -> [String: Any] {
    [
        "period": report.period.rawValue,
        "score": runtimeJSONValue(report.score),
        "coreScore": runtimeJSONValue(report.coreScore),
        "title": report.title.map { title in
            [
                "level": title.level,
                "name": title.name,
                "lowerBound": title.lowerBound,
                "upperBound": title.upperBound
            ] as [String: Any]
        } ?? NSNull(),
        "maturity": report.maturity,
        "evidenceCoverage": report.evidenceCoverage,
        "activeDayCount": report.activeDayCount,
        "agentCount": runtimeJSONValue(report.agentCount),
        "aiHours": runtimeJSONValue(report.aiHours),
        "autonomousHours": runtimeJSONValue(report.autonomousHours),
        "averageParallelism": runtimeJSONValue(report.averageParallelism),
        "peakConcurrency": runtimeJSONValue(report.peakConcurrency),
        "projectCount": report.projectCount,
        "dimensions": report.dimensions.map { dimension in
            [
                "kind": dimension.kind.rawValue,
                "score": dimension.score,
                "confidence": dimension.confidence,
                "summaryValue": dimension.summaryValue
            ] as [String: Any]
        },
        "dailyPoints": report.dailyPoints.map { point in
            [
                "day": runtimeISOString(point.day) ?? "",
                "agentCount": point.agentCount,
                "aiHours": point.aiHours,
                "peakConcurrency": point.peakConcurrency
            ] as [String: Any]
        },
        "projects": report.projects.map { project in
            [
                "id": project.projectID,
                "name": project.projectName,
                "agentCount": project.agentCount,
                "aiHours": project.aiHours,
                "autonomousHours": project.autonomousHours
            ] as [String: Any]
        }
    ] as [String: Any]
}

private func runtimeJSONObject(_ runtime: RuntimeUsageSnapshot) -> [String: Any] {
    [
        "id": runtime.id,
        "scope": runtime.scope.rawValue,
        "displayName": runtime.displayName,
        "status": runtime.status.rawValue,
        "quotaSourceLabel": runtime.quotaSourceLabel,
        "usageSourceLabel": runtime.usageSourceLabel,
        "snapshot": runtimeJSONObject(runtime.snapshot)
    ] as [String: Any]
}

private func runtimeJSONObject(_ snapshot: UsageSnapshot) -> [String: Any] {
    var object = runtimeLegacyJSONObject(snapshot)
    object["refreshedAt"] = runtimeISOString(snapshot.refreshedAt) ?? ""
    object["quotaReadSucceeded"] = snapshot.quotaReadSucceeded
    object["quotaWindows"] = [
        "fiveHour": snapshot.fiveHourQuota.map(runtimeJSONObject) ?? NSNull(),
        "sevenDay": snapshot.sevenDayQuota.map(runtimeJSONObject) ?? NSNull(),
        "monthly": snapshot.monthlyQuota.map(runtimeJSONObject) ?? NSNull()
    ] as [String: Any]
    if let groups = snapshot.quotaGroups {
        object["quotaGroups"] = groups.map { group in
            [
                "id": group.id,
                "name": group.name,
                "isPrimary": group.isPrimary,
                "fiveHour": group.fiveHourQuota.map(runtimeJSONObject) ?? NSNull(),
                "sevenDay": group.sevenDayQuota.map(runtimeJSONObject) ?? NSNull(),
                "modelSummary": runtimeJSONValue(group.modelSummary)
            ] as [String: Any]
        }
    }
    object["messages"] = snapshot.messages
    return object
}

private func runtimeLegacyJSONObject(_ snapshot: UsageSnapshot) -> [String: Any] {
    var object: [String: Any] = [:]

    if let account = snapshot.account {
        object["account"] = [
            "type": account.type,
            "planType": runtimeJSONValue(account.planType),
            "emailPresent": account.emailPresent
        ] as [String: Any]
    }

    if let primary = snapshot.fiveHourQuota {
        object["primary"] = runtimeJSONObject(primary)
    }

    if let secondary = RuntimeLegacyQuotaCompatibility.secondaryWindow(in: snapshot) {
        object["secondary"] = runtimeJSONObject(secondary)
    }

    if let credits = snapshot.credits {
        object["credits"] = [
            "hasCredits": credits.hasCredits,
            "unlimited": credits.unlimited,
            "balance": runtimeJSONValue(credits.balance),
            "resetCredits": runtimeJSONValue(credits.resetCredits),
            "resetCreditDetails": credits.resetCreditDetails.map { details in
                details.map { detail in
                    ["expiresAt": runtimeJSONValue(runtimeISOString(detail.expiresAt))]
                }
            } ?? NSNull()
        ] as [String: Any]
    }

    if let local = snapshot.local {
        object["local"] = runtimeJSONObject(local)
    }

    if let taskBoard = snapshot.taskBoard {
        object["taskBoard"] = runtimeJSONObject(taskBoard)
    }

    return object
}

private func runtimeJSONObject(_ window: RateWindow) -> [String: Any] {
    [
        "usedPercent": window.usedPercent,
        "remainingPercent": window.remainingPercent,
        "windowDurationMins": runtimeJSONValue(window.windowDurationMins),
        "resetsAt": runtimeJSONValue(runtimeISOString(window.resetsAt))
    ] as [String: Any]
}

private func runtimeJSONObject(_ local: LocalUsage) -> [String: Any] {
    var object: [String: Any] = [
        "todayTokens": local.todayTokens,
        "sevenDayTokens": local.sevenDayTokens,
        "lifetimeTokens": local.lifetimeTokens,
        "threadCount": local.threadCount,
        "lastUpdatedAt": runtimeJSONValue(runtimeISOString(local.lastUpdatedAt)),
        "dailyBuckets": local.dailyBuckets.map { bucket in
            [
                "day": bucket.id,
                "label": bucket.label,
                "tokens": bucket.tokens
            ] as [String: Any]
        },
        "toolUsages": local.toolUsages.prefix(20).map { runtimeJSONObject($0) },
        "skillUsages": local.skillUsages.prefix(20).map { runtimeJSONObject($0) }
    ]

    if let detailed = local.detailedUsage {
        object["detailedUsage"] = [
            "today": runtimeJSONObject(detailed.today),
            "sevenDay": runtimeJSONObject(detailed.sevenDay),
            "month": runtimeJSONObject(detailed.month),
            "lifetime": runtimeJSONObject(detailed.lifetime),
            "parsedFileCount": detailed.parsedFileCount,
            "tokenEventCount": detailed.tokenEventCount
        ] as [String: Any]
    }

    if let history = local.inferencePerformance {
        object["inferencePerformance"] = [
            "source": "local-rollout-observed-call",
            "storage": "local-application-support",
            "recordingStartedAt": runtimeISOString(history.recordingStartedAt) ?? "",
            "periods": [
                "today": history.today.map { runtimeJSONObject($0) } ?? NSNull(),
                "sevenDays": history.sevenDays.map { runtimeJSONObject($0) } ?? NSNull(),
                "twentyEightDays": history.twentyEightDays.map { runtimeJSONObject($0) } ?? NSNull()
            ] as [String: Any]
        ] as [String: Any]
    }

    if let trend = local.usageTrend {
        let modelTrends: Any = trend.modelTrends.map { trends in
            trends.map { modelTrend in
                [
                    "id": modelTrend.id,
                    "model": modelTrend.model ?? NSNull(),
                    "dayCount": modelTrend.dayBuckets.count,
                    "activeDayCount": modelTrend.activeDayCount,
                    "sevenDay": runtimeJSONObject(modelTrend.summary.sevenDay),
                    "dailyAverageTokens": modelTrend.summary.dailyAverageTokens,
                    "changePercent": runtimeJSONValue(modelTrend.summary.changePercent)
                ] as [String: Any]
            }
        } ?? NSNull()
        let modelSeries: Any = trend.modelTrends.map { _ in
            ModelUsageAreaSeriesBuilder.build(from: trend).map { series in
                [
                    "id": series.id,
                    "model": runtimeJSONValue(series.model),
                    "isAggregate": series.isAggregate,
                    "dayCount": series.dayBuckets.count,
                    "activeDayCount": series.activeDayCount,
                    "sourceQuality": series.sourceQuality.rawValue,
                    "costAvailable": series.costAvailable,
                    "usesReferencePricing": series.usesReferencePricing,
                    "dayBuckets": series.dayBuckets.map { bucket in
                        [
                            "day": bucket.id,
                            "tokens": bucket.tokens,
                            "estimatedCostUSD": runtimeJSONValue(series.costAvailable ? bucket.usage.estimatedCostUSD : nil)
                        ] as [String: Any]
                    }
                ] as [String: Any]
            }
        } ?? NSNull()
        object["usageTrend"] = [
            "sourceQuality": trend.sourceQuality.rawValue,
            "dayCount": trend.dayBuckets.count,
            "activeDayCount": trend.activeDayCount,
            "sevenDay": runtimeJSONObject(trend.summary.sevenDay),
            "dailyAverageTokens": trend.summary.dailyAverageTokens,
            "peakDay": trend.summary.peakDay.map { bucket in
                [
                    "day": bucket.id,
                    "tokens": bucket.tokens,
                    "estimatedCostUSD": bucket.usage.estimatedCostUSD
                ] as [String: Any]
            } ?? NSNull(),
            "modelAttribution": trend.modelTrends == nil ? "unsupported" : "available",
            "modelTrends": modelTrends,
            "modelSeries": modelSeries,
            "changePercent": runtimeJSONValue(trend.summary.changePercent),
            "isNewActivity": trend.summary.isNewActivity,
            "month": runtimeJSONObject(trend.month),
            "projectedMonthCostUSD": runtimeJSONValue(trend.projectedMonthCostUSD)
        ] as [String: Any]
    }

    if let projectBoard = local.projectBoard {
        object["projectBoard"] = [
            "recentProjects": projectBoard.recentProjects.prefix(8).map { runtimeJSONObject($0) },
            "allProjects": projectBoard.allProjects.prefix(8).map { runtimeJSONObject($0) }
        ] as [String: Any]
    }

    return object
}

private func runtimeJSONObject(_ performance: ModelInferencePerformance) -> [String: Any] {
    [
        "period": performance.period.rawValue,
        "coverageDayCount": performance.coverageDayCount,
        "totalCallCount": performance.totalCallCount,
        "totalOutputTokens": performance.totalOutputTokens,
        "totalReasoningOutputTokens": performance.totalReasoningOutputTokens,
        "totalVisibleOutputTokens": performance.totalVisibleOutputTokens,
        "overallReasoningTokenShare": performance.overallReasoningTokenShare,
        "overallReasoningTriggerRate": runtimeJSONValue(performance.overallReasoningTriggerRate),
        "usWorkdayStartHour": runtimeJSONValue(performance.usWorkdayStartHour),
        "comboDrifts": (performance.comboDrifts ?? []).map { drift in
            [
                "id": drift.id,
                "model": drift.model,
                "effort": drift.effort,
                "totalCallCount": drift.totalCallCount,
                "baselineThroughput": drift.baselineThroughput,
                "baselineReasoningShare": drift.baselineReasoningShare,
                "baselineP50ReasoningTokens": drift.baselineP50ReasoningTokens,
                "baselineTriggerRate": drift.baselineTriggerRate,
                "currentLevel": drift.currentLevel.rawValue,
                "currentRiskScore": runtimeJSONValue(drift.currentRiskScore),
                "currentShareDeltaPercent": runtimeJSONValue(drift.currentShareDeltaPercent),
                "currentThroughputDeltaPercent": runtimeJSONValue(drift.currentThroughputDeltaPercent),
                "currentExpectedReasoningShare": runtimeJSONValue(drift.currentExpectedReasoningShare),
                "currentDistinctSessionCount": runtimeJSONValue(drift.currentDistinctSessionCount),
                "currentIsSingleSessionCapped": runtimeJSONValue(drift.currentIsSingleSessionCapped),
                "baselineVolatilityCV": runtimeJSONValue(drift.baselineVolatilityCV),
                "fastestHourOfDay": runtimeJSONValue(drift.fastestHourOfDay),
                "slowestHourOfDay": runtimeJSONValue(drift.slowestHourOfDay),
                "riskyHoursOfDay": drift.riskyHoursOfDay,
                "hourlyBucketCount": drift.hourlyBuckets.count,
                "dailyBucketCount": drift.dailyBuckets.count,
                "intradayBucketCount": drift.intradayHourlyBuckets.count
            ] as [String: Any]
        },
        "contextScopes": (performance.contextScopes ?? []).map { scope in
            [
                "id": scope.id,
                "model": runtimeJSONValue(scope.model),
                "effort": runtimeJSONValue(scope.effort),
                "totalSampleCount": scope.totalSampleCount,
                "cacheImpactSampleCount": scope.cacheImpactSampleCount,
                "cacheMissSlowdownMultiplier": runtimeJSONValue(scope.cacheMissSlowdownMultiplier),
                "cacheMissAverageUncachedTokens": runtimeJSONValue(scope.cacheMissAverageUncachedTokens),
                "buckets": scope.buckets.map { b in
                    [
                        "id": b.id,
                        "callCount": b.callCount,
                        "p50DurationSeconds": b.p50DurationSeconds,
                        "p90DurationSeconds": b.p90DurationSeconds,
                        "effectiveOutputTokensPerSecond": b.effectiveOutputTokensPerSecond,
                        "averageCacheHitRate": b.averageCacheHitRate
                    ] as [String: Any]
                },
                "cacheImpactTiers": scope.cacheImpactTiers.map { t in
                    [
                        "kind": t.kind.rawValue,
                        "callCount": t.callCount,
                        "p50DurationSeconds": t.p50DurationSeconds,
                        "p90DurationSeconds": t.p90DurationSeconds,
                        "effectiveOutputTokensPerSecond": t.effectiveOutputTokensPerSecond,
                        "averageUncachedInputTokens": t.averageUncachedInputTokens
                    ] as [String: Any]
                }
            ] as [String: Any]
        },
        "groups": performance.groups.map { group in
            [
                "id": group.id,
                "model": group.model,
                "effort": group.effort,
                "callCount": group.callCount,
                "averageDailyCallCount": group.averageDailyCallCount,
                "averageDurationSeconds": group.averageDurationSeconds,
                "p50DurationSeconds": group.p50DurationSeconds,
                "p90DurationSeconds": group.p90DurationSeconds,
                "effectiveOutputTokensPerSecond": group.effectiveOutputTokensPerSecond,
                "visibleOutputTokensPerSecond": group.visibleOutputTokensPerSecond,
                "outputTokens": group.outputTokens,
                "reasoningOutputTokens": group.clampedReasoningOutputTokens,
                "visibleOutputTokens": group.visibleOutputTokens,
                "reasoningTokenShare": group.reasoningTokenShare,
                "averageOutputTokensPerCall": group.averageOutputTokensPerCall,
                "averageReasoningTokensPerCall": group.averageReasoningTokensPerCall,
                "averageVisibleOutputTokensPerCall": group.averageVisibleOutputTokensPerCall,
                "reasoningCallCount": runtimeJSONValue(group.reasoningCallCount),
                "reasoningTriggerRate": runtimeJSONValue(group.reasoningTriggerRate),
                "p50ReasoningTokens": runtimeJSONValue(group.p50ReasoningTokens),
                "p90ReasoningTokens": runtimeJSONValue(group.p90ReasoningTokens),
                "p50VisibleOutputTokens": runtimeJSONValue(group.p50VisibleOutputTokens),
                "p90VisibleOutputTokens": runtimeJSONValue(group.p90VisibleOutputTokens)
            ] as [String: Any]
        }
    ] as [String: Any]
}

private func runtimeJSONObject(_ taskBoard: TaskBoard) -> [String: Any] {
    [
        "refreshedAt": runtimeISOString(taskBoard.refreshedAt) ?? "",
        "totalCount": taskBoard.totalCount,
        "columns": taskBoard.columns.map { column in
            [
                "id": column.id.rawValue,
                "title": column.title,
                "count": column.count,
                "items": column.items.map { item in
                    [
                        "id": item.id,
                        "code": item.code,
                        "title": item.title,
                        "detail": item.detail,
                        "chip": item.chip,
                        "runtimeState": item.runtimeState.rawValue,
                        "isRealtime": item.isRealtime,
                        "sourceKind": item.sourceKind.rawValue,
                        "displayState": item.displayState.rawValue,
                        "stateBasis": item.stateBasis.rawValue,
                        "rawStatus": runtimeJSONValue(item.rawStatus),
                        "nextRunAt": runtimeJSONValue(runtimeISOString(item.nextRunAt)),
                        "updatedAt": runtimeJSONValue(runtimeISOString(item.updatedAt)),
                        "tokens": runtimeJSONValue(item.tokens)
                    ] as [String: Any]
                }
            ] as [String: Any]
        }
    ] as [String: Any]
}

private func runtimeJSONObject(_ usage: PricedTokenUsage) -> [String: Any] {
    [
        "tokens": [
            "inputTokens": usage.tokens.inputTokens,
            "cachedInputTokens": usage.tokens.cachedInputTokens,
            "cacheWriteInputTokens": usage.tokens.cacheWriteInputTokens,
            "uncachedInputTokens": usage.tokens.uncachedInputTokens,
            "outputTokens": usage.tokens.outputTokens,
            "reasoningOutputTokens": usage.tokens.reasoningOutputTokens,
            "totalTokens": usage.tokens.totalTokens,
            "visibleTotalTokens": usage.tokens.visibleTotalTokens
        ] as [String: Any],
        "estimatedCostUSD": usage.estimatedCostUSD,
        "usesReferencePricing": usage.usesReferencePricing
    ] as [String: Any]
}

private func runtimeJSONObject(_ project: ProjectUsage) -> [String: Any] {
    [
        "name": project.name,
        "fullPath": project.fullPath,
        "tokens": project.tokens,
        "estimatedCostUSD": runtimeJSONValue(project.estimatedCostUSD),
        "threadCount": project.threadCount,
        "lastActiveAt": runtimeJSONValue(runtimeISOString(project.lastActiveAt)),
        "sourceQuality": project.sourceQuality.rawValue
    ] as [String: Any]
}

private func runtimeJSONObject(_ tool: ToolUsage) -> [String: Any] {
    [
        "name": tool.name,
        "category": tool.category,
        "callCount": tool.callCount,
        "estimatedTokens": runtimeJSONValue(tool.estimatedTokens),
        "estimatedCostUSD": runtimeJSONValue(tool.estimatedCostUSD)
    ] as [String: Any]
}

private func runtimeJSONObject(_ skill: SkillUsage) -> [String: Any] {
    [
        "name": skill.name,
        "path": skill.path,
        "sourceLabel": skill.sourceLabel,
        "loadCount": skill.loadCount,
        "threadCount": skill.threadCount,
        "staticTokenEstimate": runtimeJSONValue(skill.staticTokenEstimate),
        "staticByteCount": runtimeJSONValue(skill.staticByteCount),
        "lastLoadedAt": runtimeJSONValue(runtimeISOString(skill.lastLoadedAt))
    ] as [String: Any]
}

private func runtimeJSONValue<T>(_ value: T?) -> Any {
    value ?? NSNull()
}

private func runtimeISOString(_ date: Date?) -> String? {
    guard let date else { return nil }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.string(from: date)
}
