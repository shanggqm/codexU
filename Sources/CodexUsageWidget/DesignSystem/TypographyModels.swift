import SwiftUI

enum AppFontSizeLevel: Int, CaseIterable, Identifiable, Equatable, Codable {
    case compact = 0
    case standard = 1
    case comfortable = 2
    case large = 3

    static let defaultLevel: AppFontSizeLevel = .standard
    static let storageKey = "codexU.fontSizeLevel"

    var id: Int { rawValue }

    var storageIdentifier: String {
        switch self {
        case .compact: return "compact"
        case .standard: return "standard"
        case .comfortable: return "comfortable"
        case .large: return "large"
        }
    }

    init?(storageIdentifier: String) {
        switch storageIdentifier {
        case "compact": self = .compact
        case "standard": self = .standard
        case "comfortable": self = .comfortable
        case "large": self = .large
        default: return nil
        }
    }

    static func storedOrDefault(defaults: UserDefaults = .standard) -> AppFontSizeLevel {
        if let raw = defaults.string(forKey: storageKey),
           let level = AppFontSizeLevel(storageIdentifier: raw) {
            return level
        }
        return .defaultLevel
    }

    func persist(defaults: UserDefaults = .standard) {
        defaults.set(storageIdentifier, forKey: Self.storageKey)
    }

    func localizedTitle(_ language: WidgetLanguage) -> String {
        switch self {
        case .compact: return language.text("紧凑", "Compact")
        case .standard: return language.text("标准", "Standard")
        case .comfortable: return language.text("舒适", "Comfortable")
        case .large: return language.text("大号", "Large")
        }
    }

    func localizedSummary(_ language: WidgetLanguage) -> String {
        switch self {
        case .compact:
            return language.text("紧凑 · 高信息密度，严守 10pt 底线", "Compact · denser layout with 10pt minimum")
        case .standard:
            return language.text("标准 · 对齐 macOS 13pt 正文基准", "Standard · aligned with macOS 13pt body")
        case .comfortable:
            return language.text("舒适 · 14pt 正文，适合外接大屏", "Comfortable · 14pt body for external displays")
        case .large:
            return language.text("大号 · 15.5pt 正文，远视距更轻松", "Large · 15.5pt body for effortless reading")
        }
    }
}

enum AppFontWeightLevel: Int, CaseIterable, Identifiable, Equatable, Codable {
    case light = 0
    case regular = 1
    case medium = 2
    case bold = 3

    static let defaultLevel: AppFontWeightLevel = .regular
    static let storageKey = "codexU.fontWeightLevel"

    var id: Int { rawValue }

    var storageIdentifier: String {
        switch self {
        case .light: return "light"
        case .regular: return "regular"
        case .medium: return "medium"
        case .bold: return "bold"
        }
    }

    init?(storageIdentifier: String) {
        switch storageIdentifier {
        case "light": self = .light
        case "regular": self = .regular
        case "medium": self = .medium
        case "bold": self = .bold
        default: return nil
        }
    }

    static func storedOrDefault(defaults: UserDefaults = .standard) -> AppFontWeightLevel {
        if let raw = defaults.string(forKey: storageKey),
           let level = AppFontWeightLevel(storageIdentifier: raw) {
            return level
        }
        return .defaultLevel
    }

    func persist(defaults: UserDefaults = .standard) {
        defaults.set(storageIdentifier, forKey: Self.storageKey)
    }

    func steppedUpForLegibilityWeight(_ legibilityWeight: LegibilityWeight?) -> AppFontWeightLevel {
        guard legibilityWeight == .bold else { return self }
        return AppFontWeightLevel(rawValue: min(rawValue + 1, AppFontWeightLevel.bold.rawValue)) ?? .bold
    }

    func localizedTitle(_ language: WidgetLanguage) -> String {
        switch self {
        case .light: return language.text("纤细", "Light")
        case .regular: return language.text("标准", "Regular")
        case .medium: return language.text("清晰", "Medium")
        case .bold: return language.text("加粗", "Bold")
        }
    }

