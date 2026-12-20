import Foundation

enum RuntimeTierVisualLevel: String, CaseIterable, Codable, Equatable {
    case flagship
    case high
    case standard
    case organization
    case enterprise
    case metered
    case free
    case unclassified

    var usesOrgFrame: Bool {
        self == .organization || self == .enterprise
    }

    var usesDashedFrame: Bool {
        self == .metered
    }

    var usesMonospaceBadge: Bool {
        self == .metered
    }
}

enum RuntimeTierSource: Equatable {
    case official
    case manual
    case inferred
    case unavailable

    func localizedSummary(_ language: WidgetLanguage) -> String {
        switch self {
        case .official:
            return language.text("官方账号自动识别", "Detected from official account")
        case .manual:
            return language.text("本机订阅设置", "Manual subscription setting")
        case .inferred:
            return language.text("由配额结构推断（可在设置中指定）", "Inferred from quota buckets (set exact tier in Settings)")
        case .unavailable:
            return language.text("暂未识别（右键或前往设置指定）", "Not detected yet (right-click or set in Settings)")
        }
    }
}

enum RuntimeMembershipTierOption: String, CaseIterable, Identifiable, Codable, Equatable {
    // Codex (OpenAI)
    case codexPro500 = "codex.pro500"
    case codexPro = "codex.pro"
    case codexPro100 = "codex.pro100"
    case codexPlus = "codex.plus"
    case codexGo = "codex.go"
    case codexTeam = "codex.team"
    case codexBusiness = "codex.business"
    case codexEnterprise = "codex.enterprise"
    case codexEdu = "codex.edu"
    case codexAPI = "codex.api"
    case codexFree = "codex.free"

    // Claude Code (Anthropic)
    case claudeMax20x = "claude.max20x"
    case claudeMax5x = "claude.max5x"
    case claudePro = "claude.pro"
    case claudeTeam = "claude.team"
    case claudeEnterprise = "claude.enterprise"
    case claudeAPI = "claude.api"
    case claudeFree = "claude.free"

    // Antigravity (Google)
    case antigravityUltra20x = "antigravity.ultra20x"
    case antigravityUltra5x = "antigravity.ultra5x"
    case antigravityAIPro = "antigravity.aipro"
    case antigravityAIPlus = "antigravity.aiplus"
    case antigravityTeamPremium = "antigravity.teampremium"
    case antigravityTeamStandard = "antigravity.teamstandard"
    case antigravityEnterprise = "antigravity.enterprise"
    case antigravityPAYG = "antigravity.payg"
    case antigravityFree = "antigravity.free"

    var id: String { rawValue }

    var scope: RuntimeScope {
        switch self {
        case .codexPro500, .codexPro, .codexPro100, .codexPlus, .codexGo,
             .codexTeam, .codexBusiness, .codexEnterprise, .codexEdu, .codexAPI, .codexFree:
            return .codex
        case .claudeMax20x, .claudeMax5x, .claudePro, .claudeTeam,
             .claudeEnterprise, .claudeAPI, .claudeFree:
            return .claudeCode
        case .antigravityUltra20x, .antigravityUltra5x, .antigravityAIPro, .antigravityAIPlus,
             .antigravityTeamPremium, .antigravityTeamStandard, .antigravityEnterprise,
             .antigravityPAYG, .antigravityFree:
            return .antigravity
        }
    }

    static func options(for scope: RuntimeScope) -> [RuntimeMembershipTierOption] {
        allCases.filter { $0.scope == scope }
    }

    var visualLevel: RuntimeTierVisualLevel {
        switch self {
        case .codexPro500, .codexPro, .claudeMax20x, .antigravityUltra20x:
            return .flagship
        case .codexPro100, .claudeMax5x, .antigravityUltra5x, .antigravityTeamPremium:
            return .high
        case .codexPlus, .codexGo, .claudePro, .antigravityAIPro, .antigravityAIPlus:
            return .standard
        case .codexTeam, .codexBusiness, .codexEdu, .claudeTeam, .antigravityTeamStandard:
            return .organization
        case .codexEnterprise, .claudeEnterprise, .antigravityEnterprise:
            return .enterprise
        case .codexAPI, .claudeAPI, .antigravityPAYG:
            return .metered
        case .codexFree, .claudeFree, .antigravityFree:
            return .free
        }
    }

