import SwiftUI

struct InferencePulseStrip: View {
    let summary: InferencePulseSummary
    let showsCodexScopeChip: Bool
    let isManualSelection: Bool
    let language: WidgetLanguage
    let visualEnergyMode: VisualEnergyMode
    let onSelectCombo: (String?) -> Void
    let onOpenInference: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.visualTokens) private var visualTokens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    private var statusColor: Color {
        switch summary.status {
        case .normal:
            return FixedVisualPalette.statusSuccess
        case .watch:
            return FixedVisualPalette.statusWarning
        case .high:
            return FixedVisualPalette.statusDanger
        case .congested:
            return FixedVisualPalette.statusInfo
        case .lowThink, .insufficientData:
            return FixedVisualPalette.statusNeutral
        }
    }

    private var washColor: Color? {
        switch summary.status {
        case .high:
            return FixedVisualPalette.statusDanger
        case .watch:
            return FixedVisualPalette.statusWarning
        case .congested:
            return FixedVisualPalette.statusInfo
        case .normal, .lowThink, .insufficientData:
            if summary.cacheMissSlowdownMultiplier != nil {
                return FixedVisualPalette.statusWarning
            }
            return nil
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                onOpenInference(summary.comboID)
            } label: {
                statusBadge
            }
            .buttonStyle(.plain)

            comboMenu

            Button {
                onOpenInference(summary.comboID)
            } label: {
                HStack(spacing: 10) {
                    InferenceThinkingEQStage(
                        summary: summary,
                        language: language,
                        animates: visualEnergyMode == .normal && !reduceMotion && summary.eqBars.contains(where: \.isLive)
                    )

                    metricsGroup

                    if let mult = summary.cacheMissSlowdownMultiplier {
                        cacheMissBadge(multiplier: mult)
                    }

                    Spacer(minLength: 4)

                    if showsCodexScopeChip {
                        Text("Codex")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 5.5)
                            .frame(height: 17)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(FixedVisualPalette.controlFill(colorScheme))
                            )
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            DashboardCardHelpButton(
                title: language.text("今日推理脉搏口径", "Inference pulse methodology"),
                helpText: helpText
            )

            Button {
                onOpenInference(summary.comboID)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(isHovering ? .primary : .secondary)
                    .frame(width: 14, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(language.text("查看推理性能详情", "Open inference performance details"))
        }
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44, alignment: .leading)
        .background(stripBackground)
        .overlay(stripBorder)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .contain)
    }

    private var statusBadge: some View {
        let tint = statusColor
        return HStack(spacing: 4.5) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(statusBadgeText)
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(height: 21)
        .background(
            Capsule(style: .continuous)
                .fill(tint.opacity(colorScheme == .dark ? 0.19 : 0.13))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(tint.opacity(0.36), lineWidth: 0.7)
                )
        )
        .fixedSize()
    }

    private var statusBadgeText: String {
        switch summary.status {
        case .normal:
            return language.text("推理正常", "Healthy")
        case .watch(let score):
            if let score {
                return language.text("关注 · \(score)", "Watch · \(score)")
            }
            return language.text("关注", "Watch")
        case .high(let score):
            if let score {
                return language.text("疑似降智 · \(score)", "Drift · \(score)")
            }
            return language.text("疑似降智", "High drift")
        case .congested:
            return language.text("云端拥堵", "Congested")
        case .lowThink:
            return language.text("低思考档", "Low-think")
        case .insufficientData:
            return language.text("样本积累中", "Building")
        }
    }

    private var comboMenu: some View {
        Menu {
            if isManualSelection {
                Button {
                    onSelectCombo(nil)
                } label: {
                    Label(
                        language.text("自动（异常置顶 / 今日主力）", "Auto (alerts / primary)"),
                        systemImage: "sparkles"
                    )
                }
                Divider()
            }
            ForEach(summary.options) { option in
                Button {
                    onSelectCombo(option.id)
                } label: {
                    let prefix = "\(pulseShortModelName(option.model)) · \(formattedModelInferenceEffort(option.effort))"
                    let tag = option.isFromToday
                        ? language.text("今日 \(option.callCount) 次", "Today \(option.callCount)")
                        : language.text("7D \(option.callCount) 次", "7d \(option.callCount)")
                    let title = "\(prefix)  (\(tag))"
                    if option.id == summary.comboID {
                        Label(title, systemImage: "checkmark")
                    } else {
                        Text(title)
                    }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    Text("\(pulseShortModelName(summary.model)) · \(formattedModelInferenceEffort(summary.effort))")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                Text(comboSubtitle)
                    .font(.system(size: 8, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 7.5)
            .padding(.vertical, 3)
            .frame(minHeight: 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(FixedVisualPalette.controlFill(colorScheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.75)
                    )
            )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(language.text(
            "默认规则：异常达标组合置顶 > 今日调用最多 > 近 7 日主力；点击可就地切换最近常用组合",
            "Auto priority: elevated alert > today's primary > 7-day primary. Click to switch recent models."
        ))
    }

    private var comboSubtitle: String {
        if summary.isTodayPending {
            return language.text("同步今日 · 7D \(summary.callCount)次", "Syncing · 7d \(summary.callCount)")
        }
        switch summary.selectionReason {
        case .alertElevated:
            return language.text("异常置顶 · \(summary.callCount)次", "Alert · \(summary.callCount) calls")
        case .todayPrimary:
            return language.text("今日主力 · \(summary.callCount)次", "Primary · \(summary.callCount)")
        case .sevenDayFallback:
            return language.text("7D 基线 · \(summary.callCount)次", "7d base · \(summary.callCount)")
        case .manual:
            return summary.isFromToday
                ? language.text("今日 · \(summary.callCount)次", "Today · \(summary.callCount)")
                : language.text("7D · \(summary.callCount)次", "7d · \(summary.callCount)")
        }
    }

    private var metricsGroup: some View {
        HStack(spacing: 10) {
            metricCell(
                label: language.text("流速", "Speed"),
                value: "\(pulseCompactRate(summary.throughput)) tok/s",
                delta: speedDeltaDisplay
            )
            metricCell(
                label: "P50",
                value: pulseCompactDuration(summary.p50DurationSeconds),
                delta: nil
            )
            metricCell(
                label: language.text("思考占比", "Reasoning"),
                value: pulsePercentInt(summary.reasoningShare),
                delta: reasoningDeltaDisplay
            )
        }
        .fixedSize()
    }

    private var speedDeltaDisplay: (text: String, color: Color)? {
        guard summary.status == .congested,
              let delta = summary.throughputDeltaPercent else {
            return nil
        }
        let pct = Int((delta * 100).rounded())
        return ("\(pct)%", FixedVisualPalette.statusInfo)
    }

    private var reasoningDeltaDisplay: (text: String, color: Color)? {
        guard let delta = summary.reasoningShareDeltaPercent else { return nil }
        let pct = Int((delta * 100).rounded())
        guard abs(pct) >= 3 else { return nil }
        let signed = pct > 0 ? "+\(pct)%" : "\(pct)%"
        let color: Color
        switch summary.status {
        case .high:
            color = FixedVisualPalette.statusDanger
        case .watch:
            color = FixedVisualPalette.statusWarning
        default:
            color = pct >= 0 ? FixedVisualPalette.statusSuccess : .secondary
        }
        return (signed, color)
    }

    private func metricCell(
        label: String,
        value: String,
        delta: (text: String, color: Color)?
    ) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 8, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let delta {
                    Text(delta.text)
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(delta.color)
                        .lineLimit(1)
                }
            }
        }
    }

    private func cacheMissBadge(multiplier: Double) -> some View {
        Text(language.text(
            "≥32K 掉缓存 \(String(format: "%.1f×", multiplier))",
            "≥32K miss \(String(format: "%.1f×", multiplier))"
        ))
        .font(.system(size: 8.5, weight: .bold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(FixedVisualPalette.statusDanger)
        .padding(.horizontal, 6.5)
        .frame(height: 19)
        .background(
            Capsule(style: .continuous)
                .fill(FixedVisualPalette.statusDanger.opacity(colorScheme == .dark ? 0.18 : 0.12))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(FixedVisualPalette.statusDanger.opacity(0.32), lineWidth: 0.7)
                )
        )
        .lineLimit(1)
        .fixedSize()
    }

    private var stripBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return ZStack {
            shape.fill(
                isHovering
                    ? FixedVisualPalette.cardFill(colorScheme, elevated: true).opacity(0.82)
                    : FixedVisualPalette.sectionFill(colorScheme)
            )
            if let washColor {
                shape.fill(
                    LinearGradient(
                        colors: [
                            washColor.opacity(colorScheme == .dark ? 0.17 : 0.12),
                            Color.clear
                        ],
                        startPoint: .leading,
                        endPoint: .center
                    )
                )
            }
        }
    }

    private var stripBorder: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let strokeColor: Color
        if let washColor {
            strokeColor = washColor.opacity(isHovering ? 0.56 : 0.36)
        } else if isHovering {
            strokeColor = visualTokens.selection.stroke.color
        } else {
            strokeColor = FixedVisualPalette.sectionStroke(
                colorScheme,
                increasedContrast: colorSchemeContrast == .increased
            )
        }
        return shape.strokeBorder(
            strokeColor,
            lineWidth: colorSchemeContrast == .increased ? 1.0 : 0.85
        )
    }

    private var helpText: String {
        let baseShare = pulsePercentInt(summary.baselineReasoningShare)
        let baseSpeed = pulseCompactRate(summary.baselineThroughput)
        let scopeNote = showsCodexScopeChip
            ? language.text("\n数据范围：仅含 Codex 本机实测调用（Claude Code 与 Antigravity 暂未提供完整调用耗时）。", "\nScope: Codex on-device samples only.")
            : ""
        let cacheNote: String = if let mult = summary.cacheMissSlowdownMultiplier {
            language.text(
                "\n掉缓存提示：当前窗口 ≥32K 输入掉缓存导致 P50 耗时放大 \(String(format: "%.1f×", mult))。",
                "\nCache alert: ≥32K cache misses currently slow P50 latency by \(String(format: "%.1f×", mult))."
            )
        } else {
            ""
        }
        let singleSessionNote: String = summary.isSingleSessionCapped
            ? language.text(
                "\n单会话限制：当前异常仅来自单个会话，最高暂标关注（44），跨 ≥2 个会话复现后才触发高风险。",
                "\nSingle-session cap: current drop comes from 1 session and is capped at Watch (44) until confirmed across ≥2 sessions."
            )
            : ""
        return language.text(
            "声波律动柱：每根竖柱对应最近分时段的真实思考 Token 占比，虚线为该组合 28 日留一基线（思考 \(baseShare) / 流速 \(baseSpeed) tok/s）。\n降智风险（估算，0–100）：锁定同一模型 × 强度并按 5 档输入上下文归一化，排除当期样本后对比 28 日基线与历史健康波动；单时段满 15 次调用后启用关注（25–44）或高风险（≥45），单会话最高仅标关注。流速变慢但思考稳定归为云端拥堵，不计入降智。\n默认选模：异常达标组合置顶 > 今日最常用 > 近 7 日主力。点击脉搏条可直达「推理性能」详查。\(singleSessionNote)\(cacheNote)\(scopeNote)",
            "Thinking EQ: each bar reflects real reasoning token share across recent buckets; the dashed line marks the combo's 28-day leave-one-out baseline (reasoning \(baseShare) / speed \(baseSpeed) tok/s).\nDrift risk (estimated, 0–100): scoped to the same model × effort, normalized across 5 input-context buckets against an out-of-target 28-day baseline and healthy volatility; evaluated once ≥15 calls are recorded, with single-session drops capped at Watch (44). Slower speed with stable reasoning is classified as congestion, not drift.\nAuto pick: elevated alert > today's primary > 7-day primary. Click to open full Inference diagnostics.\(singleSessionNote)\(cacheNote)\(scopeNote)"
        )
    }
}

