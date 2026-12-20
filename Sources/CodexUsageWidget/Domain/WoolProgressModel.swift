import SwiftUI

struct SubscriptionMilestone: Identifiable, Equatable {
    let id: String
    let title: String
    let amountUSD: Double
}

struct WoolMonthProjection: Equatable {
    let projectedMonthCostUSD: Double
    let rolling30DayCostUSD: Double?
    let usesEarlyMonthSmoothing: Bool
}

enum WoolProgressScale {
    /// Unified smooth log-scale pivot (`f(v) = log1p(v / 40) / log1p(cap / 40)`).
    /// Keeps $20 / $100 / $200 / $500 evenly spaced without edge clipping or piecewise kinks.
    static let logPivotUSD: Double = 40.0
    static let defaultCeilingUSD: Double = 10_000.0
    private static let ceilingSteps: [Double] = [10_000, 30_000, 100_000, 300_000, 1_000_000]

    static let codexMilestones: [SubscriptionMilestone] = [
        SubscriptionMilestone(id: "plus", title: "Plus", amountUSD: 20),
        SubscriptionMilestone(id: "pro100", title: "Pro 100", amountUSD: 100),
        SubscriptionMilestone(id: "pro200", title: "Pro 200", amountUSD: 200),
        SubscriptionMilestone(id: "pro500", title: "Pro 500", amountUSD: 500)
    ]

    static let claudeCodeMilestones: [SubscriptionMilestone] = [
        SubscriptionMilestone(id: "pro", title: "Pro", amountUSD: 20),
        SubscriptionMilestone(id: "max", title: "Max", amountUSD: 100),
        SubscriptionMilestone(id: "ultra", title: "Ultra", amountUSD: 200)
    ]

    static let antigravityMilestones: [SubscriptionMilestone] = [
        SubscriptionMilestone(id: "ai-pro", title: "AI Pro", amountUSD: 20),
        SubscriptionMilestone(id: "ultra-5x", title: "Ultra 5×", amountUSD: 100),
        SubscriptionMilestone(id: "ultra-20x", title: "Ultra 20×", amountUSD: 200)
    ]

    static func milestones(for scope: RuntimeScope) -> [SubscriptionMilestone] {
        switch scope {
        case .codex:
            return codexMilestones
        case .claudeCode:
            return claudeCodeMilestones
        case .antigravity:
            return antigravityMilestones
        }
    }

    /// Returns true only when local account metadata explicitly proves usage-based API billing
    /// rather than a flat subscription (avoids misleading "value payback" framing for API-key users).
    static func isPayAsYouGoAccount(_ account: AccountInfo?, scope: RuntimeScope) -> Bool {
        guard scope == .codex, let account else { return false }
        let rawType = account.type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if rawType == "apikey" || rawType == "api_key" || rawType == "amazonbedrock" || rawType == "gcp" {
            return true
        }
        let rawPlan = (account.planType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return rawPlan.contains("usage_based")
    }

    static func ceilingUSD(for currentCostUSD: Double, milestones: [SubscriptionMilestone]) -> Double {
        let minCap = max(defaultCeilingUSD, (milestones.map(\.amountUSD).max() ?? 500) * 2)
        guard currentCostUSD.isFinite, currentCostUSD > minCap else {
            return minCap
        }
        if let step = ceilingSteps.first(where: { $0 >= currentCostUSD * 1.15 }) {
            return max(minCap, step)
        }
        let millions = ceil((currentCostUSD * 1.15) / 1_000_000.0)
        return max(minCap, millions * 1_000_000.0)
    }

    static func normalizedFraction(for amountUSD: Double, ceilingUSD: Double) -> Double {
        guard ceilingUSD.isFinite, ceilingUSD > 0, amountUSD.isFinite else { return 0 }
        let clamped = max(0, min(amountUSD, ceilingUSD))
        let denom = log1p(ceilingUSD / logPivotUSD)
        guard denom > 0 else { return 0 }
        return min(max(log1p(clamped / logPivotUSD) / denom, 0), 1)
    }

    static func highestReachedMilestoneIndex(
        costUSD: Double,
        milestones: [SubscriptionMilestone]
    ) -> Int? {
        guard costUSD.isFinite else { return nil }
        var reached: Int?
        for (index, milestone) in milestones.enumerated() where costUSD >= milestone.amountUSD {
            reached = index
        }
        return reached
    }

    /// Maps up to 4 milestones onto existing v1 palette tokens (3 milestone colors + `accent.secondaryStrong`)
    /// so community and built-in palette packages require zero schema migration.
    static func milestoneColor(at index: Int, tokens: ResolvedVisualTokens) -> Color {
        if index < tokens.data.milestones.count {
            return tokens.data.milestones[index].color
        }
        return tokens.accent.secondaryStrong.color
    }

    static func monthProjection(
        monthCostUSD: Double?,
        dayBuckets: [UsageDayBucket]?,
        now: Date,
        calendar: Calendar = .current
    ) -> WoolMonthProjection? {
        guard let daysInMonth = calendar.range(of: .day, in: .month, for: now)?.count,
              daysInMonth > 0 else {
            return nil
        }
        let dayOfMonth = max(1, calendar.component(.day, from: now))

        let rolling30Cost: Double?
        let rolling30WindowDays: Int
        if let buckets = dayBuckets, !buckets.isEmpty {
            let tail = buckets.suffix(30)
            let sum = tail.reduce(0.0) { $0 + max(0, $1.usage.estimatedCostUSD) }
            rolling30Cost = sum > 0 ? sum : nil
            rolling30WindowDays = max(1, tail.count)
        } else {
            rolling30Cost = nil
            rolling30WindowDays = 30
        }

        // On days 1-2 of a calendar month, fall back to rolling 30-day run-rate if available
        // so single-day early bursts don't produce noisy end-of-month spikes.
        if dayOfMonth < 3, let r30 = rolling30Cost {
            let projected = r30 / Double(rolling30WindowDays) * Double(daysInMonth)
            return WoolMonthProjection(
                projectedMonthCostUSD: projected,
                rolling30DayCostUSD: r30,
                usesEarlyMonthSmoothing: true
            )
        }

        guard let monthCost = monthCostUSD, monthCost.isFinite, monthCost > 0 else {
            if let r30 = rolling30Cost {
                let projected = r30 / Double(rolling30WindowDays) * Double(daysInMonth)
                return WoolMonthProjection(
                    projectedMonthCostUSD: projected,
                    rolling30DayCostUSD: r30,
                    usesEarlyMonthSmoothing: true
                )
            }
            return nil
        }

        let projected = monthCost / Double(dayOfMonth) * Double(daysInMonth)
        return WoolMonthProjection(
            projectedMonthCostUSD: projected,
            rolling30DayCostUSD: rolling30Cost,
            usesEarlyMonthSmoothing: false
        )
    }
}

enum WoolProgressSelfTest {
    static func run() -> Bool {
        var failures: [String] = []
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            if !condition() { failures.append(message) }
        }