    var shortLabel: String {
        switch self {
        case .codexPro500: return "PRO 500"
        case .codexPro: return "PRO"
        case .codexPro100: return "PRO 100"
        case .codexPlus: return "PLUS"
        case .codexGo: return "GO"
        case .codexTeam: return "TEAM"
        case .codexBusiness: return "BIZ"
        case .codexEnterprise: return "ENT"
        case .codexEdu: return "EDU"
        case .codexAPI: return "API"
        case .codexFree: return "FREE"
        case .claudeMax20x: return "20X"
        case .claudeMax5x: return "5X"
        case .claudePro: return "PRO"
        case .claudeTeam: return "TEAM"
        case .claudeEnterprise: return "ENT"
        case .claudeAPI: return "API"
        case .claudeFree: return "FREE"
        case .antigravityUltra20x: return "ULTRA"
        case .antigravityUltra5x: return "5X"
        case .antigravityAIPro: return "PRO"
        case .antigravityAIPlus: return "PLUS"
        case .antigravityTeamPremium: return "TEAM+"
        case .antigravityTeamStandard: return "TEAM"
        case .antigravityEnterprise: return "ENT"
        case .antigravityPAYG: return "PAYG"
        case .antigravityFree: return "FREE"
        }
    }

    func displayName(_ language: WidgetLanguage) -> String {
        switch self {
        case .codexPro500: return "ChatGPT Pro ($500)"
        case .codexPro: return "ChatGPT Pro ($200)"
        case .codexPro100: return "ChatGPT Pro 100 ($100)"
        case .codexPlus: return "ChatGPT Plus ($20)"
        case .codexGo: return "ChatGPT Go"
        case .codexTeam: return "ChatGPT Team"
        case .codexBusiness: return "ChatGPT Business"
        case .codexEnterprise: return "ChatGPT Enterprise"
        case .codexEdu: return "ChatGPT Edu"
        case .codexAPI: return language.text("API Key（按量计费）", "API Key (Usage-based)")
        case .codexFree: return language.text("Free（免费版）", "Free")
        case .claudeMax20x: return "Claude Max 20x ($200)"
        case .claudeMax5x: return "Claude Max 5x ($100)"
        case .claudePro: return "Claude Pro ($20)"
        case .claudeTeam: return "Claude Team"
        case .claudeEnterprise: return "Claude Enterprise"
        case .claudeAPI: return language.text("API / Bedrock / Vertex（按量）", "API / Bedrock / Vertex")
        case .claudeFree: return language.text("Free（免费版）", "Free")
        case .antigravityUltra20x: return "Google AI Ultra ($200)"
        case .antigravityUltra5x: return "Google AI Ultra 5× ($100)"
        case .antigravityAIPro: return "Google AI Pro ($20)"
        case .antigravityAIPlus: return "Google AI Plus"
        case .antigravityTeamPremium: return language.text("Team Premium（5× 团队）", "Team Premium (5×)")
        case .antigravityTeamStandard: return "Team Standard"
        case .antigravityEnterprise: return "Gemini Enterprise"
        case .antigravityPAYG: return language.text("Workspace PAYG / BYOK（按量）", "Workspace PAYG / BYOK")
        case .antigravityFree: return language.text("Free / Starter（免费）", "Free / Starter")
        }
    }
}

struct ResolvedRuntimeMembershipTier: Equatable {
    let scope: RuntimeScope
    let visualLevel: RuntimeTierVisualLevel
    let shortLabel: String?
    let fullName: String
    let source: RuntimeTierSource
    let matchedOption: RuntimeMembershipTierOption?

    var hasVisibleBadge: Bool {
        guard let shortLabel else { return false }
        return !shortLabel.isEmpty && visualLevel != .unclassified
    }

    func tooltipText(language: WidgetLanguage) -> String {
        let title = "\(scope.displayName) · \(fullName)"
        let sourceLine = "\(language.text("来源", "Source"))：\(source.localizedSummary(language))"
        let actionHint = language.text("左键切换视图 · 右键设置会员等级", "Click to switch view · Right-click to set tier")
        return [title, sourceLine, actionHint].joined(separator: "\n")
    }
}

