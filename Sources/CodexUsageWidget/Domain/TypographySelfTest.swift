import Foundation
import SwiftUI

enum TypographySelfTest {
    static func run() -> Bool {
        var failures: [String] = []
        func expect(_ condition: Bool, _ message: String) {
            if !condition {
                failures.append(message)
            }
        }

        expect(AppFontSizeLevel.allCases.count == 4, "expected 4 font size levels")
        expect(AppFontWeightLevel.allCases.count == 4, "expected 4 font weight levels")
        expect(AppFontSizeLevel.defaultLevel == .standard, "default font size level should be standard")
        expect(AppFontWeightLevel.defaultLevel == .regular, "default font weight level should be regular")

        let defaultTokens = ResolvedTypographyTokens.default
        expect(defaultTokens.size(for: .heroMetric) == 26, "standard heroMetric should match macOS HIG largeTitle (26pt)")
        expect(defaultTokens.size(for: .kpiMetric) == 22, "standard kpiMetric should match macOS HIG title (22pt)")
        expect(defaultTokens.size(for: .sectionTitle) == 13, "standard sectionTitle should match macOS HIG headline (13pt)")
        expect(defaultTokens.size(for: .body) == 13, "standard body should match macOS HIG body (13pt)")
        expect(defaultTokens.size(for: .callout) == 12, "standard callout should match macOS HIG callout (12pt)")
        expect(defaultTokens.size(for: .footnote) == 11, "standard footnote should match macOS HIG subheadline (11pt)")
        expect(defaultTokens.size(for: .caption) == 10, "standard caption should match macOS HIG caption floor (10pt)")
        expect(defaultTokens.weightRank(for: .body) == 400, "default body weight should be Regular (400)")
        expect(defaultTokens.weightRank(for: .sectionTitle) == 600, "default sectionTitle weight should be Semibold (600)")
        expect(defaultTokens.weightRank(for: .kpiMetric) == 500, "default kpiMetric weight should be Medium (500)")

        // Hard 10pt minimum floor & monotonic size progression across all 4 size levels
        for role in AppTextRole.allCases {
            var previousSize: CGFloat = 0
            for sizeLevel in AppFontSizeLevel.allCases {
                let tokens = ResolvedTypographyTokens.resolve(sizeLevel: sizeLevel, weightLevel: .regular)
                let size = tokens.size(for: role)
                expect(
                    size >= ResolvedTypographyTokens.minimumAllowedPointSize,
                    "\(role) at \(sizeLevel) fell below 10pt floor (\(size))"
                )
                expect(
                    size >= previousSize,
                    "\(role) size decreased at \(sizeLevel): \(size) < \(previousSize)"
                )
                previousSize = size
            }
        }

        // Strict body growth across all 4 size steps
        let bodySizes = AppFontSizeLevel.allCases.map {
            ResolvedTypographyTokens.resolve(sizeLevel: $0, weightLevel: .regular).size(for: .body)
        }
        expect(bodySizes == [12, 13, 14, 15.5], "body sizes should be [12, 13, 14, 15.5], got \(bodySizes)")

        // Monotonic weight progression across all 4 weight levels + caption readability floor
        for role in AppTextRole.allCases {
            var previousRank = 0
            for weightLevel in AppFontWeightLevel.allCases {
                let tokens = ResolvedTypographyTokens.resolve(sizeLevel: .standard, weightLevel: weightLevel)
                let rank = tokens.weightRank(for: role)
                expect(
                    rank >= previousRank,
                    "\(role) weight decreased at \(weightLevel): \(rank) < \(previousRank)"
                )
                if role == .caption || role == .captionMetric {
                    expect(rank >= 400, "caption role \(role) dropped below Regular (400) at \(weightLevel)")
                }
                previousRank = rank
            }
        }

        // LegibilityWeight (.bold) steps up smoothly and clamps at .bold
        expect(
            ResolvedTypographyTokens.resolve(sizeLevel: .standard, weightLevel: .light, legibilityWeight: .bold).effectiveWeightLevel == .regular,
            "legibilityWeight .bold should step .light to .regular"
        )
        expect(
            ResolvedTypographyTokens.resolve(sizeLevel: .standard, weightLevel: .regular, legibilityWeight: .bold).effectiveWeightLevel == .medium,
            "legibilityWeight .bold should step .regular to .medium"
        )
        expect(
            ResolvedTypographyTokens.resolve(sizeLevel: .standard, weightLevel: .bold, legibilityWeight: .bold).effectiveWeightLevel == .bold,
            "legibilityWeight .bold should clamp at .bold"
        )

        // Synchronized overview layout metrics invariants across all 4 size levels
        for sizeLevel in AppFontSizeLevel.allCases {
            let layout = TypographyLayoutMetrics.resolve(for: sizeLevel)
            let expectedBottom = layout.overviewFactTileHeight * 2 + layout.overviewFactRowSpacing
            expect(
                layout.overviewBottomBandHeight == expectedBottom,
                "bottom band height mismatch at \(sizeLevel): \(layout.overviewBottomBandHeight) != \(expectedBottom)"
            )
            let expectedContent = layout.overviewVisualCanvasHeight + layout.overviewColumnVerticalSpacing + layout.overviewBottomBandHeight
            expect(
                layout.overviewContentHeight == expectedContent,
                "overview content height mismatch at \(sizeLevel)"
            )
            expect(
                layout.widgetMinWidth >= 820,
                "widgetMinWidth must remain >= 820 at \(sizeLevel)"
            )
        }

        // Persistence round-trip + invalid-value fallback
        let suiteName = "codexU.typographySelfTest.\(UUID().uuidString)"
        if let defaults = UserDefaults(suiteName: suiteName) {
            defer { defaults.removePersistentDomain(forName: suiteName) }
            expect(AppFontSizeLevel.storedOrDefault(defaults: defaults) == .standard, "fresh defaults should return standard size")
            expect(AppFontWeightLevel.storedOrDefault(defaults: defaults) == .regular, "fresh defaults should return regular weight")

            AppFontSizeLevel.large.persist(defaults: defaults)
            AppFontWeightLevel.light.persist(defaults: defaults)
            expect(AppFontSizeLevel.storedOrDefault(defaults: defaults) == .large, "stored large size should round-trip")
            expect(AppFontWeightLevel.storedOrDefault(defaults: defaults) == .light, "stored light weight should round-trip")

            defaults.set("invalid-size", forKey: AppFontSizeLevel.storageKey)
            defaults.set("invalid-weight", forKey: AppFontWeightLevel.storageKey)
            expect(AppFontSizeLevel.storedOrDefault(defaults: defaults) == .standard, "corrupt size key should fall back to standard")
            expect(AppFontWeightLevel.storedOrDefault(defaults: defaults) == .regular, "corrupt weight key should fall back to regular")
        } else {
            failures.append("failed to create isolated UserDefaults suite")
        }

        if failures.isEmpty {
            print("TypographySelfTest passed")
            return true
        }
        failures.forEach { print("TypographySelfTest failed: \($0)") }
        return false
    }
}