    func localizedSummary(_ language: WidgetLanguage) -> String {
        switch self {
        case .light:
            return language.text("纤细 · 轻盈通透，适合高分 Retina 屏", "Light · airy strokes for Retina displays")
        case .regular:
            return language.text("标准 · 常规正文，克制强调", "Regular · native macOS contrast and restraint")
        case .medium:
            return language.text("清晰 · 笔画更扎实，适合外接屏与浅色玻璃", "Medium · firmer strokes for external monitors")
        case .bold:
            return language.text("加粗 · 高对比强调与视力辅助", "Bold · high emphasis and enhanced legibility")
        }
    }
}

enum AppTextRole: CaseIterable, Hashable {
    case heroMetric
    case kpiMetric
    case metricEmphasis
    case sectionTitle
    case body
    case bodyEmphasis
    case callout
    case calloutMetric
    case footnote
    case footnoteMetric
    case caption
    case captionMetric

    var defaultDesign: Font.Design {
        switch self {
        case .heroMetric, .kpiMetric, .metricEmphasis, .calloutMetric, .footnoteMetric, .captionMetric:
            return .rounded
        case .sectionTitle, .body, .bodyEmphasis, .callout, .footnote, .caption:
            return .default
        }
    }

    var usesMonospacedDigits: Bool {
        switch self {
        case .heroMetric, .kpiMetric, .metricEmphasis, .calloutMetric, .footnoteMetric, .captionMetric:
            return true
        case .sectionTitle, .body, .bodyEmphasis, .callout, .footnote, .caption:
            return false
        }
    }
}

struct TypographyLayoutMetrics: Equatable {
    let overviewVisualCanvasHeight: CGFloat
    let overviewBottomBandHeight: CGFloat
    let overviewFactRowSpacing: CGFloat
    let overviewFactTileHeight: CGFloat
    let overviewColumnVerticalSpacing: CGFloat
    let overviewLeadershipColumnWidth: CGFloat
    let overviewQuotaColumnWidth: CGFloat
    let inferencePulseStripHeight: CGFloat
    let widgetMinWidth: CGFloat
    let settingsWindowWidth: CGFloat
    let settingsAccessoryColumnWidth: CGFloat
    let dashboardCardHeaderHeight: CGFloat
    let dashboardTabMinWidth: CGFloat

    var overviewContentHeight: CGFloat {
        overviewVisualCanvasHeight + overviewColumnVerticalSpacing + overviewBottomBandHeight
    }