enum RuntimeMembershipTierResolver {
    static func resolve(
        scope: RuntimeScope,
        runtimeSnapshot: RuntimeUsageSnapshot?,
        manualOverride: RuntimeMembershipTierOption?,
        language: WidgetLanguage
    ) -> ResolvedRuntimeMembershipTier {
        if let manualOverride, manualOverride.scope == scope {
            return ResolvedRuntimeMembershipTier(
                scope: scope,
                visualLevel: manualOverride.visualLevel,
                shortLabel: manualOverride.shortLabel,
                fullName: manualOverride.displayName(language),
                source: .manual,
                matchedOption: manualOverride
            )
        }

        switch scope {
        case .codex:
            return resolveCodexAutomatic(runtimeSnapshot: runtimeSnapshot, language: language)
        case .claudeCode:
            return resolveClaudeAutomatic(runtimeSnapshot: runtimeSnapshot, language: language)
        case .antigravity:
            return resolveAntigravityAutomatic(runtimeSnapshot: runtimeSnapshot, language: language)
        }
    }

    private static func resolveCodexAutomatic(
        runtimeSnapshot: RuntimeUsageSnapshot?,
        language: WidgetLanguage
    ) -> ResolvedRuntimeMembershipTier {
        guard let account = runtimeSnapshot?.snapshot.account else {
            return unclassified(scope: .codex, language: language)
        }
        if WoolProgressScale.isPayAsYouGoAccount(account, scope: .codex) {
            return fromOption(.codexAPI, source: .official, language: language)
        }
        let rawPlan = normalizedToken(account.planType)
        guard !rawPlan.isEmpty else {
            return unclassified(scope: .codex, language: language)
        }
        if rawPlan == "pro500" || rawPlan == "pro_500" || rawPlan == "pro-500" || rawPlan.contains("pro500") {
            return fromOption(.codexPro500, source: .official, language: language)
        }
        if rawPlan == "pro100" || rawPlan == "pro_100" || rawPlan == "pro-100" || rawPlan == "pro_lite" || rawPlan == "prolite" {
            return fromOption(.codexPro100, source: .official, language: language)
        }
        if rawPlan == "pro" || rawPlan == "pro200" || rawPlan == "pro_200" || rawPlan == "pro-200" {
            return fromOption(.codexPro, source: .official, language: language)
        }
        if rawPlan == "plus" {
            return fromOption(.codexPlus, source: .official, language: language)
        }
        if rawPlan == "go" {
            return fromOption(.codexGo, source: .official, language: language)
        }
        if rawPlan == "team" {
            return fromOption(.codexTeam, source: .official, language: language)
        }
        if rawPlan == "business" || rawPlan == "biz" {
            return fromOption(.codexBusiness, source: .official, language: language)
        }
        if rawPlan == "enterprise" || rawPlan.contains("enterprise") {
            return fromOption(.codexEnterprise, source: .official, language: language)
        }
        if rawPlan == "edu" || rawPlan == "education" {
            return fromOption(.codexEdu, source: .official, language: language)
        }
        if rawPlan == "free" {
            return fromOption(.codexFree, source: .official, language: language)
        }

        let compact = String(rawPlan.uppercased().prefix(8))
        return ResolvedRuntimeMembershipTier(
            scope: .codex,
            visualLevel: .standard,
            shortLabel: compact,
            fullName: account.planType?.trimmingCharacters(in: .whitespacesAndNewlines) ?? compact,
            source: .official,
            matchedOption: nil
        )
    }

    private static func resolveClaudeAutomatic(
        runtimeSnapshot: RuntimeUsageSnapshot?,
        language: WidgetLanguage
    ) -> ResolvedRuntimeMembershipTier {
        guard let account = runtimeSnapshot?.snapshot.account else {
            return unclassified(scope: .claudeCode, language: language)
        }
        let rawType = normalizedToken(account.type)
        if rawType == "apikey" || rawType == "api_key" || rawType == "bedrock" || rawType == "vertex" || rawType == "foundry" {
            return fromOption(.claudeAPI, source: .official, language: language)
        }

        let rawPlan = normalizedToken(account.planType)
        guard !rawPlan.isEmpty, rawPlan != "claude code", rawPlan != "claude_code", rawPlan != "claudecode", rawPlan != "local" else {
            return unclassified(scope: .claudeCode, language: language)
        }
        if rawPlan.contains("20x") || rawPlan == "max20" || rawPlan == "max_20x" || rawPlan == "ultra" {
            return fromOption(.claudeMax20x, source: .official, language: language)
        }
        if rawPlan.contains("5x") || rawPlan == "max5" || rawPlan == "max_5x" || rawPlan == "max" {
            return fromOption(.claudeMax5x, source: .official, language: language)
        }
        if rawPlan == "pro" {
            return fromOption(.claudePro, source: .official, language: language)
        }
        if rawPlan == "team" {
            return fromOption(.claudeTeam, source: .official, language: language)
        }
        if rawPlan.contains("enterprise") {
            return fromOption(.claudeEnterprise, source: .official, language: language)
        }
        if rawPlan == "api" || rawPlan.contains("usage_based") {
            return fromOption(.claudeAPI, source: .official, language: language)
        }
        if rawPlan == "free" {
            return fromOption(.claudeFree, source: .official, language: language)
        }
        return unclassified(scope: .claudeCode, language: language)
    }