        // 1. Runtime-specific milestones
        let codex = WoolProgressScale.milestones(for: .codex)
        let claude = WoolProgressScale.milestones(for: .claudeCode)
        let antigravity = WoolProgressScale.milestones(for: .antigravity)
        expect(codex.map(\.amountUSD) == [20, 100, 200, 500], "Codex milestones should cover $20/$100/$200/$500")
        expect(codex.last?.title == "Pro 500", "Codex top milestone should be Pro 500")
        expect(claude.map(\.title) == ["Pro", "Max", "Ultra"] && claude.map(\.amountUSD) == [20, 100, 200],
               "Claude Code milestones should use Pro / Max / Ultra ($20/$100/$200)")
        expect(antigravity.map(\.title) == ["AI Pro", "Ultra 5×", "Ultra 20×"] && antigravity.map(\.amountUSD) == [20, 100, 200],
               "Antigravity milestones should use AI Pro / Ultra 5× / Ultra 20× ($20/$100/$200)")

        // 2. Smooth log scale geometry & non-collision at default $10K ceiling
        let cap = WoolProgressScale.ceilingUSD(for: 1_928, milestones: codex)
        expect(cap == 10_000, "Default ceiling should stay $10,000 up to $10K (got \(cap))")
        let f0 = WoolProgressScale.normalizedFraction(for: 0, ceilingUSD: cap)
        let f20 = WoolProgressScale.normalizedFraction(for: 20, ceilingUSD: cap)
        let f100 = WoolProgressScale.normalizedFraction(for: 100, ceilingUSD: cap)
        let f200 = WoolProgressScale.normalizedFraction(for: 200, ceilingUSD: cap)
        let f500 = WoolProgressScale.normalizedFraction(for: 500, ceilingUSD: cap)
        let fCap = WoolProgressScale.normalizedFraction(for: cap, ceilingUSD: cap)
        expect(f0 == 0 && fCap == 1, "Scale endpoints must map to [0, 1]")
        expect(f20 > 0.06 && f20 < 0.09, "$20 should sit clearly away from the left edge (~7.3%, got \(f20))")
        expect(f20 < f100 && f100 < f200 && f200 < f500 && f500 < fCap, "Milestones must be strictly monotonic")
        expect((f100 - f20) > 0.12 && (f200 - f100) > 0.08 && (f500 - f200) > 0.12,
               "Adjacent milestones must retain comfortable visual spacing")