    static func resolve(for sizeLevel: AppFontSizeLevel) -> TypographyLayoutMetrics {
        switch sizeLevel {
        case .compact:
            return TypographyLayoutMetrics(
                overviewVisualCanvasHeight: 145,
                overviewBottomBandHeight: 93,
                overviewFactRowSpacing: 5,
                overviewFactTileHeight: 44,
                overviewColumnVerticalSpacing: 10,
                overviewLeadershipColumnWidth: 154,
                overviewQuotaColumnWidth: 154,
                inferencePulseStripHeight: 44,
                widgetMinWidth: 820,
                settingsWindowWidth: 480,
                settingsAccessoryColumnWidth: 220,
                dashboardCardHeaderHeight: 28,
                dashboardTabMinWidth: 84
            )
        case .standard:
            return TypographyLayoutMetrics(
                overviewVisualCanvasHeight: 156,
                overviewBottomBandHeight: 101,
                overviewFactRowSpacing: 5,
                overviewFactTileHeight: 48,
                overviewColumnVerticalSpacing: 10,
                overviewLeadershipColumnWidth: 158,
                overviewQuotaColumnWidth: 156,
                inferencePulseStripHeight: 48,
                widgetMinWidth: 820,
                settingsWindowWidth: 500,
                settingsAccessoryColumnWidth: 224,
                dashboardCardHeaderHeight: 30,
                dashboardTabMinWidth: 88
            )
        case .comfortable:
            return TypographyLayoutMetrics(
                overviewVisualCanvasHeight: 168,
                overviewBottomBandHeight: 111,
                overviewFactRowSpacing: 5,
                overviewFactTileHeight: 53,
                overviewColumnVerticalSpacing: 10,
                overviewLeadershipColumnWidth: 172,
                overviewQuotaColumnWidth: 168,
                inferencePulseStripHeight: 52,
                widgetMinWidth: 860,
                settingsWindowWidth: 520,
                settingsAccessoryColumnWidth: 232,
                dashboardCardHeaderHeight: 32,
                dashboardTabMinWidth: 94
            )
        case .large:
            return TypographyLayoutMetrics(
                overviewVisualCanvasHeight: 182,
                overviewBottomBandHeight: 123,
                overviewFactRowSpacing: 5,
                overviewFactTileHeight: 59,
                overviewColumnVerticalSpacing: 10,
                overviewLeadershipColumnWidth: 188,
                overviewQuotaColumnWidth: 180,
                inferencePulseStripHeight: 58,
                widgetMinWidth: 900,
                settingsWindowWidth: 540,
                settingsAccessoryColumnWidth: 240,
                dashboardCardHeaderHeight: 34,
                dashboardTabMinWidth: 102
            )
        }
    }
}

struct ResolvedTypographyTokens: Equatable {
    static let minimumAllowedPointSize: CGFloat = 10.0

    let sizeLevel: AppFontSizeLevel
    let weightLevel: AppFontWeightLevel
    let effectiveWeightLevel: AppFontWeightLevel
    let layout: TypographyLayoutMetrics

    static let `default` = ResolvedTypographyTokens.resolve(
        sizeLevel: .defaultLevel,
        weightLevel: .defaultLevel,
        legibilityWeight: nil
    )

    static func resolve(
        sizeLevel: AppFontSizeLevel,
        weightLevel: AppFontWeightLevel,
        legibilityWeight: LegibilityWeight? = nil
    ) -> ResolvedTypographyTokens {
        ResolvedTypographyTokens(
            sizeLevel: sizeLevel,
            weightLevel: weightLevel,
            effectiveWeightLevel: weightLevel.steppedUpForLegibilityWeight(legibilityWeight),
            layout: TypographyLayoutMetrics.resolve(for: sizeLevel)
        )
    }

    func size(for role: AppTextRole) -> CGFloat {
        switch (role, sizeLevel) {
        case (.heroMetric, .compact): return 24
        case (.heroMetric, .standard): return 26
        case (.heroMetric, .comfortable): return 28
        case (.heroMetric, .large): return 30

        case (.kpiMetric, .compact): return 20
        case (.kpiMetric, .standard): return 22
        case (.kpiMetric, .comfortable): return 24
        case (.kpiMetric, .large): return 26

        case (.metricEmphasis, .compact): return 15
        case (.metricEmphasis, .standard): return 16
        case (.metricEmphasis, .comfortable): return 18
        case (.metricEmphasis, .large): return 20

        case (.sectionTitle, .compact), (.body, .compact), (.bodyEmphasis, .compact): return 12
        case (.sectionTitle, .standard), (.body, .standard), (.bodyEmphasis, .standard): return 13
        case (.sectionTitle, .comfortable), (.body, .comfortable), (.bodyEmphasis, .comfortable): return 14
        case (.sectionTitle, .large), (.body, .large), (.bodyEmphasis, .large): return 15.5

        case (.callout, .compact), (.calloutMetric, .compact): return 11
        case (.callout, .standard), (.calloutMetric, .standard): return 12
        case (.callout, .comfortable), (.calloutMetric, .comfortable): return 13
        case (.callout, .large), (.calloutMetric, .large): return 14.5

        case (.footnote, .compact), (.footnoteMetric, .compact): return 10
        case (.footnote, .standard), (.footnoteMetric, .standard): return 11
        case (.footnote, .comfortable), (.footnoteMetric, .comfortable): return 12
        case (.footnote, .large), (.footnoteMetric, .large): return 13

        case (.caption, .compact), (.captionMetric, .compact): return 10
        case (.caption, .standard), (.captionMetric, .standard): return 10
        case (.caption, .comfortable), (.captionMetric, .comfortable): return 11
        case (.caption, .large), (.captionMetric, .large): return 12
        }
    }