    private static func resolveAntigravityAutomatic(
        runtimeSnapshot: RuntimeUsageSnapshot?,
        language: WidgetLanguage
    ) -> ResolvedRuntimeMembershipTier {
        guard let snap = runtimeSnapshot?.snapshot else {
            return unclassified(scope: .antigravity, language: language)
        }
        let rawPlan = normalizedToken(snap.account?.planType)
        if rawPlan == "workspace_or_no_buckets" {
            return ResolvedRuntimeMembershipTier(
                scope: .antigravity,
                visualLevel: .organization,
                shortLabel: "WS",
                fullName: language.text("Google Workspace / 无独立桶", "Google Workspace / Shared Quota"),
                source: .inferred,
                matchedOption: nil
            )
        }
        if !rawPlan.isEmpty, rawPlan != "antigravity", rawPlan != "local" {
            if rawPlan.contains("ultra") && rawPlan.contains("5") {
                return fromOption(.antigravityUltra5x, source: .official, language: language)
            }
            if rawPlan.contains("ultra") {
                return fromOption(.antigravityUltra20x, source: .official, language: language)
            }
            if rawPlan.contains("team") && rawPlan.contains("premium") {
                return fromOption(.antigravityTeamPremium, source: .official, language: language)
            }
            if rawPlan.contains("team") {
                return fromOption(.antigravityTeamStandard, source: .official, language: language)
            }
            if rawPlan.contains("enterprise") {
                return fromOption(.antigravityEnterprise, source: .official, language: language)
            }
            if rawPlan == "payg" || rawPlan == "byok" || rawPlan.contains("pay_as_you_go") {
                return fromOption(.antigravityPAYG, source: .official, language: language)
            }
            if rawPlan == "ai_pro" || rawPlan == "aipro" || rawPlan == "pro" {
                return fromOption(.antigravityAIPro, source: .official, language: language)
            }
            if rawPlan == "ai_plus" || rawPlan == "aiplus" || rawPlan == "plus" {
                return fromOption(.antigravityAIPlus, source: .official, language: language)
            }
            if rawPlan == "free" || rawPlan == "starter" {
                return fromOption(.antigravityFree, source: .official, language: language)
            }
        }

        guard snap.quotaReadSucceeded else {
            return unclassified(scope: .antigravity, language: language)
        }
        if snap.fiveHourQuota != nil {
            return ResolvedRuntimeMembershipTier(
                scope: .antigravity,
                visualLevel: .standard,
                shortLabel: language.text("付费", "PAID"),
                fullName: language.text("个人付费订阅（AI Pro / Ultra）", "Paid Consumer Plan (AI Pro / Ultra)"),
                source: .inferred,
                matchedOption: nil
            )
        }
        if snap.sevenDayQuota != nil {
            return ResolvedRuntimeMembershipTier(
                scope: .antigravity,
                visualLevel: .free,
                shortLabel: language.text("入门", "BASIC"),
                fullName: language.text("周额度套餐（Free / AI Plus）", "Weekly-Quota Plan (Free / AI Plus)"),
                source: .inferred,
                matchedOption: nil
            )
        }
        return unclassified(scope: .antigravity, language: language)
    }

    private static func fromOption(
        _ option: RuntimeMembershipTierOption,
        source: RuntimeTierSource,
        language: WidgetLanguage
    ) -> ResolvedRuntimeMembershipTier {
        ResolvedRuntimeMembershipTier(
            scope: option.scope,
            visualLevel: option.visualLevel,
            shortLabel: option.shortLabel,
            fullName: option.displayName(language),
            source: source,
            matchedOption: option
        )
    }

    private static func unclassified(
        scope: RuntimeScope,
        language: WidgetLanguage
    ) -> ResolvedRuntimeMembershipTier {
        ResolvedRuntimeMembershipTier(
            scope: scope,
            visualLevel: .unclassified,
            shortLabel: nil,
            fullName: language.text("未识别档位", "Tier not set"),
            source: .unavailable,
            matchedOption: nil
        )
    }

    private static func normalizedToken(_ value: String?) -> String {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