        // 3. Stepped ceiling escalation above $10K
        expect(WoolProgressScale.ceilingUSD(for: 12_000, milestones: codex) == 30_000,
               "Cost above $10K should step ceiling up to $30K")
        expect(WoolProgressScale.ceilingUSD(for: 35_000, milestones: codex) == 100_000,
               "Cost above $30K should step ceiling up to $100K")
        let f20At30K = WoolProgressScale.normalizedFraction(for: 20, ceilingUSD: 30_000)
        expect(f20At30K > 0.05, "$20 should still avoid edge collision at $30K ceiling (got \(f20At30K))")

        // 4. Highest reached milestone index
        expect(WoolProgressScale.highestReachedMilestoneIndex(costUSD: 19.99, milestones: codex) == nil, "Below $20 reaches no milestone")
        expect(WoolProgressScale.highestReachedMilestoneIndex(costUSD: 20, milestones: codex) == 0, "$20 reaches Plus (0)")
        expect(WoolProgressScale.highestReachedMilestoneIndex(costUSD: 250, milestones: codex) == 2, "$250 reaches Pro 200 (2)")
        expect(WoolProgressScale.highestReachedMilestoneIndex(costUSD: 500, milestones: codex) == 3, "$500 reaches Pro 500 (3)")

        // 5. PAYG detection guardrail
        let chatgptPro = AccountInfo(type: "chatgpt", planType: "promax", emailPresent: true)
        let apiKeyAcc = AccountInfo(type: "apiKey", planType: nil, emailPresent: false)
        let bedrockAcc = AccountInfo(type: "amazonBedrock", planType: nil, emailPresent: false)
        let usageBasedBiz = AccountInfo(type: "chatgpt", planType: "self_serve_business_usage_based", emailPresent: true)
        let agWorkspace = AccountInfo(type: "workspace_or_no_buckets", planType: "workspace_or_no_buckets", emailPresent: false)
        expect(!WoolProgressScale.isPayAsYouGoAccount(chatgptPro, scope: .codex), "ChatGPT Pro 500 is a subscription")
        expect(WoolProgressScale.isPayAsYouGoAccount(apiKeyAcc, scope: .codex), "Codex apiKey must switch to API estimate mode")
        expect(WoolProgressScale.isPayAsYouGoAccount(bedrockAcc, scope: .codex), "Codex Bedrock must switch to API estimate mode")
        expect(WoolProgressScale.isPayAsYouGoAccount(usageBasedBiz, scope: .codex), "Codex usage-based business must switch to API estimate mode")
        expect(!WoolProgressScale.isPayAsYouGoAccount(agWorkspace, scope: .antigravity), "Antigravity workspace could be Team seat; do not assume PAYG")

        // 6. Early-month debounced projection vs mid-month MTD projection
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let day1 = utcCal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12))!
        let day15 = utcCal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12))!
        let syntheticBuckets: [UsageDayBucket] = (0..<30).map { (offset: Int) -> UsageDayBucket in
            let d = utcCal.date(byAdding: .day, value: offset - 29, to: day1)!
            return UsageDayBucket(
                id: "d-\(offset)",
                date: d,
                usage: PricedTokenUsage(tokens: .zero, estimatedCostUSD: 20.0),
                sourceQuality: .detailed
            )
        }
        // Day 1 spike ($200 on day 1 would project $6,200 naive, but debounces to 30d run-rate $20*31 = $620)
        if let early = WoolProgressScale.monthProjection(monthCostUSD: 200, dayBuckets: syntheticBuckets, now: day1, calendar: utcCal) {
            expect(early.usesEarlyMonthSmoothing, "Day 1 with 30d history should enable early-month smoothing")
            expect(abs(early.projectedMonthCostUSD - 620.0) < 1e-6, "Early-month projection should use 30d run-rate $620 (got \(early.projectedMonthCostUSD))")
            expect(abs((early.rolling30DayCostUSD ?? 0) - 600.0) < 1e-6, "Rolling 30d sum should equal $600")
        } else {
            failures.append("Early-month projection should not be nil")
        }
        if let mid = WoolProgressScale.monthProjection(monthCostUSD: 300, dayBuckets: syntheticBuckets, now: day15, calendar: utcCal) {
            expect(!mid.usesEarlyMonthSmoothing, "Day 15 should use direct MTD run-rate")
            expect(abs(mid.projectedMonthCostUSD - 620.0) < 1e-6, "Day 15 $300 MTD should project $620 for 31-day month (got \(mid.projectedMonthCostUSD))")
        } else {
            failures.append("Mid-month projection should not be nil")
        }

        if failures.isEmpty {
            print("wool progress self-test passed")
            return true
        }
        failures.forEach { print("wool progress self-test failed: \($0)") }
        return false
    }
}
