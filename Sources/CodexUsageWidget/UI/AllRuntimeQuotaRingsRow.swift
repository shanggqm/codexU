import SwiftUI

struct AllRuntimeQuotaRingsRow: View {
    let rows: [RuntimeQuotaOverviewRow]
    let language: WidgetLanguage
    let visualEnergyMode: VisualEnergyMode
    var particleAnimationMode: ParticleAnimationMode = .standard
    var resolvedTier: (RuntimeScope) -> ResolvedRuntimeMembershipTier? = { _ in nil }
    let onSelectRuntime: (RuntimeScope) -> Void
    @Environment(\.typography) private var typography

    private var displayedRows: [RuntimeQuotaOverviewRow] {
        Array(rows.prefix(3))
    }

    var body: some View {
        let canvasHeight = typography.layout.overviewVisualCanvasHeight
        HStack(alignment: .center, spacing: 10) {
            ForEach(displayedRows) { row in
                Button {
                    onSelectRuntime(row.scope)
                } label: {
                    RuntimeQuotaRingCard(
                        row: row,
                        tier: resolvedTier(row.scope),
                        language: language,
                        visualEnergyMode: visualEnergyMode,
                        particleAnimationMode: particleAnimationMode
                    )
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, minHeight: canvasHeight, maxHeight: canvasHeight, alignment: .center)
            }
        }
        .frame(maxWidth: .infinity, minHeight: canvasHeight, maxHeight: canvasHeight, alignment: .center)
    }
}

struct RuntimeQuotaRingCard: View {
    let row: RuntimeQuotaOverviewRow
    var tier: ResolvedRuntimeMembershipTier? = nil
    let language: WidgetLanguage
    let visualEnergyMode: VisualEnergyMode
    var particleAnimationMode: ParticleAnimationMode = .standard
    @Environment(\.visualTokens) private var visualTokens
    @Environment(\.typography) private var typography
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var isHovering = false

    private var presentation: QuotaRingPresentation {
        QuotaRingPresentation(
            fiveHourQuota: row.fiveHour,
            sevenDayQuota: row.sevenDay,
            monthlyQuota: row.monthly
        )
    }

