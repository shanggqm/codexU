import SwiftUI

private enum InferenceDriftHourlyMode: String, CaseIterable, Identifiable, Equatable {
    case risk
    case throughput
    case p50Duration

    var id: String { rawValue }
}

private enum InferenceDriftTrendGranularity: String, CaseIterable, Identifiable, Equatable {
    case daily
    case intraday

    var id: String { rawValue }
}

private enum InferenceContextMetricMode: String, CaseIterable, Identifiable, Equatable {
    case latency
    case throughput

    var id: String { rawValue }
}

// MARK: - Card 3: Time Rhythm & Degradation Monitor

struct InferenceDriftMonitorCard: View {
    let performance: ModelInferencePerformance
    let dailyFallbackPerformance: ModelInferencePerformance?
    var focusedComboID: String? = nil
    let language: WidgetLanguage

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.visualTokens) private var visualTokens
    @State private var selectedComboID: String = ""
    @State private var hourlyMode: InferenceDriftHourlyMode = .risk
    @State private var trendGranularity: InferenceDriftTrendGranularity = .daily

    private var drifts: [ModelInferenceComboDrift] {
        performance.comboDrifts ?? []
    }

    private var activeDrift: ModelInferenceComboDrift? {
        drifts.first(where: { $0.id == selectedComboID }) ?? drifts.first
    }

    private var dailySeriesInfo: (buckets: [ModelInferenceTimeBucket], usesSevenDayFallback: Bool) {
        guard let activeDrift else { return ([], false) }
        if performance.period == .today,
           let fallback = dailyFallbackPerformance?.comboDrifts?.first(where: { $0.id == activeDrift.id }),
           fallback.dailyBuckets.count > activeDrift.dailyBuckets.count {
            return (fallback.dailyBuckets, true)
        }
        return (activeDrift.dailyBuckets, false)
    }

    private var activeTrendBuckets: [ModelInferenceTimeBucket] {
        guard let activeDrift else { return [] }
        switch trendGranularity {
        case .daily:
            return dailySeriesInfo.buckets
        case .intraday:
            return activeDrift.intradayHourlyBuckets
        }
    }

    var body: some View {
        if let drift = activeDrift {
            DashboardCard {
                VStack(alignment: .leading, spacing: 10) {
                    DashboardCardHeader(
                        title: language.text("时段表现与降智监测", "Time rhythm & drift"),
                        systemName: "waveform.path.ecg",
                        helpTitle: language.text("降智风险与时段口径", "Drift & risk methodology"),
                        helpText: algorithmHelpText
                    ) {
                        comboSelectorMenu(active: drift)
                    }

                    verdictStrip(for: drift)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(language.text("24h 时段分布", "24h rhythm"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text(hourlyQuickSummary(for: drift))
                                .font(.system(size: 9, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 6)
                            compactSegments(
                                selection: $hourlyMode,
                                options: InferenceDriftHourlyMode.allCases,
                                label: hourlyModeLabel
                            )
                        }

                        InferenceHourlyRhythmPlot(
                            drift: drift,
                            mode: hourlyMode,
                            usWorkdayStartHour: performance.usWorkdayStartHour ?? 21,
                            language: language
                        )
                        .frame(height: 142)
                    }

                    Rectangle()
                        .fill(FixedVisualPalette.cardStroke(colorScheme).opacity(0.65))
                        .frame(height: 0.7)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(language.text("行为趋势", "Behavior trend"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text(trendQuickSummary(for: drift))
                                .font(.system(size: 9, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 6)
                            compactSegments(
                                selection: $trendGranularity,
                                options: InferenceDriftTrendGranularity.allCases,
                                label: trendGranularityLabel
                            )
                        }

                        if activeTrendBuckets.isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: "clock")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                                Text(language.text(
                                    "今日暂无该组合分小时样本，可切至「跨日」查看近期趋势",
                                    "No intraday calls for this group today; switch to Daily to view recent trend"
                                ))
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 84, alignment: .center)
                        } else {
                            InferenceDriftDualTrackPlot(
                                drift: drift,
                                buckets: activeTrendBuckets,
                                language: language
                            )
                            .frame(height: 162)
                        }
                    }
                }
            }
            .onAppear {
                if let focusedComboID, !focusedComboID.isEmpty {
                    selectedComboID = focusedComboID
                }
            }
            .onChange(of: focusedComboID) { newID in
                if let newID, !newID.isEmpty {
                    selectedComboID = newID
                }
            }
        }
    }

    private var algorithmHelpText: String {
        language.text(
            "降智风险（估算，0–100）：锁定同一模型 × 推理强度，按 5 档输入上下文长度归一化后对比排除当期样本的 28 日留一（LOO）基线，综合思考占比回落（50%）、单次思考 P50 回落（30%）与触发率回落（20%）；思考缩水且流速未变慢加权 1.15×，并结合样本量收缩与健康侧历史波动率校准。\n阈值：<25 正常，25–44 关注，≥45 高风险；单时段不足 15 次或缺少前日 15 次历史参考时标为样本不足，单一会话样本最高仅标关注（封顶 44），低思考档不做评分。\n说明：流速变慢但思考稳定属于云端拥堵，不计入降智；行为偏移仍可能受任务形态变化影响，仅供参考。",
            "Degradation risk (estimated, 0–100): scoped to the same model × reasoning effort, stratified across 5 input-context buckets against an out-of-target 28-day leave-one-out (LOO) baseline using reasoning share drop (50%), per-call reasoning P50 drop (30%), and trigger-rate drop (20%), boosted 1.15× when thinking drops while speed stays fast, then calibrated by sample-size shrinkage and healthy-side volatility.\nBands: <25 Normal, 25–44 Watch, ≥45 High risk. Buckets with <15 calls or <15 prior baseline calls are dimmed; single-session buckets are capped at Watch (44) until corroborated across ≥2 sessions; low-thinking tiers are marked N/A.\nNote: slower speed with stable thinking indicates congestion, not degradation; shifts can still reflect task complexity."
        )
    }

    private func comboSelectorMenu(active: ModelInferenceComboDrift) -> some View {
        Menu {
            ForEach(drifts) { item in
                Button {
                    selectedComboID = item.id
                } label: {
                    let title = "\(shortModelName(item.model)) · \(formattedModelInferenceEffort(item.effort)) (\(item.totalCallCount))"
                    if item.id == active.id {
                        Label(title, systemImage: "checkmark")
                    } else {
                        Text(title)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(inferenceModelColor(active.model, tokens: visualTokens))
                    .frame(width: 6, height: 6)
                Text("\(shortModelName(active.model)) · \(formattedModelInferenceEffort(active.effort))")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(FixedVisualPalette.controlFill(colorScheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.8)
                    )
            )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func verdictStrip(for drift: ModelInferenceComboDrift) -> some View {
        let tone = degradationColor(for: drift.currentLevel)
        return HStack(spacing: 8) {
            HStack(spacing: 4) {
                Circle()
                    .fill(tone)
                    .frame(width: 6, height: 6)
                Text(verdictBadgeText(for: drift))
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tone)
            }
            .padding(.horizontal, 7)
            .frame(height: 18)
            .background(
                Capsule(style: .continuous)
                    .fill(tone.opacity(colorScheme == .dark ? 0.18 : 0.12))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(tone.opacity(0.35), lineWidth: 0.7)
                    )
            )

            Text(verdictHeadline(for: drift))
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 6)

            Text(verdictRightMeta(for: drift))
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(FixedVisualPalette.surfaceTrack)
        )
    }

    private func verdictBadgeText(for drift: ModelInferenceComboDrift) -> String {
        switch drift.currentLevel {
        case .normal:
            return language.text("正常", "Normal")
        case .watch:
            if let score = drift.currentRiskScore {
                if drift.currentIsSingleSessionCapped == true {
                    return language.text("关注 · \(score)（单会话）", "Watch · \(score) (1 sess)")
                }
                return language.text("关注 · 风险 \(score)", "Watch · \(score)")
            }
            return language.text("关注", "Watch")
        case .high:
            if let score = drift.currentRiskScore {
                return language.text("高风险 · \(score)", "High · \(score)")
            }
            return language.text("高风险", "High risk")
        case .notApplicable:
            return language.text("低思考档", "Low-think")
        case .insufficientData:
            return language.text("样本不足", "Low sample")
        }
    }

    private func verdictHeadline(for drift: ModelInferenceComboDrift) -> String {
        let riskyText = drift.riskyHoursOfDay.prefix(5).map { String(format: "%02dh", $0) }.joined(separator: " · ")
        switch drift.currentLevel {
        case .high:
            if let delta = drift.currentShareDeltaPercent {
                let pct = Int((delta * 100).rounded())
                if let sessions = drift.currentDistinctSessionCount, sessions >= 2 {
                    return language.text(
                        "思考较基线 \(pct)% · 跨 \(sessions) 会话确认偏高",
                        "Reasoning \(pct)% vs base · \(sessions) sessions"
                    )
                }
                return language.text(
                    "思考较基线 \(pct)% · 疑似降智偏高",
                    "Reasoning \(pct)% vs baseline · elevated risk"
                )
            }
            return language.text("思考深度显著回落", "Significant reasoning depth drop")
        case .watch:
            if drift.currentIsSingleSessionCapped == true {
                return language.text(
                    "单会话思考偏浅（暂限关注 · 需跨会话确认）",
                    "Shallow in 1 session (capped at Watch)"
                )
            }
            if !riskyText.isEmpty {
                return language.text(
                    "思考偏浅 · 风险时段 \(riskyText)",
                    "Shallower thinking · watch \(riskyText)"
                )
            }
            return language.text("思考深度轻度回落", "Mild reasoning depth drop")
        case .normal:
            if !riskyText.isEmpty {
                return language.text(
                    "当前稳定 · 历史关注时段 \(riskyText)",
                    "Stable now · watch hours \(riskyText)"
                )
            }
            return language.text("各时段思考与流速稳定", "Stable thinking and speed")
        case .notApplicable:
            return language.text("默认极少思考，仅监测流速", "Minimal baseline reasoning; tracking speed")
        case .insufficientData:
            if drift.totalCallCount >= modelInferenceMinimumDiagnosticSampleCount {
                return language.text("历史基线积累中（需前日满 15 次参考）", "Building prior baseline (≥15 prior calls)")
            }
            return language.text("单时段满 15 次调用后启用评估", "Needs ≥15 calls per bucket")
        }
    }

    private func verdictRightMeta(for drift: ModelInferenceComboDrift) -> String {
        var parts: [String] = []
        if let fastHour = drift.fastestHourOfDay, let fastTps = drift.fastestHourThroughput {
            parts.append(language.text(
                "最快 \(String(format: "%02dh", fastHour)) (\(formatCompactRate(fastTps)))",
                "Fastest \(String(format: "%02dh", fastHour)) (\(formatCompactRate(fastTps)))"
            ))
        }
        if let currentShare = drift.currentReasoningShare {
            parts.append(language.text(
                "思考 \(formatPercentInt(currentShare))",
                "Reas \(formatPercentInt(currentShare))"
            ))
        }
        return parts.joined(separator: " · ")
    }

    private func hourlyQuickSummary(for drift: ModelInferenceComboDrift) -> String {
        let reliable = drift.hourlyBuckets.filter { $0.callCount >= modelInferenceMinimumDiagnosticSampleCount }
        switch hourlyMode {
        case .risk:
            if drift.currentLevel == .notApplicable {
                return language.text("低思考档暂不评风险", "N/A for low-thinking tier")
            }
            let risky = drift.riskyHoursOfDay.prefix(5).map { String(format: "%02dh", $0) }.joined(separator: " · ")
            return risky.isEmpty
                ? language.text("无显著风险时段", "No watch hours")
                : language.text("关注时段：\(risky)", "Watch: \(risky)")
        case .throughput:
            guard let fast = reliable.max(by: { $0.effectiveOutputTokensPerSecond < $1.effectiveOutputTokensPerSecond }),
                  let slow = reliable.min(by: { $0.effectiveOutputTokensPerSecond < $1.effectiveOutputTokensPerSecond }),
                  let fastH = fast.hourOfDay, let slowH = slow.hourOfDay else {
                return language.text("样本积累中", "Building samples")
            }
            return language.text(
                "最快 \(String(format: "%02dh", fastH)) (\(formatCompactRate(fast.effectiveOutputTokensPerSecond))) · 最慢 \(String(format: "%02dh", slowH)) (\(formatCompactRate(slow.effectiveOutputTokensPerSecond)))",
                "Fast \(String(format: "%02dh", fastH)) (\(formatCompactRate(fast.effectiveOutputTokensPerSecond))) · Slow \(String(format: "%02dh", slowH)) (\(formatCompactRate(slow.effectiveOutputTokensPerSecond)))"
            )
        case .p50Duration:
            guard let fast = reliable.min(by: { $0.p50DurationSeconds < $1.p50DurationSeconds }),
                  let slow = reliable.max(by: { $0.p50DurationSeconds < $1.p50DurationSeconds }),
                  let fastH = fast.hourOfDay, let slowH = slow.hourOfDay else {
                return language.text("样本积累中", "Building samples")
            }
            return language.text(
                "最快 \(String(format: "%02dh", fastH)) (\(formatCompactDuration(fast.p50DurationSeconds))) · 最慢 \(String(format: "%02dh", slowH)) (\(formatCompactDuration(slow.p50DurationSeconds)))",
                "Fast \(String(format: "%02dh", fastH)) (\(formatCompactDuration(fast.p50DurationSeconds))) · Slow \(String(format: "%02dh", slowH)) (\(formatCompactDuration(slow.p50DurationSeconds)))"
            )
        }
    }

    private func trendQuickSummary(for drift: ModelInferenceComboDrift) -> String {
        let prefix = (trendGranularity == .daily && dailySeriesInfo.usesSevenDayFallback)
            ? language.text("近 7 日 · ", "7d · ")
            : ""
        guard let latest = activeTrendBuckets.last(where: { $0.callCount >= modelInferenceMinimumDiagnosticSampleCount })
                ?? activeTrendBuckets.last else {
            return ""
        }
        return language.text(
            "\(prefix)最新 \(formatCompactRate(latest.effectiveOutputTokensPerSecond)) tok/s · 思考 \(formatPercentInt(latest.reasoningTokenShare))（基线 \(formatPercentInt(drift.baselineReasoningShare))）",
            "\(prefix)Latest \(formatCompactRate(latest.effectiveOutputTokensPerSecond)) tok/s · reas \(formatPercentInt(latest.reasoningTokenShare)) (base \(formatPercentInt(drift.baselineReasoningShare)))"
        )
    }

    private func hourlyModeLabel(_ mode: InferenceDriftHourlyMode) -> String {
        switch mode {
        case .risk: language.text("降智风险", "Risk")
        case .throughput: language.text("流速", "Speed")
        case .p50Duration: language.text("P50", "P50")
        }
    }

    private func trendGranularityLabel(_ gran: InferenceDriftTrendGranularity) -> String {
        switch gran {
        case .daily: language.text("跨日", "Daily")
        case .intraday: language.text("今日分小时", "Today / h")
        }
    }

    private func compactSegments<Option: Identifiable & Equatable>(
        selection: Binding<Option>,
        options: [Option],
        label: @escaping (Option) -> String
    ) -> some View where Option.ID: Hashable {
        HStack(spacing: 0) {
            ForEach(options) { option in
                Button {
                    selection.wrappedValue = option
                } label: {
                    Text(label(option))
                        .font(.system(size: 8.5, weight: selection.wrappedValue == option ? .semibold : .medium))
                        .foregroundStyle(selection.wrappedValue == option ? Color.white : Color.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(selection.wrappedValue == option ? visualTokens.accent.primary.color : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection.wrappedValue == option ? .isSelected : [])
            }
        }
        .padding(1.5)
        .background(
            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                .fill(FixedVisualPalette.controlFill(colorScheme))
                .overlay(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.8)
                )
        )
    }
}

// MARK: - 24-Hour Rhythm Bar Chart

private struct InferenceHourlyRhythmPlot: View {
    let drift: ModelInferenceComboDrift
    let mode: InferenceDriftHourlyMode
    let usWorkdayStartHour: Int
    let language: WidgetLanguage

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.visualTokens) private var visualTokens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredHour: Int?
    @State private var hoverAnchor: CGPoint = .zero

    private let plotLeft: CGFloat = 32
    private let plotRight: CGFloat = 8
    private let plotTop: CGFloat = 10
    private let plotBottom: CGFloat = 18
    private let tooltipWidth: CGFloat = 204

    private var bucketByHour: [Int: ModelInferenceTimeBucket] {
        var map: [Int: ModelInferenceTimeBucket] = [:]
        for bucket in drift.hourlyBuckets {
            if let hour = bucket.hourOfDay {
                map[hour] = bucket
            }
        }
        return map
    }

    private var maxAxisValue: Double {
        switch mode {
        case .risk:
            return 100
        case .throughput:
            let peak = drift.hourlyBuckets.map(\.effectiveOutputTokensPerSecond).max() ?? 30
            return max(ceil(peak / 10.0) * 10.0 + 5, 20)
        case .p50Duration:
            let peak = drift.hourlyBuckets.map(\.p50DurationSeconds).max() ?? 8
            return max(ceil(peak / 2.0) * 2.0 + 2, 6)
        }
    }

    private var usPeakHourSet: Set<Int> {
        Set((0..<8).map { (usWorkdayStartHour + $0) % 24 })
    }

    var body: some View {
        let lookup = bucketByHour
        let maxVal = maxAxisValue

        GeometryReader { proxy in
            let size = proxy.size
            let width = max(size.width - plotLeft - plotRight, 1)
            let height = max(size.height - plotTop - plotBottom, 1)
            let step = width / 24.0
            let barWidth = max(6, step - 5)

            ZStack(alignment: .topLeading) {
                // US Workday shading bands (auto-mapped to local timezone)
                ForEach(usWorkdayRanges, id: \.start) { span in
                    let xStart = plotLeft + CGFloat(span.start) * step
                    let spanW = CGFloat(span.length) * step
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(FixedVisualPalette.statusWarning.opacity(colorScheme == .dark ? 0.09 : 0.07))
                        .frame(width: spanW, height: height)
                        .position(x: xStart + spanW / 2, y: plotTop + height / 2)
                        .allowsHitTesting(false)

                    if span.length >= 3 {
                        Text(language.text("美区白天", "US peak"))
                            .font(.system(size: 7.5, weight: .semibold))
                            .foregroundStyle(FixedVisualPalette.statusWarning.opacity(0.82))
                            .position(x: xStart + spanW / 2, y: plotTop + 7)
                            .allowsHitTesting(false)
                    }
                }

                // Grid lines & Y ticks
                ForEach(0...2, id: \.self) { index in
                    let fraction = CGFloat(index) / 2.0
                    let y = plotTop + height * fraction
                    let tickValue = maxVal * (1 - Double(fraction))
                    Path { path in
                        path.move(to: CGPoint(x: plotLeft, y: y))
                        path.addLine(to: CGPoint(x: plotLeft + width, y: y))
                    }
                    .stroke(
                        FixedVisualPalette.cardStroke(colorScheme, elevated: true),
                        style: StrokeStyle(lineWidth: 0.8, dash: [3, 3])
                    )
                    Text(yTickLabel(tickValue))
                        .font(.system(size: 8, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .position(x: plotLeft - 15, y: y)
                }

                // Risk watch threshold line (25)
                if mode == .risk {
                    let thresholdY = plotTop + height * CGFloat(1 - 0.25)
                    Path { path in
                        path.move(to: CGPoint(x: plotLeft, y: thresholdY))
                        path.addLine(to: CGPoint(x: plotLeft + width, y: thresholdY))
                    }
                    .stroke(
                        FixedVisualPalette.statusWarning.opacity(0.6),
                        style: StrokeStyle(lineWidth: 0.9, dash: [4, 3])
                    )
                }

                // 24 Hour bars
                ForEach(0..<24, id: \.self) { hour in
                    let centerX = plotLeft + (CGFloat(hour) + 0.5) * step
                    let bucket = lookup[hour]
                    let isHovered = hoveredHour == hour

                    if let bucket {
                        let rawVal = metricValue(for: bucket)
                        let normalized = min(max(rawVal / maxVal, 0), 1)
                        let barHeight = max(3, height * CGFloat(normalized))
                        let barY = plotTop + height - barHeight / 2
                        let lowSample = bucket.callCount < modelInferenceMinimumDiagnosticSampleCount
                        let color = barColor(for: bucket)

                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(color.opacity(lowSample ? 0.24 : (isHovered ? 0.98 : 0.82)))
                            .overlay(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .strokeBorder(
                                        lowSample ? color.opacity(0.65) : (isHovered ? Color.white.opacity(0.8) : Color.clear),
                                        style: StrokeStyle(lineWidth: lowSample ? 0.9 : 1.2, dash: lowSample ? [2, 2] : [])
                                    )
                            )
                            .frame(width: barWidth, height: barHeight)
                            .position(x: centerX, y: barY)
                            .allowsHitTesting(false)
                    } else {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(FixedVisualPalette.surfaceTrack)
                            .frame(width: barWidth, height: 3)
                            .position(x: centerX, y: plotTop + height - 1.5)
                            .allowsHitTesting(false)
                    }

                    if hour % 3 == 0 || hour == 23 {
                        Text(String(format: "%02dh", hour))
                            .font(.system(size: 8, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .position(x: centerX, y: plotTop + height + 10)
                            .allowsHitTesting(false)
                    }
                }

                // Hover tooltip
                if let hour = hoveredHour, let bucket = lookup[hour] {
                    let payload = tooltipPayload(for: bucket, hour: hour)
                    ChartTooltipView(payload: payload, prefersOpaqueSurface: true, compact: true)
                        .frame(width: tooltipWidth)
                        .fixedSize(horizontal: false, vertical: true)
                        .position(
                            clampedTooltipPosition(
                                anchor: hoverAnchor,
                                containerSize: size,
                                tooltipWidth: tooltipWidth,
                                rowCount: payload.rows.count
                            )
                        )
                        .allowsHitTesting(false)
                        .zIndex(10)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let loc):
                    let relX = loc.x - plotLeft
                    guard relX >= 0, relX <= width else {
                        hoveredHour = nil
                        return
                    }
                    let hour = min(max(Int(relX / step), 0), 23)
                    if lookup[hour] != nil {
                        hoveredHour = hour
                        hoverAnchor = loc
                    } else {
                        hoveredHour = nil
                    }
                case .ended:
                    hoveredHour = nil
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hoveredHour)
        }
    }

    private var usWorkdayRanges: [(start: Int, length: Int)] {
        let start = ((usWorkdayStartHour % 24) + 24) % 24
        if start + 8 <= 24 {
            return [(start: start, length: 8)]
        }
        return [
            (start: 0, length: (start + 8) - 24),
            (start: start, length: 24 - start)
        ]
    }

    private func metricValue(for bucket: ModelInferenceTimeBucket) -> Double {
        switch mode {
        case .risk:
            return Double(bucket.degradationRiskScore ?? 0)
        case .throughput:
            return bucket.effectiveOutputTokensPerSecond
        case .p50Duration:
            return bucket.p50DurationSeconds
        }
    }

    private func barColor(for bucket: ModelInferenceTimeBucket) -> Color {
        switch mode {
        case .risk:
            return degradationColor(for: bucket.degradationLevel)
        case .throughput:
            return inferenceModelColor(drift.model, tokens: visualTokens)
        case .p50Duration:
            return visualTokens.accent.primary.color
        }
    }

    private func yTickLabel(_ value: Double) -> String {
        switch mode {
        case .risk: return "\(Int(value.rounded()))"
        case .throughput: return "\(Int(value.rounded()))"
        case .p50Duration: return "\(Int(value.rounded()))s"
        }
    }

    private func tooltipPayload(for bucket: ModelInferenceTimeBucket, hour: Int) -> ChartTooltipPayload {
        let lowTag = bucket.callCount < modelInferenceMinimumDiagnosticSampleCount
            ? language.text(" · 低样本", " · low sample")
            : ""
        let peakTag = usPeakHourSet.contains(hour) ? language.text(" · 美区白天", " · US peak") : ""
        let capSuffix = bucket.isSingleSessionCapped == true
            ? language.text("（单会话封顶）", " (1-sess cap)")
            : ""
        let riskValue: String = if let score = bucket.degradationRiskScore {
            "\(score) · \(localizedDegradationLevel(bucket.degradationLevel, language: language))\(capSuffix)"
        } else {
            localizedDegradationLevel(bucket.degradationLevel, language: language)
        }
        let expectedSuffix: String = if let exp = bucket.expectedReasoningShare,
                                        abs(exp - drift.baselineReasoningShare) >= 0.02 {
            language.text("（预期 \(formatPercentInt(exp))）", " (exp \(formatPercentInt(exp)))")
        } else {
            ""
        }
        let sessionSuffix: String = if let sessions = bucket.distinctSessionCount {
            language.text(" / \(sessions) 会话", " / \(sessions) sess")
        } else {
            ""
        }
        return ChartTooltipPayload(
            title: "\(String(format: "%02d:00", hour))\(peakTag)\(lowTag)",
            rows: [
                ChartTooltipRow(
                    id: "risk",
                    label: language.text("降智风险", "Drift risk"),
                    value: riskValue
                ),
                ChartTooltipRow(
                    id: "speed",
                    label: language.text("流速 / P50", "Speed / P50"),
                    value: "\(formatCompactRate(bucket.effectiveOutputTokensPerSecond)) tok/s · \(formatCompactDuration(bucket.p50DurationSeconds))"
                ),
                ChartTooltipRow(
                    id: "reasoning",
                    label: language.text("思考占比 / P50", "Reas share / P50"),
                    value: "\(formatPercentInt(bucket.reasoningTokenShare))\(expectedSuffix) · \(formatCompactTokenNumber(bucket.p50ReasoningTokens)) tok"
                ),
                ChartTooltipRow(
                    id: "calls",
                    label: language.text("触发率 / 调用", "Trigger / calls"),
                    value: language.text(
                        "\(formatPercentInt(bucket.reasoningTriggerRate)) · \(bucket.callCount) 次\(sessionSuffix)",
                        "\(formatPercentInt(bucket.reasoningTriggerRate)) · \(bucket.callCount)\(sessionSuffix)"
                    )
                )
            ]
        )
    }
}

// MARK: - Dual-Track Behavior Drift Plot (Speed + Reasoning Share)

private struct InferenceDriftDualTrackPlot: View {
    let drift: ModelInferenceComboDrift
    let buckets: [ModelInferenceTimeBucket]
    let language: WidgetLanguage

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.visualTokens) private var visualTokens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredIndex: Int?
    @State private var hoverAnchor: CGPoint = .zero

    private let plotLeft: CGFloat = 36
    private let plotRight: CGFloat = 12
    private let track1Top: CGFloat = 14
    private let track1Height: CGFloat = 52
    private let track2Top: CGFloat = 86
    private let track2Height: CGFloat = 52
    private let tooltipWidth: CGFloat = 204

    private var maxThroughput: Double {
        let peak = max(buckets.map(\.effectiveOutputTokensPerSecond).max() ?? 30, drift.baselineThroughput)
        return max(ceil(peak / 10.0) * 10.0 + 5, 20)
    }

    private var maxReasoningShare: Double {
        let peak = max(buckets.map(\.reasoningTokenShare).max() ?? 0.2, drift.baselineReasoningShare)
        return min(1.0, max(ceil(peak * 10.0) / 10.0 + 0.1, 0.2))
    }

    var body: some View {
        let maxTps = maxThroughput
        let maxShare = maxReasoningShare
        let modelCol = inferenceModelColor(drift.model, tokens: visualTokens)
        let accentCol = visualTokens.accent.primary.color

        GeometryReader { proxy in
            let size = proxy.size
            let width = max(size.width - plotLeft - plotRight, 1)
            let count = buckets.count
            let xAt: (Int) -> CGFloat = { idx in
                guard count > 1 else { return plotLeft + width / 2 }
                return plotLeft + width * CGFloat(idx) / CGFloat(count - 1)
            }
            let yTps: (Double) -> CGFloat = { value in
                track1Top + track1Height * CGFloat(1 - min(max(value / maxTps, 0), 1))
            }
            let yShare: (Double) -> CGFloat = { value in
                track2Top + track2Height * CGFloat(1 - min(max(value / maxShare, 0), 1))
            }
            let labelStride = max(1, Int(ceil(Double(count) / 9.0)))
            let barWidth = min(22, max(6, width / CGFloat(max(count, 4)) * 0.42))

            ZStack(alignment: .topLeading) {
                // Track 1 header & bounds
                Text(language.text("流速 (tok/s)", "Speed (tok/s)"))
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .position(x: plotLeft + 34, y: track1Top - 7)

                ForEach([0.0, 1.0], id: \.self) { f in
                    let y = track1Top + track1Height * CGFloat(f)
                    let val = maxTps * (1 - f)
                    Path { p in
                        p.move(to: CGPoint(x: plotLeft, y: y))
                        p.addLine(to: CGPoint(x: plotLeft + width, y: y))
                    }
                    .stroke(FixedVisualPalette.cardStroke(colorScheme, elevated: true), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
                    Text("\(Int(val.rounded()))")
                        .font(.system(size: 8, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .position(x: plotLeft - 16, y: y)
                }

                // Track 1 baseline dashed line
                if drift.baselineThroughput > 0 {
                    let by = yTps(drift.baselineThroughput)
                    Path { p in
                        p.move(to: CGPoint(x: plotLeft, y: by))
                        p.addLine(to: CGPoint(x: plotLeft + width, y: by))
                    }
                    .stroke(modelCol.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }

                // Track 1 polyline
                if count > 1 {
                    Path { p in
                        for (idx, b) in buckets.enumerated() {
                            let pt = CGPoint(x: xAt(idx), y: yTps(b.effectiveOutputTokensPerSecond))
                            if idx == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                        }
                    }
                    .stroke(modelCol, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                }

                // Track 2 header & bounds
                Text(language.text("思考占比 (%)", "Reasoning share (%)"))
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .position(x: plotLeft + 38, y: track2Top - 7)

                ForEach([0.0, 1.0], id: \.self) { f in
                    let y = track2Top + track2Height * CGFloat(f)
                    let val = maxShare * (1 - f)
                    Path { p in
                        p.move(to: CGPoint(x: plotLeft, y: y))
                        p.addLine(to: CGPoint(x: plotLeft + width, y: y))
                    }
                    .stroke(FixedVisualPalette.cardStroke(colorScheme, elevated: true), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
                    Text("\(Int((val * 100).rounded()))%")
                        .font(.system(size: 8, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .position(x: plotLeft - 16, y: y)
                }

                // Track 2 baseline dashed line
                if drift.baselineReasoningShare > 0 {
                    let by = yShare(drift.baselineReasoningShare)
                    Path { p in
                        p.move(to: CGPoint(x: plotLeft, y: by))
                        p.addLine(to: CGPoint(x: plotLeft + width, y: by))
                    }
                    .stroke(accentCol.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }

                // Hover vertical guide
                if let hoveredIndex, hoveredIndex < count {
                    let hx = xAt(hoveredIndex)
                    Path { p in
                        p.move(to: CGPoint(x: hx, y: track1Top))
                        p.addLine(to: CGPoint(x: hx, y: track2Top + track2Height))
                    }
                    .stroke(FixedVisualPalette.cardStroke(colorScheme, elevated: true, increasedContrast: true), lineWidth: 1)
                }

                // Track 2 bars + Track 1 & Track 2 dots + X labels
                ForEach(Array(buckets.enumerated()), id: \.element.id) { idx, bucket in
                    let cx = xAt(idx)
                    let lowSample = bucket.callCount < modelInferenceMinimumDiagnosticSampleCount
                    let isHovered = hoveredIndex == idx
                    let yT = yTps(bucket.effectiveOutputTokensPerSecond)
                    let yS = yShare(bucket.reasoningTokenShare)
                    let barH = max(2, track2Top + track2Height - yS)
                    let shareColor: Color = switch bucket.degradationLevel {
                    case .high: FixedVisualPalette.statusDanger
                    case .watch: FixedVisualPalette.statusWarning
                    default: accentCol
                    }

                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(shareColor.opacity(lowSample ? 0.24 : (isHovered ? 0.92 : 0.68)))
                        .frame(width: barWidth, height: barH)
                        .position(x: cx, y: track2Top + track2Height - barH / 2)
                        .allowsHitTesting(false)

                    Circle()
                        .fill(modelCol.opacity(lowSample ? 0.42 : 1))
                        .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: isHovered ? 1.8 : 1))
                        .frame(width: isHovered ? 8 : (lowSample ? 5 : 6.5), height: isHovered ? 8 : (lowSample ? 5 : 6.5))
                        .position(x: cx, y: yT)
                        .allowsHitTesting(false)

                    Circle()
                        .fill(shareColor.opacity(lowSample ? 0.42 : 1))
                        .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: isHovered ? 1.6 : 0.9))
                        .frame(width: isHovered ? 7.5 : (lowSample ? 4.5 : 5.5), height: isHovered ? 7.5 : (lowSample ? 4.5 : 5.5))
                        .position(x: cx, y: yS)
                        .allowsHitTesting(false)

                    if idx % labelStride == 0 || idx == count - 1 {
                        Text(bucket.label)
                            .font(.system(size: 8, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .position(x: cx, y: track2Top + track2Height + 11)
                            .allowsHitTesting(false)
                    }
                }

                // Track 2 polyline
                if count > 1 {
                    Path { p in
                        for (idx, b) in buckets.enumerated() {
                            let pt = CGPoint(x: xAt(idx), y: yShare(b.reasoningTokenShare))
                            if idx == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                        }
                    }
                    .stroke(accentCol.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    .allowsHitTesting(false)
                }

                // Tooltip
                if let hoveredIndex, hoveredIndex < count {
                    let bucket = buckets[hoveredIndex]
                    let payload = tooltipPayload(for: bucket)
                    ChartTooltipView(payload: payload, prefersOpaqueSurface: true, compact: true)
                        .frame(width: tooltipWidth)
                        .fixedSize(horizontal: false, vertical: true)
                        .position(
                            clampedTooltipPosition(
                                anchor: hoverAnchor,
                                containerSize: size,
                                tooltipWidth: tooltipWidth,
                                rowCount: payload.rows.count
                            )
                        )
                        .allowsHitTesting(false)
                        .zIndex(10)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let loc):
                    guard count > 0, loc.x >= plotLeft - 8, loc.x <= plotLeft + width + 8 else {
                        hoveredIndex = nil
                        return
                    }
                    if count == 1 {
                        hoveredIndex = 0
                    } else {
                        let fraction = min(max((loc.x - plotLeft) / width, 0), 1)
                        hoveredIndex = min(max(Int((fraction * CGFloat(count - 1)).rounded()), 0), count - 1)
                    }
                    hoverAnchor = loc
                case .ended:
                    hoveredIndex = nil
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hoveredIndex)
        }
    }

    private func tooltipPayload(for bucket: ModelInferenceTimeBucket) -> ChartTooltipPayload {
        let lowTag = bucket.callCount < modelInferenceMinimumDiagnosticSampleCount
            ? language.text(" · 低样本", " · low sample")
            : ""
        let capSuffix = bucket.isSingleSessionCapped == true
            ? language.text("（单会话封顶）", " (1-sess cap)")
            : ""
        let riskText: String = if let score = bucket.degradationRiskScore {
            "\(score) · \(localizedDegradationLevel(bucket.degradationLevel, language: language))\(capSuffix)"
        } else {
            localizedDegradationLevel(bucket.degradationLevel, language: language)
        }
        let expectedSuffix: String = if let exp = bucket.expectedReasoningShare,
                                        abs(exp - drift.baselineReasoningShare) >= 0.02 {
            language.text("（预期 \(formatPercentInt(exp))）", " (exp \(formatPercentInt(exp)))")
        } else {
            ""
        }
        let sessionTitle: String = if let sessions = bucket.distinctSessionCount {
            language.text(" · \(sessions) 会话", " · \(sessions) sess")
        } else {
            ""
        }
        return ChartTooltipPayload(
            title: "\(bucket.label) · \(bucket.callCount)\(language.text(" 次", ""))\(sessionTitle) \(lowTag)".trimmingCharacters(in: .whitespaces),
            rows: [
                ChartTooltipRow(
                    id: "risk",
                    label: language.text("降智风险", "Drift risk"),
                    value: riskText
                ),
                ChartTooltipRow(
                    id: "speed",
                    label: language.text("流速 / P50", "Speed / P50"),
                    value: "\(formatCompactRate(bucket.effectiveOutputTokensPerSecond)) tok/s · \(formatCompactDuration(bucket.p50DurationSeconds))"
                ),
                ChartTooltipRow(
                    id: "reasoning",
                    label: language.text("思考占比 / 均量", "Reas share / avg"),
                    value: "\(formatPercentInt(bucket.reasoningTokenShare))\(expectedSuffix) · \(formatCompactTokenNumber(bucket.averageReasoningTokensPerCall)) tok"
                ),
                ChartTooltipRow(
                    id: "trigger",
                    label: language.text("单次 P50 / 触发率", "P50 / trigger"),
                    value: "\(formatCompactTokenNumber(bucket.p50ReasoningTokens)) tok · \(formatPercentInt(bucket.reasoningTriggerRate))"
                )
            ]
        )
    }
}

// MARK: - Card 4: Context Load & Prompt Cache Impact

struct InferenceContextLoadCard: View {
    let performance: ModelInferencePerformance
    let language: WidgetLanguage

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.visualTokens) private var visualTokens
    @State private var selectedScopeID: String = "all"
    @State private var metricMode: InferenceContextMetricMode = .latency

    private var scopes: [ModelInferenceContextScopeSummary] {
        performance.contextScopes ?? []
    }

    private var activeScope: ModelInferenceContextScopeSummary? {
        scopes.first(where: { $0.id == selectedScopeID }) ?? scopes.first
    }

    var body: some View {
        DashboardCard {
            VStack(alignment: .leading, spacing: 8) {
                DashboardCardHeader(
                    title: language.text("上下文负载与缓存", "Context load & cache"),
                    systemName: "cylinder.split.1x2",
                    helpTitle: language.text("上下文与缓存口径", "Context & cache methodology"),
                    helpText: helpText
                ) {
                    if let scope = activeScope {
                        HStack(spacing: 6) {
                            scopeSelectorMenu(active: scope)
                            metricToggleControl
                        }
                    }
                }

                if let scope = activeScope {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text(language.text("上下文体量分桶", "Input context buckets"))
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 4)
                                bucketLegend
                            }

                            InferenceContextBucketPlot(
                                scope: scope,
                                mode: metricMode,
                                language: language
                            )
                            .frame(height: 152)

                            Rectangle()
                                .fill(FixedVisualPalette.cardStroke(colorScheme).opacity(0.6))
                                .frame(height: 0.7)
                                .accessibilityHidden(true)

                            InferenceContextDonutStrip(scope: scope, language: language)
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)

                        Rectangle()
                            .fill(FixedVisualPalette.cardStroke(colorScheme).opacity(0.6))
                            .frame(width: 0.7)
                            .padding(.vertical, 2)
                            .accessibilityHidden(true)

                        InferenceCacheImpactColumn(scope: scope, language: language)
                            .frame(width: 262, alignment: .topLeading)
                    }
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: "cylinder.split.1x2")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.tertiary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(language.text("正在回填上下文与缓存样本", "Backfilling context & cache samples"))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text(language.text(
                                "新采集及回填完成的 Codex 调用将自动展示分桶耗时与掉缓存放大倍率",
                                "Newly captured and backfilled Codex calls will populate bucket latency and cache-miss impact"
                            ))
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.tertiary)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
                    .padding(.horizontal, 6)
                }
            }
        }
    }

    private var helpText: String {
        language.text(
            "左侧：按单次调用输入上下文体量（input_tokens）分为 5 档，展示 P50/P90 耗时或有效吞吐、平均缓存命中率及调用占比。\n右侧：仅统计输入 ≥32K 的长上下文调用，避免冷启动短问答干扰，对比高命中（≥80%）、部分命中（20–80%）与掉缓存（<20%）的耗时放大倍率。",
            "Left: groups calls into 5 input-token buckets showing P50/P90 duration or throughput, average cache hit rate, and call volume share.\nRight: evaluates Prompt Cache hit tiers strictly on ≥32K-input calls to isolate long-context cache-miss slowdown from short cold-start turns."
        )
    }

    @ViewBuilder
    private var bucketLegend: some View {
        switch metricMode {
        case .latency:
            HStack(spacing: 8) {
                legendDot(label: "P50", color: visualTokens.accent.primary.color.opacity(0.86), stroked: false)
                legendDot(label: "P90", color: visualTokens.accent.primary.color.opacity(0.26), stroked: true)
            }
        case .throughput:
            legendDot(label: "tok/s", color: visualTokens.accent.secondary.color.opacity(0.86), stroked: false)
        }
    }

    private func legendDot(label: String, color: Color, stroked: Bool) -> some View {
        HStack(spacing: 3.5) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(color)
                .overlay(
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .strokeBorder(stroked ? visualTokens.accent.primary.color.opacity(0.55) : Color.clear, lineWidth: 0.75)
                )
                .frame(width: 8, height: 6)
            Text(label)
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .accessibilityHidden(true)
    }

    private func scopeSelectorMenu(active: ModelInferenceContextScopeSummary) -> some View {
        Menu {
            ForEach(scopes) { item in
                Button {
                    selectedScopeID = item.id
                } label: {
                    let title = scopeDisplayLabel(item) + " (\(item.totalSampleCount))"
                    if item.id == active.id {
                        Label(title, systemImage: "checkmark")
                    } else {
                        Text(title)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(scopeDisplayLabel(active))
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 7.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(FixedVisualPalette.controlFill(colorScheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.8)
                    )
            )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func scopeDisplayLabel(_ scope: ModelInferenceContextScopeSummary) -> String {
        guard let model = scope.model, let effort = scope.effort else {
            return language.text("全部模型", "All models")
        }
        return "\(shortModelName(model)) · \(formattedModelInferenceEffort(effort))"
    }

    private var metricToggleControl: some View {
        HStack(spacing: 0) {
            ForEach(InferenceContextMetricMode.allCases) { mode in
                Button {
                    metricMode = mode
                } label: {
                    Text(mode == .latency ? "P50 / P90" : language.text("流速", "Speed"))
                        .font(.system(size: 9, weight: metricMode == mode ? .semibold : .medium))
                        .foregroundStyle(metricMode == mode ? Color.white : Color.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(metricMode == mode ? visualTokens.accent.primary.color : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(metricMode == mode ? .isSelected : [])
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(FixedVisualPalette.controlFill(colorScheme))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.8)
                )
        )
    }
}

// MARK: - Context Buckets Bar Chart

private struct InferenceContextBucketPlot: View {
    let scope: ModelInferenceContextScopeSummary
    let mode: InferenceContextMetricMode
    let language: WidgetLanguage

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.visualTokens) private var visualTokens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredBucketID: String?
    @State private var hoverAnchor: CGPoint = .zero

    private let plotLeft: CGFloat = 30
    private let plotRight: CGFloat = 8
    private let plotTop: CGFloat = 14
    private let plotBottom: CGFloat = 28
    private let tooltipWidth: CGFloat = 196

    private var maxAxisValue: Double {
        switch mode {
        case .latency:
            let peak = scope.buckets.map(\.p90DurationSeconds).max() ?? 10
            return max(ceil(peak / 5.0) * 5.0 + 3, 10)
        case .throughput:
            let peak = scope.buckets.map(\.effectiveOutputTokensPerSecond).max() ?? 30
            return max(ceil(peak / 10.0) * 10.0 + 5, 20)
        }
    }

    var body: some View {
        let buckets = scope.buckets
        let maxVal = maxAxisValue

        GeometryReader { proxy in
            let size = proxy.size
            let width = max(size.width - plotLeft - plotRight, 1)
            let height = max(size.height - plotTop - plotBottom, 1)
            let step = width / CGFloat(max(buckets.count, 1))
            let barWidth = min(38, max(16, step * 0.46))

            ZStack(alignment: .topLeading) {
                ForEach(0...2, id: \.self) { index in
                    let fraction = CGFloat(index) / 2.0
                    let y = plotTop + height * fraction
                    let tickVal = maxVal * (1 - Double(fraction))
                    Path { p in
                        p.move(to: CGPoint(x: plotLeft, y: y))
                        p.addLine(to: CGPoint(x: plotLeft + width, y: y))
                    }
                    .stroke(FixedVisualPalette.cardStroke(colorScheme, elevated: true), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
                    Text(mode == .latency ? "\(Int(tickVal.rounded()))s" : "\(Int(tickVal.rounded()))")
                        .font(.system(size: 8, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .position(x: plotLeft - 14, y: y)
                }

                ForEach(Array(buckets.enumerated()), id: \.element.id) { idx, bucket in
                    let cx = plotLeft + (CGFloat(idx) + 0.5) * step
                    let isHovered = hoveredBucketID == bucket.id

                    if mode == .latency {
                        let p90H = max(4, height * CGFloat(min(max(bucket.p90DurationSeconds / maxVal, 0), 1)))
                        let p50H = max(4, height * CGFloat(min(max(bucket.p50DurationSeconds / maxVal, 0), 1)))
                        let col = visualTokens.accent.primary.color

                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(col.opacity(isHovered ? 0.30 : 0.20))
                            .overlay(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(col.opacity(isHovered ? 0.72 : 0.48), lineWidth: 0.85)
                            )
                            .frame(width: barWidth, height: p90H)
                            .position(x: cx, y: plotTop + height - p90H / 2)
                            .allowsHitTesting(false)

                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(col.opacity(isHovered ? 0.96 : 0.84))
                            .frame(width: barWidth, height: p50H)
                            .position(x: cx, y: plotTop + height - p50H / 2)
                            .allowsHitTesting(false)

                        Text(formatCompactDuration(bucket.p90DurationSeconds))
                            .font(.system(size: 8, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .position(x: cx, y: max(plotTop - 5, plotTop + height - p90H - 7))
                            .allowsHitTesting(false)
                    } else {
                        let tpsH = max(4, height * CGFloat(min(max(bucket.effectiveOutputTokensPerSecond / maxVal, 0), 1)))
                        let col = visualTokens.accent.secondary.color

                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(col.opacity(isHovered ? 0.96 : 0.84))
                            .frame(width: barWidth, height: tpsH)
                            .position(x: cx, y: plotTop + height - tpsH / 2)
                            .allowsHitTesting(false)

                        Text(formatCompactRate(bucket.effectiveOutputTokensPerSecond))
                            .font(.system(size: 8, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .position(x: cx, y: max(plotTop - 5, plotTop + height - tpsH - 7))
                            .allowsHitTesting(false)
                    }

                    Text(bucket.label)
                        .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                        .position(x: cx, y: plotTop + height + 10)
                        .allowsHitTesting(false)

                    Text(formatPercentInt(bucket.averageCacheHitRate))
                        .font(.system(size: 7.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .position(x: cx, y: plotTop + height + 21)
                        .allowsHitTesting(false)
                }

                if let hoveredBucket = buckets.first(where: { $0.id == hoveredBucketID }) {
                    let payload = tooltipPayload(for: hoveredBucket)
                    ChartTooltipView(payload: payload, prefersOpaqueSurface: true, compact: true)
                        .frame(width: tooltipWidth)
                        .fixedSize(horizontal: false, vertical: true)
                        .position(
                            clampedTooltipPosition(
                                anchor: hoverAnchor,
                                containerSize: size,
                                tooltipWidth: tooltipWidth,
                                rowCount: payload.rows.count
                            )
                        )
                        .allowsHitTesting(false)
                        .zIndex(10)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let loc):
                    let relX = loc.x - plotLeft
                    guard !buckets.isEmpty, relX >= 0, relX <= width else {
                        hoveredBucketID = nil
                        return
                    }
                    let idx = min(max(Int(relX / step), 0), buckets.count - 1)
                    hoveredBucketID = buckets[idx].id
                    hoverAnchor = loc
                case .ended:
                    hoveredBucketID = nil
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hoveredBucketID)
        }
    }

    private func tooltipPayload(for bucket: ModelInferenceContextBucket) -> ChartTooltipPayload {
        let share = scope.totalSampleCount > 0
            ? Double(bucket.callCount) / Double(scope.totalSampleCount)
            : 0
        return ChartTooltipPayload(
            title: "\(bucket.label) · \(bucket.callCount)\(language.text(" 次", "")) (\(formatPercentInt(share)))",
            rows: [
                ChartTooltipRow(
                    id: "dur",
                    label: "P50 / P90",
                    value: "\(formatCompactDuration(bucket.p50DurationSeconds)) / \(formatCompactDuration(bucket.p90DurationSeconds))"
                ),
                ChartTooltipRow(
                    id: "tps",
                    label: language.text("有效吞吐", "Throughput"),
                    value: "\(formatCompactRate(bucket.effectiveOutputTokensPerSecond)) tok/s"
                ),
                ChartTooltipRow(
                    id: "cache",
                    label: language.text("缓存命中率", "Cache hit"),
                    value: formatPercentInt(bucket.averageCacheHitRate)
                ),
                ChartTooltipRow(
                    id: "avgIn",
                    label: language.text("次均输入", "Avg input"),
                    value: "\(formatCompactTokenNumber(bucket.averageInputTokens)) tok"
                )
            ]
        )
    }
}

// MARK: - Context Bucket Distribution Mini-Donut

private struct InferenceContextDonutStrip: View {
    let scope: ModelInferenceContextScopeSummary
    let language: WidgetLanguage

    @Environment(\.visualTokens) private var visualTokens

    private var seriesColors: [Color] {
        let raw = (visualTokens.data.modelSeries ?? visualTokens.data.series).map(\.color)
        return raw.isEmpty ? [visualTokens.accent.primary.color] : raw
    }

    var body: some View {
        let buckets = scope.buckets
        let total = max(scope.totalSampleCount, 1)
        let colors = seriesColors
        let segments: [(bucket: ModelInferenceContextBucket, start: Double, end: Double, color: Color)] = {
            var acc = 0.0
            return buckets.enumerated().map { idx, b in
                let frac = Double(b.callCount) / Double(total)
                let start = acc
                acc += frac
                return (b, start, min(acc, 1.0), colors[idx % colors.count])
            }
        }()

        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .stroke(FixedVisualPalette.surfaceTrack, lineWidth: 6)
                ForEach(segments, id: \.bucket.id) { seg in
                    Circle()
                        .trim(from: CGFloat(seg.start), to: CGFloat(max(seg.start, seg.end - 0.012)))
                        .stroke(seg.color.opacity(0.88), style: StrokeStyle(lineWidth: 6, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                }
            }
            .frame(width: 34, height: 34)
            .accessibilityHidden(true)

            HStack(spacing: 8) {
                ForEach(segments, id: \.bucket.id) { seg in
                    let pct = Double(seg.bucket.callCount) / Double(total)
                    HStack(spacing: 3.5) {
                        Circle()
                            .fill(seg.color.opacity(0.88))
                            .frame(width: 6, height: 6)
                        Text("\(seg.bucket.label) \(formatPercentInt(pct))")
                            .font(.system(size: 8.5, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 36)
    }
}

// MARK: - Prompt Cache Hit vs Miss Column

private struct InferenceCacheImpactColumn: View {
    let scope: ModelInferenceContextScopeSummary
    let language: WidgetLanguage

    @Environment(\.colorScheme) private var colorScheme

    private var tierByKind: [ModelInferenceCacheTierKind: ModelInferenceCacheImpactTier] {
        Dictionary(uniqueKeysWithValues: scope.cacheImpactTiers.map { ($0.kind, $0) })
    }

    private var maxP90: Double {
        max(scope.cacheImpactTiers.map(\.p90DurationSeconds).max() ?? 10, 1)
    }

    private var highP50Baseline: Double? {
        tierByKind[.high]?.p50DurationSeconds
    }

    var body: some View {
        let lookup = tierByKind
        let ceiling = maxP90

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(language.text("缓存命中影响", "Cache hit impact"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                Text(language.text("≥32K 输入", "≥32K input"))
                    .font(.system(size: 8.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            if scope.cacheImpactSampleCount == 0 {
                Text(language.text("当前周期无 ≥32K 输入样本", "No ≥32K input calls in window"))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 112, alignment: .center)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(ModelInferenceCacheTierKind.allCases) { kind in
                        cacheTierRow(kind: kind, tier: lookup[kind], maxP90: ceiling)
                    }
                }
            }

            Spacer(minLength: 0)

            cacheSummaryFooter(lookup: lookup)
        }
        .frame(minHeight: 196, alignment: .topLeading)
    }

    private func cacheTierRow(
        kind: ModelInferenceCacheTierKind,
        tier: ModelInferenceCacheImpactTier?,
        maxP90: Double
    ) -> some View {
        let tone = cacheTierColor(kind)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(cacheTierTitle(kind))
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.primary)
                if let tier, scope.cacheImpactSampleCount > 0 {
                    let share = Double(tier.callCount) / Double(scope.cacheImpactSampleCount)
                    Text(formatPercentInt(share))
                        .font(.system(size: 8.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text(multiplierBadge(kind: kind, tier: tier))
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tier != nil ? tone : FixedVisualPalette.statusNeutral)
            }

            GeometryReader { barProxy in
                let w = max(barProxy.size.width, 1)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(FixedVisualPalette.surfaceTrack)
                    if let tier {
                        let p90W = max(6, w * CGFloat(min(max(tier.p90DurationSeconds / maxP90, 0), 1)))
                        let p50W = max(5, w * CGFloat(min(max(tier.p50DurationSeconds / maxP90, 0), 1)))
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(tone.opacity(0.24))
                            .frame(width: p90W)
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(tone.opacity(0.86))
                            .frame(width: p50W)
                    }
                }
            }
            .frame(height: 10)

            if let tier {
                HStack(spacing: 6) {
                    Text("P50 \(formatCompactDuration(tier.p50DurationSeconds)) · P90 \(formatCompactDuration(tier.p90DurationSeconds))")
                        .font(.system(size: 8.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text("\(formatCompactRate(tier.effectiveOutputTokensPerSecond)) tok/s")
                        .font(.system(size: 8.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(language.text("暂无记录", "No records"))
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func cacheSummaryFooter(lookup: [ModelInferenceCacheTierKind: ModelInferenceCacheImpactTier]) -> some View {
        HStack(spacing: 6) {
            if let mult = scope.cacheMissSlowdownMultiplier {
                let uncachedStr = scope.cacheMissAverageUncachedTokens.map {
                    language.text(" · 均重算 \(formatCompactTokenNumber($0))", " · avg \(formatCompactTokenNumber($0)) uncached")
                } ?? ""
                Text(language.text("掉缓存耗时放大", "Cache-miss slowdown"))
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text("\(String(format: "%.1f×", mult))\(uncachedStr)")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(mult >= 2.0 ? FixedVisualPalette.statusDanger : FixedVisualPalette.statusWarning)
                    .lineLimit(1)
            } else if let high = lookup[.high], lookup[.miss] == nil {
                Text(language.text("长上下文缓存", "Long-ctx cache"))
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(language.text(
                    "无掉缓存（\(high.callCount) 次高命中）",
                    "No misses (\(high.callCount) high-hit)"
                ))
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(FixedVisualPalette.statusSuccess)
                .lineLimit(1)
            } else {
                Text(language.text("掉缓存样本不足", "Low miss sample"))
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(language.text("满 3 次计算倍率", "Needs ≥3 misses"))
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(FixedVisualPalette.surfaceTrack)
        )
    }

    private func cacheTierTitle(_ kind: ModelInferenceCacheTierKind) -> String {
        switch kind {
        case .high: language.text("高命中 ≥80%", "High ≥80%")
        case .partial: language.text("部分命中 20–80%", "Partial 20–80%")
        case .miss: language.text("掉缓存 <20%", "Miss <20%")
        }
    }

    private func cacheTierColor(_ kind: ModelInferenceCacheTierKind) -> Color {
        switch kind {
        case .high: FixedVisualPalette.statusSuccess
        case .partial: FixedVisualPalette.statusWarning
        case .miss: FixedVisualPalette.statusDanger
        }
    }

    private func multiplierBadge(kind: ModelInferenceCacheTierKind, tier: ModelInferenceCacheImpactTier?) -> String {
        guard let tier else { return "--" }
        if kind == .high { return "1.0×" }
        guard let base = highP50Baseline, base > 0 else { return "\(tier.callCount)" }
        let ratio = tier.p50DurationSeconds / base
        return language.text(
            String(format: "%.1f× 慢", ratio),
            String(format: "%.1f×", ratio)
        )
    }
}

// MARK: - Shared Formatting Helpers

private func degradationColor(for level: ModelInferenceDegradationLevel) -> Color {
    switch level {
    case .normal: FixedVisualPalette.statusSuccess
    case .watch: FixedVisualPalette.statusWarning
    case .high: FixedVisualPalette.statusDanger
    case .notApplicable, .insufficientData: FixedVisualPalette.statusNeutral
    }
}

private func localizedDegradationLevel(_ level: ModelInferenceDegradationLevel, language: WidgetLanguage) -> String {
    switch level {
    case .normal: language.text("正常", "Normal")
    case .watch: language.text("关注", "Watch")
    case .high: language.text("高风险", "High risk")
    case .notApplicable: language.text("低思考档", "Low-think")
    case .insufficientData: language.text("样本不足", "Low sample")
    }
}

private func inferenceModelColor(_ model: String, tokens: ResolvedVisualTokens) -> Color {
    let colors = tokens.data.modelSeries ?? tokens.data.series
    guard !colors.isEmpty else { return tokens.accent.primary.color }
    var hash: UInt64 = 14_695_981_039_346_656_037
    for byte in model.utf8 {
        hash ^= UInt64(byte)
        hash &*= 1_099_511_628_211
    }
    return colors[Int(hash % UInt64(colors.count))].color
}

private func shortModelName(_ model: String) -> String {
    model.replacingOccurrences(of: "gpt-", with: "")
}

private func formatPercentInt(_ ratio: Double) -> String {
    let clamped = min(max(ratio, 0), 1)
    if clamped > 0 && clamped < 0.005 { return "<1%" }
    return "\(Int((clamped * 100).rounded()))%"
}

private func formatCompactRate(_ value: Double) -> String {
    value < 10 ? String(format: "%.1f", value) : String(format: "%.0f", value)
}

private func formatCompactDuration(_ seconds: Double) -> String {
    seconds < 10 ? String(format: "%.1fs", seconds) : String(format: "%.0fs", seconds)
}

private func formatCompactTokenNumber(_ value: Double) -> String {
    let safe = max(value, 0)
    if safe >= 1_000_000 { return String(format: "%.1fM", safe / 1_000_000) }
    if safe >= 10_000 { return String(format: "%.0fK", safe / 1_000) }
    if safe >= 1_000 { return String(format: "%.1fK", safe / 1_000) }
    if safe > 0 && safe < 1 { return String(format: "%.1f", safe) }
    return String(format: "%.0f", safe)
}

private func clampedTooltipPosition(
    anchor: CGPoint,
    containerSize: CGSize,
    tooltipWidth: CGFloat,
    rowCount: Int
) -> CGPoint {
    let base = ChartTooltipLayout.position(
        anchor: anchor,
        containerSize: containerSize,
        rowCount: rowCount,
        compact: true
    )
    let margin: CGFloat = 8
    let halfW = tooltipWidth / 2
    let clampedX = min(
        max(base.x, halfW + margin),
        max(halfW + margin, containerSize.width - halfW - margin)
    )
    return CGPoint(x: clampedX, y: base.y)
}