    /// Numeric CSS-like weight rank (300..700) used both for Font.Weight mapping and monotonic self-tests.
    func weightRank(for role: AppTextRole) -> Int {
        switch (role, effectiveWeightLevel) {
        case (.heroMetric, .light): return 300
        case (.heroMetric, .regular): return 500
        case (.heroMetric, .medium): return 600
        case (.heroMetric, .bold): return 700

        case (.kpiMetric, .light), (.metricEmphasis, .light): return 400
        case (.kpiMetric, .regular), (.metricEmphasis, .regular): return 500
        case (.kpiMetric, .medium), (.metricEmphasis, .medium): return 600
        case (.kpiMetric, .bold), (.metricEmphasis, .bold): return 700

        case (.sectionTitle, .light): return 500
        case (.sectionTitle, .regular): return 600
        case (.sectionTitle, .medium): return 600
        case (.sectionTitle, .bold): return 700

        case (.body, .light), (.callout, .light): return 300
        case (.body, .regular), (.callout, .regular): return 400
        case (.body, .medium), (.callout, .medium): return 500
        case (.body, .bold), (.callout, .bold): return 600

        case (.bodyEmphasis, .light), (.calloutMetric, .light), (.footnoteMetric, .light): return 400
        case (.bodyEmphasis, .regular), (.calloutMetric, .regular), (.footnoteMetric, .regular): return 500
        case (.bodyEmphasis, .medium), (.calloutMetric, .medium), (.footnoteMetric, .medium): return 600
        case (.bodyEmphasis, .bold), (.calloutMetric, .bold), (.footnoteMetric, .bold): return 700

        case (.footnote, .light): return 300
        case (.footnote, .regular): return 400
        case (.footnote, .medium): return 400
        case (.footnote, .bold): return 500

        case (.caption, .light), (.captionMetric, .light): return 400
        case (.caption, .regular), (.captionMetric, .regular): return 500
        case (.caption, .medium), (.captionMetric, .medium): return 500
        case (.caption, .bold), (.captionMetric, .bold): return 600
        }
    }

    func weight(for role: AppTextRole) -> Font.Weight {
        switch weightRank(for: role) {
        case ...300: return .light
        case 400: return .regular
        case 500: return .medium
        case 600: return .semibold
        default: return .bold
        }
    }

    func font(_ role: AppTextRole, design: Font.Design? = nil) -> Font {
        .system(
            size: size(for: role),
            weight: weight(for: role),
            design: design ?? role.defaultDesign
        )
    }

    func iconFont(
        _ role: AppTextRole,
        weightOverride: Font.Weight? = nil,
        scale: CGFloat = 1.0
    ) -> Font {
        .system(
            size: max(Self.minimumAllowedPointSize, (size(for: role) * scale).rounded(.toNearestOrAwayFromZero)),
            weight: weightOverride ?? weight(for: role)
        )
    }

    func scaledSize(_ standardPointSize: CGFloat, minimum: CGFloat = ResolvedTypographyTokens.minimumAllowedPointSize) -> CGFloat {
        let delta: CGFloat
        switch sizeLevel {
        case .compact: delta = -1.0
        case .standard: delta = 0.0
        case .comfortable: delta = 1.0
        case .large: delta = 2.0
        }
        return max(minimum, standardPointSize + delta)
    }
}