    var body: some View {
        ZStack(alignment: .center) {
            DualQuotaRing(
                fiveHourQuota: row.fiveHour,
                sevenDayQuota: row.sevenDay,
                monthlyQuota: row.monthly,
                quotaReadSucceeded: row.quotaReadSucceeded,
                quotaIsStale: row.status == .stale,
                title: nil,
                showsTitleHeader: false,
                language: language,
                visualEnergyMode: visualEnergyMode,
                animationMode: .powerSaving
            )
            .frame(
                width: typography.layout.overviewVisualCanvasHeight,
                height: typography.layout.overviewVisualCanvasHeight
            )
            .scaleEffect(0.925)

            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 4) {
                    RuntimeTierUnifiedChip(
                        viewScope: RuntimeViewScope(row.scope),
                        tier: tier,
                        isSelected: false,
                        style: .ringCard,
                        language: language,
                        isHovered: isHovering,
                        visualEnergyMode: visualEnergyMode,
                        particleAnimationMode: particleAnimationMode
                    )

                    Spacer(minLength: 2)

                    if let badge = headerBadge {
                        Text(badge.text)
                            .appFont(.captionMetric)
                            .foregroundStyle(badge.accented ? visualTokens.accent.primary.color : .secondary)
                            .padding(.horizontal, 5.5)
                            .frame(minHeight: 18)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(.ultraThinMaterial)
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .fill(badge.accented ? visualTokens.accent.primary.color.opacity(0.12) : Color.clear)
                                    )
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(FixedVisualPalette.cardStroke(colorScheme).opacity(0.75), lineWidth: 0.6)
                                    )
                            )
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.top, 5)

                Spacer(minLength: 0)
            }
            .allowsHitTesting(false)
        }
        .frame(
            maxWidth: .infinity,
            minHeight: typography.layout.overviewVisualCanvasHeight,
            maxHeight: typography.layout.overviewVisualCanvasHeight,
            alignment: .center
        )
        .background(
            RoundedRectangle(cornerRadius: dashboardCardCornerRadius, style: .continuous)
                .fill(
                    isHovering
                        ? FixedVisualPalette.cardFill(colorScheme, elevated: true).opacity(0.75)
                        : FixedVisualPalette.cardFill(colorScheme).opacity(0.45)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: dashboardCardCornerRadius, style: .continuous)
                .strokeBorder(
                    isHovering
                        ? visualTokens.accent.primary.color.opacity(0.65)
                        : FixedVisualPalette.cardStroke(
                            colorScheme,
                            increasedContrast: colorSchemeContrast == .increased
                        ).opacity(0.82),
                    lineWidth: isHovering ? 1.0 : (colorSchemeContrast == .increased ? 1.0 : 0.8)
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: dashboardCardCornerRadius, style: .continuous))
        .onHover { isHovering = $0 }
        .help(detailTooltip)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityDescription)
        .accessibilityHint(language.text("点击切换至 \(row.scope.displayName)", "Click to switch to \(row.scope.displayName)"))
    }

    private var headerBadge: (text: String, accented: Bool)? {
        if let secondary = row.secondaryGroupSummary {
            return (secondary, true)
        }
        if row.status == .stale {
            return (language.text("旧快照", "Stale"), false)
        }
        return nil
    }

    private var emptyStatusText: String {
        if row.isAuthoritativelyUnlimited {
            return language.text("无限制 · ∞", "Unlimited · ∞")
        }
        if row.status == .snapshotNeeded {
            return language.text("需额度快照", "Needs snapshot")
        }
        return language.text("额度暂不可用", "Unavailable")
    }

    private var detailTooltip: String {
        let titleLine: String
        if let tier, tier.hasVisibleBadge {
            titleLine = "\(row.scope.displayName) · \(tier.fullName)"
        } else {
            titleLine = row.scope.displayName
        }
        var lines: [String] = [titleLine]
        if presentation.items.isEmpty {
            lines.append(emptyStatusText)
        } else {
            for item in presentation.items {
                let resetPart = item.window.resetsAt.map {
                    language.text("（重置 \(resetDateTime($0, language: language))）", " (resets \(resetDateTime($0, language: language)))")
                } ?? ""
                lines.append("\(item.kind.compactTitle) \(language.text("剩余", "left")) \(item.remainingText)\(resetPart)")
            }
        }
        if let groups = row.quotaGroups, groups.count > 1 {
            for group in groups where !group.isPrimary && group.hasAnyWindow {
                let parts: [String] = [
                    group.fiveHourQuota.map { "5h \(formatQuotaCompactPercent($0.remainingPercent))" },
                    group.sevenDayQuota.map { "7d \(formatQuotaCompactPercent($0.remainingPercent))" }
                ].compactMap { $0 }
                if !parts.isEmpty {
                    lines.append("\(group.name)：\(parts.joined(separator: " · "))")
                }
            }
        }
        if row.status == .stale {
            lines.append(language.text("状态：上次快照（已过期）", "Status: stale snapshot"))
        }
        lines.append(language.text("点击切换至 \(row.scope.displayName) 视图", "Click to open \(row.scope.displayName)"))
        return lines.joined(separator: "\n")
    }

    private var accessibilityDescription: String {
        let namePart: String
        if let tier, tier.hasVisibleBadge {
            namePart = "\(row.scope.displayName)（\(tier.fullName)）"
        } else {
            namePart = row.scope.displayName
        }
        if presentation.items.isEmpty {
            return "\(namePart)，\(emptyStatusText)"
        }
        let metrics = presentation.items.map { "\($0.kind.compactTitle) \(language.text("剩余", "left")) \($0.remainingText)" }
            .joined(separator: "，")
        return "\(namePart)，\(metrics)"
    }
}