// MARK: - Thinking EQ Micro-Visual (14 real data bars + 28D baseline)

private struct InferenceThinkingEQStage: View {
    let summary: InferencePulseSummary
    let language: WidgetLanguage
    let animates: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.visualTokens) private var visualTokens

    var body: some View {
        HStack(spacing: 7) {
            VStack(alignment: .leading, spacing: 1) {
                Text(summary.eqUsesDailySeries
                     ? language.text("近期律动", "Recent EQ")
                     : language.text("思考律动", "Think EQ"))
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(language.text("28D 基线", "28D base"))
                    .font(.system(size: 7.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .fixedSize()

            if animates {
                TimelineView(.animation(minimumInterval: 1.0 / 12.0, paused: false)) { timeline in
                    let phase = timeline.date.timeIntervalSinceReferenceDate
                    let pulse = 0.66 + 0.34 * (0.5 + 0.5 * sin(phase * 2.4))
                    eqCanvas(liveOpacityMultiplier: pulse)
                }
            } else {
                eqCanvas(liveOpacityMultiplier: 1.0)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(FixedVisualPalette.cardFill(colorScheme).opacity(0.85))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(FixedVisualPalette.cardStroke(colorScheme).opacity(0.8), lineWidth: 0.7)
                )
        )
        .accessibilityHidden(true)
    }

    private func eqCanvas(liveOpacityMultiplier: Double) -> some View {
        let bars = summary.eqBars
        let peakShare = max(
            0.20,
            max(
                summary.baselineReasoningShare * 1.25,
                (bars.compactMap(\.reasoningShare).max() ?? 0.20) * 1.08
            )
        )
        let cappedPeak = min(max(peakShare, 0.25), 1.0)
        let primaryAccent = visualTokens.accent.primary.color
        let secondaryAccent = visualTokens.accent.secondary.color
        let baselineRatio = min(max(summary.baselineReasoningShare / cappedPeak, 0.08), 0.92)

        return Canvas(opaque: false, colorMode: .nonLinear, rendersAsynchronously: false) { context, size in
            let w = size.width
            let h = size.height
            let bottomY = h - 2
            let maxBarHeight = h - 4
            let count = max(bars.count, 1)
            let gap: CGFloat = 3.2
            let barW = max(3.0, (w - gap * CGFloat(count - 1)) / CGFloat(count))

            // 28D baseline reference dashed line
            if summary.baselineReasoningShare >= 0.03 {
                let baseY = bottomY - CGFloat(baselineRatio) * maxBarHeight
                var dashPath = Path()
                dashPath.move(to: CGPoint(x: 0, y: baseY))
                dashPath.addLine(to: CGPoint(x: w, y: baseY))
                context.stroke(
                    dashPath,
                    with: .color(Color.secondary.opacity(colorScheme == .dark ? 0.50 : 0.44)),
                    style: StrokeStyle(lineWidth: 0.9, dash: [2.5, 2.5])
                )
            }

            // 14 real-data pill bars
            for (idx, bar) in bars.enumerated() {
                let x = CGFloat(idx) * (barW + gap)
                guard let share = bar.reasoningShare else {
                    let stubRect = CGRect(x: x, y: bottomY - 3.5, width: barW, height: 3.5)
                    context.fill(
                        Path(roundedRect: stubRect, cornerRadius: barW / 2),
                        with: .color(FixedVisualPalette.surfaceTrack.opacity(0.75))
                    )
                    continue
                }

                let normalized = min(max(share / cappedPeak, 0.14), 1.0)
                let barH = max(4.0, CGFloat(normalized) * maxBarHeight)
                let rect = CGRect(x: x, y: bottomY - barH, width: barW, height: barH)
                let recencyOpacity = 0.68 + 0.32 * (Double(idx) / Double(max(count - 1, 1)))
                let finalOpacity = bar.isLive ? (recencyOpacity * liveOpacityMultiplier) : recencyOpacity

                let path = Path(roundedRect: rect, cornerRadius: barW / 2)
                switch bar.level {
                case .high:
                    context.fill(path, with: .color(FixedVisualPalette.statusDanger.opacity(min(1, finalOpacity * 0.96))))
                case .watch:
                    context.fill(path, with: .color(FixedVisualPalette.statusWarning.opacity(min(1, finalOpacity * 0.94))))
                case .normal where bar.isCongested || summary.status == .congested:
                    context.fill(path, with: .color(FixedVisualPalette.statusInfo.opacity(min(1, finalOpacity * 0.90))))
                case .normal, .notApplicable, .insufficientData:
                    let lowSampleScale = bar.callCount < modelInferenceMinimumDiagnosticSampleCount ? 0.62 : 1.0
                    let grad = Gradient(colors: [
                        primaryAccent.opacity(finalOpacity * lowSampleScale),
                        secondaryAccent.opacity(finalOpacity * lowSampleScale * 0.88)
                    ])
                    context.fill(
                        path,
                        with: .linearGradient(
                            grad,
                            startPoint: CGPoint(x: rect.midX, y: rect.minY),
                            endPoint: CGPoint(x: rect.midX, y: rect.maxY)
                        )
                    )
                }
            }
        }
        .frame(width: 132, height: 24)
    }
}

private func pulseShortModelName(_ model: String) -> String {
    model.replacingOccurrences(of: "gpt-", with: "")
}

private func pulsePercentInt(_ ratio: Double) -> String {
    let clamped = min(max(ratio, 0), 1)
    if clamped > 0 && clamped < 0.005 { return "<1%" }
    return "\(Int((clamped * 100).rounded()))%"
}

private func pulseCompactRate(_ value: Double) -> String {
    value < 10 ? String(format: "%.1f", value) : String(format: "%.0f", value)
}

private func pulseCompactDuration(_ seconds: Double) -> String {
    seconds < 10 ? String(format: "%.1fs", seconds) : String(format: "%.0fs", seconds)
}
