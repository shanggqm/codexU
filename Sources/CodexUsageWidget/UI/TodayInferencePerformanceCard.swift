import SwiftUI

private enum InferenceReasoningBarScale: String, CaseIterable, Identifiable, Equatable {
    case share
    case averagePerCall

    var id: String { rawValue }
}

struct TodayInferencePerformanceCard: View {
    let history: ModelInferencePerformanceHistory?
    var viewScope: RuntimeViewScope = .codex
    var visibleScopes: [RuntimeScope] = [.codex]
    var focusedComboID: String? = nil
    let language: WidgetLanguage

    @State private var period: ModelInferencePeriod = .today
    @State private var reasoningBarScale: InferenceReasoningBarScale = .share

    private let panelSpacing: CGFloat = 10
    private let scatterCardHeight: CGFloat = 336
    private let emptyCardHeight: CGFloat = 332
    private let unsupportedCardHeight: CGFloat = 368

    private var coveredScopes: [RuntimeScope] {
        switch viewScope {
        case .codex:
            return [.codex]
        case .claudeCode, .antigravity:
            return []
        case .all:
            return visibleScopes.contains(.codex) ? [.codex] : []
        }
    }

    private var isSupported: Bool {
        !coveredScopes.isEmpty
    }

    private var showsPartialCoverageBadge: Bool {
        viewScope.isAll && !coveredScopes.isEmpty && coveredScopes.count < visibleScopes.count
    }

    private var performance: ModelInferencePerformance? {
        history?.performance(for: period)
    }

    private var groups: [ModelInferencePerformanceGroup] {
        performance?.displayGroups() ?? []
    }

    var body: some View {
        if !isSupported {
            DashboardCard {
                VStack(alignment: .leading, spacing: 6) {
                    DashboardCardHeader(
                        title: language.text("实测推理表现", "Observed inference"),
                        systemName: "gauge.with.dots.needle.50percent",
                        helpTitle: language.text("统计规则与观看方法", "Statistics and chart guide"),
                        helpText: speedChartAlgorithmHelp
                    ) {
                        EmptyView()
                    }
                    unsupportedState
                }
            }
            .frame(height: unsupportedCardHeight)
        } else {
            VStack(alignment: .leading, spacing: panelSpacing) {
                topControlBar

                if groups.isEmpty {
                    DashboardCard {
                        VStack(alignment: .leading, spacing: 6) {
                            DashboardCardHeader(
                                title: language.text("推理耗时与流速", "Latency & throughput"),
                                systemName: "gauge.with.dots.needle.50percent",
                                helpTitle: language.text("统计规则与观看方法", "Statistics and chart guide"),
                                helpText: speedChartAlgorithmHelp
                            ) {
                                EmptyView()
                            }
                            compactEmptyState
                        }
                    }
                    .frame(height: emptyCardHeight)
                } else if let performance {
                    DashboardCard {
                        VStack(alignment: .leading, spacing: 6) {
                            DashboardCardHeader(
                                title: language.text("推理耗时与流速", "Latency & throughput"),
                                systemName: "gauge.with.dots.needle.50percent",
                                helpTitle: language.text("统计规则与观看方法", "Statistics and chart guide"),
                                helpText: speedChartAlgorithmHelp
                            ) {
                                EmptyView()
                            }
                            InferencePerformanceScatterPlot(performance: performance, language: language)
                        }
                    }
                    .frame(height: scatterCardHeight)

                    DashboardCard {
                        VStack(alignment: .leading, spacing: 6) {
                            DashboardCardHeader(
                                title: language.text("思考 Token 占比", "Reasoning token share"),
                                systemName: "chart.bar.xaxis",
                                helpTitle: language.text("思考占比口径说明", "Reasoning share guide"),
                                helpText: reasoningChartAlgorithmHelp
                            ) {
                                InferenceReasoningScaleControl(selection: $reasoningBarScale, language: language)
                            }
                            InferenceReasoningShareView(
                                performance: performance,
                                barScale: reasoningBarScale,
                                language: language
                            )
                        }
                    }

                    InferenceDriftMonitorCard(
                        performance: performance,
                        dailyFallbackPerformance: history?.sevenDays,
                        focusedComboID: focusedComboID,
                        language: language
                    )

                    InferenceContextLoadCard(
                        performance: performance,
                        language: language
                    )
                }
            }
            .onAppear {
                alignPeriodForFocusedCombo(focusedComboID)
            }
            .onChange(of: focusedComboID) { newID in
                alignPeriodForFocusedCombo(newID)
            }
        }
    }

    private func alignPeriodForFocusedCombo(_ comboID: String?) {
        guard let comboID, !comboID.isEmpty else { return }
        if history?.today?.comboDrifts?.contains(where: { $0.id == comboID }) == true {
            period = .today
        } else if history?.sevenDays?.comboDrifts?.contains(where: { $0.id == comboID }) == true {
            period = .sevenDays
        } else if history?.twentyEightDays?.comboDrifts?.contains(where: { $0.id == comboID }) == true {
            period = .twentyEightDays
        }
    }

    private var topControlBar: some View {
        HStack(spacing: 8) {
            InferencePeriodControl(selection: $period, language: language)

            Spacer(minLength: 6)

            if let performance {
                Text(periodSummaryText(performance))
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if showsPartialCoverageBadge {
                InfoChip(
                    title: language.text("覆盖", "Scope"),
                    value: language.text("仅含 Codex", "Codex only")
                )
                .help(language.text(
                    "当前仅 Codex 本机记录完整调用耗时与思考 token 拆分；Claude Code 与 Antigravity 暂未提供调用耗时采样。",
                    "Only Codex currently records full call duration and reasoning token splits locally; Claude Code and Antigravity do not expose call duration samples yet."
                ))
            }
        }
    }

    private func periodSummaryText(_ performance: ModelInferencePerformance) -> String {
        let calls = performance.totalCallCount.formatted()
        let comboCount = performance.groups.count
        if performance.period == .today {
            return language.text(
                "\(calls) 次调用 · \(comboCount) 组合",
                "\(calls) calls · \(comboCount) groups"
            )
        }
        return language.text(
            "\(calls) 次调用 · \(comboCount) 组合 · \(performance.coverageDayCount) 日记录",
            "\(calls) calls · \(comboCount) groups · \(performance.coverageDayCount)d recorded"
        )
    }

    private var speedChartAlgorithmHelp: String {
        language.text(
            "数据：按模型 × 推理强度汇总所选周期内本机完成的模型调用；历史样本只保存在本机。\n横轴：窗口内完整调用耗时 P50；横线延伸至 P90，上限为所有组合最大 P90 的 1.4 倍。\n纵轴：窗口内全部输出 tokens（含 Reasoning）÷ 完整调用耗时。\n气泡：今日代表调用数，7 日与 28 日代表记录覆盖期内的日均调用数；不是 Session、线程或工具调用数。\n说明：Reasoning 占比是 token 占比，不是耗时占比；指标不是 TTFT 或可见文本解码 TPS。",
            "Data: completed on-device calls in the selected window, grouped by model × reasoning effort; history stays on this Mac.\nX: full-call duration P50 within the window; whiskers extend to P90, with the axis capped at 1.4× the largest P90.\nY: all output tokens, including reasoning, divided by full-call duration within the window.\nBubble: call count for Today, and daily-average calls over recorded coverage for 7 and 28 days—not session, thread, or tool-call counts.\nNote: reasoning share is a token share, not a duration share; this is not TTFT or visible-text decode TPS."
        )
    }

    private var reasoningChartAlgorithmHelp: String {
        language.text(
            "数据：按模型分组、推理强度有序汇总所选周期内本机完成的 Codex 模型调用。\n占比 %：每条横向堆叠条表示窗口内思考 tokens ÷ 全部输出 tokens（深色为思考，浅色为可见输出）。\n次均 tok：按单次调用平均输出量缩放，直观对比每次调用「想得多」还是「写得多」。\n悬停明细：披露单次思考 P50/P90（避免长尾拉高均值误判）、思考触发率（reasoning > 0 的调用占比）、可见交付吞吐（可见输出 ÷ 完整耗时）以及按该模型标准输出单价估算的思考等效费用（未区分高速档或长上下文倍率）。\n说明：思考占比是 token 占比，不是耗时占比。",
            "Data: completed on-device Codex model calls in the selected window, grouped by model and ordered by reasoning effort.\nShare %: each stacked bar shows window reasoning tokens ÷ total output tokens (solid = reasoning, tinted = visible output).\nAvg / call: scaled by average total output tokens per call to compare how much each call thinks vs. writes.\nHover details: per-call reasoning P50/P90, reasoning trigger rate (calls with reasoning > 0), visible delivery throughput (visible output ÷ full duration), and estimated reasoning cost at the model's standard output rate (excluding priority/long-context multipliers).\nNote: reasoning share is a token share, not a duration share."
        )
    }

    private var unsupportedState: some View {
        let title: String
        let detail: String
        switch viewScope {
        case .antigravity:
            title = language.text("Antigravity 暂不支持推理性能监测", "Inference performance is not supported for Antigravity yet")
            detail = language.text(
                "Antigravity 本机 transcript 暂未记录完整调用耗时与思考 token 拆分，该视图目前仅支持 Codex。",
                "Local Antigravity transcripts do not yet record full call duration or reasoning token splits. This view currently supports Codex only."
            )
        case .claudeCode:
            title = language.text("Claude Code 暂不支持推理性能监测", "Inference performance is not supported for Claude Code yet")
            detail = language.text(
                "Claude Code 本机 transcript 暂未记录完整调用耗时，该视图目前仅支持 Codex。",
                "Local Claude Code transcripts do not yet record full call duration. This view currently supports Codex only."
            )
        case .all, .codex:
            title = language.text("所选 Runtime 暂不支持推理性能监测", "Inference performance is unavailable for selected runtimes")
            detail = language.text(
                "当前展示范围内没有记录完整调用耗时的 Runtime；启用 Codex 后可查看实测推理表现。",
                "No visible runtime records full call duration locally; enable Codex to view observed inference performance."
            )
        }
        return HStack(spacing: 10) {
            Image(systemName: "chart.dots.scatter")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.tertiary)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(detail)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .accessibilityElement(children: .combine)
    }

    private var compactEmptyState: some View {
        HStack(spacing: 10) {
            Image(systemName: "chart.dots.scatter")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.tertiary)
            VStack(alignment: .leading, spacing: 3) {
                Text(emptyStateTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(language.text(
                    "完成带推理强度的 Codex 调用后，本机会持续记录",
                    "This Mac keeps recording completed Codex calls with reasoning effort"
                ))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .accessibilityElement(children: .combine)
    }

    private var emptyStateTitle: String {
        switch period {
        case .today:
            language.text("今天还没有足够记录", "Not enough records today")
        case .sevenDays:
            language.text("最近 7 日还没有足够记录", "Not enough records in the last 7 days")
        case .twentyEightDays:
            language.text("最近 28 日还没有足够记录", "Not enough records in the last 28 days")
        }
    }
}

private struct InferenceReasoningScaleControl: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.visualTokens) private var visualTokens
    @Binding var selection: InferenceReasoningBarScale
    let language: WidgetLanguage

    var body: some View {
        HStack(spacing: 0) {
            ForEach(InferenceReasoningBarScale.allCases) { scale in
                Button {
                    selection = scale
                } label: {
                    Text(label(for: scale))
                        .font(.system(size: 9, weight: selection == scale ? .semibold : .medium))
                        .foregroundStyle(selection == scale ? Color.white : Color.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(selection == scale ? visualTokens.accent.primary.color : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == scale ? .isSelected : [])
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

    private func label(for scale: InferenceReasoningBarScale) -> String {
        switch scale {
        case .share: language.text("占比 %", "Share %")
        case .averagePerCall: language.text("次均 tok", "Avg / call")
        }
    }
}

private struct InferencePeriodControl: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.visualTokens) private var visualTokens
    @Binding var selection: ModelInferencePeriod
    let language: WidgetLanguage

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ModelInferencePeriod.allCases) { period in
                Button {
                    selection = period
                } label: {
                    Text(label(for: period))
                        .font(.system(size: 9, weight: selection == period ? .semibold : .medium))
                        .foregroundStyle(selection == period ? Color.white : Color.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(selection == period ? visualTokens.accent.primary.color : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == period ? .isSelected : [])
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

    private func label(for period: ModelInferencePeriod) -> String {
        switch period {
        case .today: language.text("今日", "Today")
        case .sevenDays: language.text("7 日均", "7d avg")
        case .twentyEightDays: language.text("28 日均", "28d avg")
        }
    }
}

private struct InferencePerformanceScatterPlot: View {
    let performance: ModelInferencePerformance
    let language: WidgetLanguage

    private var groups: [ModelInferencePerformanceGroup] {
        performance.displayGroups()
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.visualTokens) private var visualTokens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredGroupID: String?
    @State private var hoverAnchor: CGPoint = .zero

    private let plotLeft: CGFloat = 34
    private let plotRight: CGFloat = 12
    private let plotTop: CGFloat = 8
    private let plotBottom: CGFloat = 20
    private let tooltipWidth: CGFloat = 188
    private let axisDivisionCount = 4

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let width = max(size.width - plotLeft - plotRight, 1)
            let height = max(size.height - plotTop - plotBottom, 1)
            let maximumDuration = max((groups.map(\.p90DurationSeconds).max() ?? 1) * 1.4, 1)
            let maximumThroughput = max((groups.map(\.effectiveOutputTokensPerSecond).max() ?? 1) * 1.16, 1)
            let maximumCalls = max(groups.map(\.averageDailyCallCount).max() ?? 1, 1)

            ZStack(alignment: .topLeading) {
                chartGrid(size: size, width: width, height: height)

                ForEach(groups) { group in
                    let y = yPosition(
                        group.effectiveOutputTokensPerSecond,
                        height: height,
                        maximum: maximumThroughput
                    )
                    let medianX = xPosition(group.p50DurationSeconds, width: width, maximum: maximumDuration)
                    let p90X = xPosition(group.p90DurationSeconds, width: width, maximum: maximumDuration)
                    let color = modelColor(group.model)
                    let diameter = bubbleDiameter(
                        averageDailyCallCount: group.averageDailyCallCount,
                        maximumCalls: maximumCalls
                    )
                    let isHovered = hoveredGroupID == group.id

                    Path { path in
                        path.move(to: CGPoint(x: medianX, y: y))
                        path.addLine(to: CGPoint(x: p90X, y: y))
                        path.move(to: CGPoint(x: p90X, y: y - 4))
                        path.addLine(to: CGPoint(x: p90X, y: y + 4))
                    }
                    .stroke(color.opacity(0.60), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))

                    Circle()
                        .fill(color.opacity(0.82))
                        .overlay(
                            Circle().stroke(
                                Color.white.opacity(isHovered ? 0.95 : 0.72),
                                lineWidth: isHovered ? 2 : 1
                            )
                        )
                        .shadow(color: color.opacity(isHovered ? 0.42 : 0), radius: 5)
                        .frame(
                            width: diameter + (isHovered ? 3 : 0),
                            height: diameter + (isHovered ? 3 : 0)
                        )
                        .position(x: medianX, y: y)
                        .allowsHitTesting(false)

                    pointLabel(
                        group,
                        color: color,
                        p90X: p90X,
                        y: y,
                        plotWidth: width,
                        isHovered: isHovered
                    )
                }

                axisLabels(
                    size: size,
                    width: width,
                    height: height,
                    maximumDuration: maximumDuration,
                    maximumThroughput: maximumThroughput
                )

                if let hoveredGroup = groups.first(where: { $0.id == hoveredGroupID }) {
                    let payload = tooltipPayload(hoveredGroup)
                    ChartTooltipView(payload: payload, prefersOpaqueSurface: true, compact: true)
                        .frame(width: tooltipWidth)
                        .fixedSize(horizontal: false, vertical: true)
                        .position(
                            ChartTooltipLayout.position(
                                anchor: hoverAnchor,
                                containerSize: size,
                                rowCount: payload.rows.count,
                                compact: true
                            )
                        )
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        .zIndex(10)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    updateHover(
                        location: location,
                        width: width,
                        height: height,
                        maximumDuration: maximumDuration,
                        maximumThroughput: maximumThroughput,
                        maximumCalls: maximumCalls
                    )
                case .ended:
                    hoveredGroupID = nil
                }
            }
            .gesture(
                SpatialTapGesture()
                    .onEnded { event in
                        updateHover(
                            location: event.location,
                            width: width,
                            height: height,
                            maximumDuration: maximumDuration,
                            maximumThroughput: maximumThroughput,
                            maximumCalls: maximumCalls
                        )
                    }
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hoveredGroupID)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(chartAccessibilityLabel)
    }

    private func chartGrid(size: CGSize, width: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0...axisDivisionCount, id: \.self) { index in
                let fraction = CGFloat(index) / CGFloat(axisDivisionCount)
                Path { path in
                    let x = plotLeft + width * fraction
                    path.move(to: CGPoint(x: x, y: plotTop))
                    path.addLine(to: CGPoint(x: x, y: plotTop + height))
                }
                .stroke(
                    FixedVisualPalette.cardStroke(
                        colorScheme,
                        elevated: true,
                        increasedContrast: true
                    ),
                    style: StrokeStyle(lineWidth: 0.9, dash: [3, 3])
                )
            }

            ForEach(0...axisDivisionCount, id: \.self) { index in
                let fraction = CGFloat(index) / CGFloat(axisDivisionCount)
                Path { path in
                    let y = plotTop + height * fraction
                    path.move(to: CGPoint(x: plotLeft, y: y))
                    path.addLine(to: CGPoint(x: plotLeft + width, y: y))
                }
                .stroke(
                    FixedVisualPalette.cardStroke(
                        colorScheme,
                        elevated: true,
                        increasedContrast: true
                    ),
                    style: StrokeStyle(lineWidth: 0.9, dash: [3, 3])
                )
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }

    private func pointLabel(
        _ group: ModelInferencePerformanceGroup,
        color: Color,
        p90X: CGFloat,
        y: CGFloat,
        plotWidth: CGFloat,
        isHovered: Bool
    ) -> some View {
        let plotRight = plotLeft + plotWidth
        let labelLeadingX = min(max(p90X + 6, plotLeft), plotRight)
        let availableWidth = max(plotRight - labelLeadingX, 1)
        let labelFrameHeight: CGFloat = 18
        return HStack(spacing: 4) {
            Circle().fill(color).frame(width: 5, height: 5)
            labelText(group)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(isHovered ? color.opacity(0.18) : FixedVisualPalette.surfaceTrack.opacity(0.58))
        )
        .fixedSize()
        .frame(width: availableWidth, height: labelFrameHeight, alignment: .leading)
        .offset(x: labelLeadingX, y: y - labelFrameHeight / 2)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pointAccessibilityLabel(group))
    }

    private func labelText(_ group: ModelInferencePerformanceGroup) -> some View {
        Text("\(shortModelName(group.model)) · \(displayEffort(group.effort))")
            .font(.system(size: 8.5, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private func axisLabels(
        size: CGSize,
        width: CGFloat,
        height: CGFloat,
        maximumDuration: Double,
        maximumThroughput: Double
    ) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0...axisDivisionCount, id: \.self) { index in
                let fraction = CGFloat(index) / CGFloat(axisDivisionCount)
                let value = maximumThroughput * (1 - Double(fraction))
                Text(formatAxisValue(value))
                    .position(x: plotLeft - 16, y: plotTop + height * fraction)
            }

            ForEach(0...axisDivisionCount, id: \.self) { index in
                let fraction = CGFloat(index) / CGFloat(axisDivisionCount)
                let value = maximumDuration * Double(fraction)
                Text(index == 0 ? "0" : "\(formatAxisValue(value))s")
                    .position(x: plotLeft + width * fraction, y: plotTop + height + 12)
            }

            Text("tok/s")
                .position(x: plotLeft + 18, y: plotTop + 4)
            Text(language.text("P50 完整调用耗时", "P50 full-call duration"))
                .position(x: plotLeft + width - 60, y: plotTop + height + 12)
        }
        .font(.system(size: 8.5, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }

    private func xPosition(_ value: Double, width: CGFloat, maximum: Double) -> CGFloat {
        plotLeft + width * CGFloat(min(max(value / maximum, 0), 1))
    }

    private func yPosition(_ value: Double, height: CGFloat, maximum: Double) -> CGFloat {
        plotTop + height * CGFloat(1 - min(max(value / maximum, 0), 1))
    }

    private func bubbleDiameter(averageDailyCallCount: Double, maximumCalls: Double) -> CGFloat {
        let normalized = sqrt(max(averageDailyCallCount, 0) / max(maximumCalls, 1))
        return 7 + CGFloat(normalized) * 9
    }

    private func updateHover(
        location: CGPoint,
        width: CGFloat,
        height: CGFloat,
        maximumDuration: Double,
        maximumThroughput: Double,
        maximumCalls: Double
    ) {
        var nearest: (group: ModelInferencePerformanceGroup, point: CGPoint, distance: CGFloat)?

        for group in groups {
            let point = CGPoint(
                x: xPosition(group.p50DurationSeconds, width: width, maximum: maximumDuration),
                y: yPosition(group.effectiveOutputTokensPerSecond, height: height, maximum: maximumThroughput)
            )
            let distance = hypot(location.x - point.x, location.y - point.y)
            let diameter = bubbleDiameter(
                averageDailyCallCount: group.averageDailyCallCount,
                maximumCalls: maximumCalls
            )
            let hitRadius = max(18, diameter / 2 + 8)
            guard distance <= hitRadius else { continue }
            if nearest == nil || distance < (nearest?.distance ?? .greatestFiniteMagnitude) {
                nearest = (group, point, distance)
            }
        }

        hoveredGroupID = nearest?.group.id
        if let point = nearest?.point {
            hoverAnchor = point
        }
    }

    private func modelColor(_ model: String) -> Color {
        let colors = visualTokens.data.modelSeries ?? visualTokens.data.series
        guard !colors.isEmpty else { return visualTokens.accent.primary.color }
        return colors[stableColorSlot(model, count: colors.count)].color
    }

    private func stableColorSlot(_ value: String, count: Int) -> Int {
        guard count > 0 else { return 0 }
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return Int(hash % UInt64(count))
    }

    private func shortModelName(_ model: String) -> String {
        model.replacingOccurrences(of: "gpt-", with: "")
    }

    private func displayEffort(_ effort: String) -> String {
        formattedModelInferenceEffort(effort)
    }

    private func tooltipPayload(_ group: ModelInferencePerformanceGroup) -> ChartTooltipPayload {
        var rows = [
            ChartTooltipRow(
                id: "model-calls",
                label: language.text("模型调用", "Model calls"),
                value: language.text("\(group.callCount) 次 · 跨 Session", "\(group.callCount) · across sessions")
            )
        ]
        if performance.period != .today {
            rows.append(
                ChartTooltipRow(
                    id: "daily-average-calls",
                    label: language.text("日均调用", "Daily avg calls"),
                    value: language.text(
                        "\(formatCallAverage(group.averageDailyCallCount)) 次 · \(performance.coverageDayCount) 日记录",
                        "\(formatCallAverage(group.averageDailyCallCount)) · \(performance.coverageDayCount)d recorded"
                    )
                )
            )
        }
        rows.append(contentsOf: [
            ChartTooltipRow(
                id: "average",
                label: language.text("平均耗时", "Average"),
                value: formatDuration(group.averageDurationSeconds)
            ),
            ChartTooltipRow(id: "p50", label: "P50", value: formatDuration(group.p50DurationSeconds)),
            ChartTooltipRow(id: "p90", label: "P90", value: formatDuration(group.p90DurationSeconds)),
            ChartTooltipRow(
                id: "throughput",
                label: language.text("有效吞吐", "Throughput"),
                value: "\(formatThroughput(group.effectiveOutputTokensPerSecond)) tok/s"
            ),
            ChartTooltipRow(
                id: "throughput-basis",
                label: language.text("吞吐口径", "Throughput basis"),
                value: language.text("全部输出 ÷ 完整耗时", "All output ÷ full duration")
            ),
            ChartTooltipRow(
                id: "reasoning-share",
                label: "Reasoning tokens",
                value: reasoningTokenDisclosure(group)
            )
        ])
        return ChartTooltipPayload(
            title: "\(group.model) · \(displayEffort(group.effort))",
            rows: rows
        )
    }

    private func pointAccessibilityLabel(_ group: ModelInferencePerformanceGroup) -> String {
        let callSummary: String
        if performance.period == .today {
            callSummary = language.text(
                "跨 Session 汇总 \(group.callCount) 次模型调用",
                "\(group.callCount) model calls aggregated across sessions"
            )
        } else {
            callSummary = language.text(
                "跨 Session 汇总 \(group.callCount) 次模型调用，记录覆盖期日均 \(formatCallAverage(group.averageDailyCallCount)) 次",
                "\(group.callCount) model calls aggregated across sessions, \(formatCallAverage(group.averageDailyCallCount)) daily average over recorded coverage"
            )
        }
        return language.text(
            "\(group.model)，推理强度 \(displayEffort(group.effort))，\(callSummary)，平均耗时 \(formatDuration(group.averageDurationSeconds))，P50 \(formatDuration(group.p50DurationSeconds))，P90 \(formatDuration(group.p90DurationSeconds))，有效吞吐 \(formatThroughput(group.effectiveOutputTokensPerSecond)) tokens 每秒，口径为全部输出 tokens 除以完整耗时，Reasoning tokens 占 \(formatPercentage(reasoningTokenShare(group)))",
            "\(group.model), reasoning effort \(displayEffort(group.effort)), \(callSummary), average \(formatDuration(group.averageDurationSeconds)), P50 \(formatDuration(group.p50DurationSeconds)), P90 \(formatDuration(group.p90DurationSeconds)), effective throughput \(formatThroughput(group.effectiveOutputTokensPerSecond)) tokens per second using all output tokens divided by full duration, reasoning tokens are \(formatPercentage(reasoningTokenShare(group)))"
        )
    }

    private func reasoningTokenDisclosure(_ group: ModelInferencePerformanceGroup) -> String {
        "\(TokenFormatter.format(group.reasoningOutputTokens)) / \(TokenFormatter.format(group.outputTokens)) · \(formatPercentage(reasoningTokenShare(group)))"
    }

    private func reasoningTokenShare(_ group: ModelInferencePerformanceGroup) -> Double {
        guard group.outputTokens > 0 else { return 0 }
        return Double(group.reasoningOutputTokens) / Double(group.outputTokens)
    }

    private func formatPercentage(_ ratio: Double) -> String {
        "\(Int((min(max(ratio, 0), 1) * 100).rounded()))%"
    }

    private func formatDuration(_ seconds: Double) -> String {
        seconds < 10 ? String(format: "%.1fs", seconds) : String(format: "%.0fs", seconds)
    }

    private func formatThroughput(_ value: Double) -> String {
        value < 10 ? String(format: "%.1f", value) : String(format: "%.0f", value)
    }

    private func formatCallAverage(_ value: Double) -> String {
        value < 10 ? String(format: "%.1f", value) : String(format: "%.0f", value)
    }

    private var chartAccessibilityLabel: String {
        switch performance.period {
        case .today:
            language.text("今日模型推理表现散点图", "Today's model inference scatter plot")
        case .sevenDays:
            language.text("最近 7 日平均模型推理表现散点图", "7-day average model inference scatter plot")
        case .twentyEightDays:
            language.text("最近 28 日平均模型推理表现散点图", "28-day average model inference scatter plot")
        }
    }

    private func formatAxisValue(_ value: Double) -> String {
        value < 10 ? String(format: "%.1f", value) : String(format: "%.0f", value)
    }
}

private struct InferenceReasoningShareView: View {
    let performance: ModelInferencePerformance
    let barScale: InferenceReasoningBarScale
    let language: WidgetLanguage

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.visualTokens) private var visualTokens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredGroupID: String?
    @State private var hoverAnchor: CGPoint = .zero

    private let stageCoordinateSpace = "inferenceReasoningStage"
    private let labelColumnWidth: CGFloat = 158
    private let readoutColumnWidth: CGFloat = 148
    private let rowHorizontalPadding: CGFloat = 6
    private let tooltipWidth: CGFloat = 212

    private var groups: [ModelInferencePerformanceGroup] {
        performance.reasoningDisplayGroups()
    }

    private var maxAverageOutputPerCall: Double {
        max(groups.map(\.averageOutputTokensPerCall).max() ?? 1, 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            summaryHeaderBar

            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                    let isNewModelGroup = index == 0
                        || groups[index - 1].model.lowercased() != group.model.lowercased()
                    if index > 0 && isNewModelGroup {
                        Rectangle()
                            .fill(FixedVisualPalette.cardStroke(colorScheme).opacity(0.65))
                            .frame(height: 0.7)
                            .padding(.horizontal, rowHorizontalPadding)
                            .padding(.vertical, 2)
                            .accessibilityHidden(true)
                    }
                    reasoningRow(
                        group: group,
                        isFirstInModelGroup: isNewModelGroup,
                        isHovered: hoveredGroupID == group.id
                    )
                }
            }
            .padding(.vertical, 1)

            scaleFooterAxis
        }
        .frame(maxWidth: .infinity, minHeight: 168, alignment: .topLeading)
        .coordinateSpace(name: stageCoordinateSpace)
        .overlay {
            GeometryReader { proxy in
                if let hoveredGroup = groups.first(where: { $0.id == hoveredGroupID }) {
                    let payload = tooltipPayload(hoveredGroup)
                    ChartTooltipView(payload: payload, prefersOpaqueSurface: true, compact: true)
                        .frame(width: tooltipWidth)
                        .fixedSize(horizontal: false, vertical: true)
                        .position(
                            tooltipPosition(
                                anchor: hoverAnchor,
                                containerSize: proxy.size,
                                rowCount: payload.rows.count
                            )
                        )
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        .zIndex(10)
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hoveredGroupID)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityChartLabel)
    }

    private var summaryHeaderBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                summaryStat(
                    label: language.text("总思考占比", "Reasoning share"),
                    value: formatPercentage(performance.overallReasoningTokenShare)
                )
                summarySeparator
                summaryStat(
                    label: language.text("次均思/显", "Avg reas/vis"),
                    value: "\(formatCompactTokens(performance.averageReasoningTokensPerCall)) / \(formatCompactTokens(performance.averageVisibleOutputTokensPerCall))"
                )
                if let triggerRate = performance.overallReasoningTriggerRate {
                    summarySeparator
                    summaryStat(
                        label: language.text("触发率", "Triggered"),
                        value: formatPercentage(triggerRate)
                    )
                }
            }
            .lineLimit(1)

            Spacer(minLength: 6)

            HStack(spacing: 10) {
                legendSwatch(
                    label: language.text("思考", "Reasoning"),
                    fill: visualTokens.accent.primary.color.opacity(0.84),
                    stroke: Color.clear
                )
                legendSwatch(
                    label: language.text("可见输出", "Visible"),
                    fill: visualTokens.accent.primary.color.opacity(0.24),
                    stroke: visualTokens.accent.primary.color.opacity(0.50)
                )
            }
        }
        .frame(height: 20)
    }

    private func summaryStat(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(label)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
        }
    }

    private var summarySeparator: some View {
        Text("·")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    private func legendSwatch(label: String, fill: Color, stroke: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(fill)
                .overlay(
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .strokeBorder(stroke, lineWidth: 0.75)
                )
                .frame(width: 9, height: 6)
            Text(label)
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityHidden(true)
    }

    private func reasoningRow(
        group: ModelInferencePerformanceGroup,
        isFirstInModelGroup: Bool,
        isHovered: Bool
    ) -> some View {
        let color = modelColor(group.model)
        let hoverFill = color.opacity(colorScheme == .dark ? 0.14 : 0.09)

        return HStack(spacing: 8) {
            HStack(spacing: 5) {
                Circle()
                    .fill(color.opacity(isFirstInModelGroup ? 0.95 : 0.65))
                    .frame(width: 6, height: 6)
                Text(shortModelName(group.model))
                    .font(.system(size: 9.5, weight: isFirstInModelGroup ? .semibold : .medium, design: .rounded))
                    .foregroundStyle(isFirstInModelGroup ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Text(formattedModelInferenceEffort(group.effort))
                    .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 5)
                    .frame(height: 16)
                    .background(
                        Capsule(style: .continuous)
                            .fill(FixedVisualPalette.controlFill(colorScheme))
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.7)
                            )
                    )
            }
            .frame(width: labelColumnWidth, alignment: .leading)

            stackedBar(group: group, color: color, isHovered: isHovered)
                .frame(maxWidth: .infinity)
                .frame(height: 14)

            rowNumericReadout(group: group)
                .frame(width: readoutColumnWidth, alignment: .trailing)
        }
        .padding(.horizontal, rowHorizontalPadding)
        .frame(height: 25)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovered ? hoverFill : Color.clear)
        )
        .contentShape(Rectangle())
        .onContinuousHover(coordinateSpace: .named(stageCoordinateSpace)) { phase in
            switch phase {
            case .active(let location):
                hoveredGroupID = group.id
                hoverAnchor = location
            case .ended:
                if hoveredGroupID == group.id {
                    hoveredGroupID = nil
                }
            }
        }
        .gesture(
            SpatialTapGesture(coordinateSpace: .named(stageCoordinateSpace))
                .onEnded { event in
                    if hoveredGroupID == group.id {
                        hoveredGroupID = nil
                    } else {
                        hoveredGroupID = group.id
                        hoverAnchor = event.location
                    }
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(rowAccessibilityLabel(group))
    }

    private func stackedBar(
        group: ModelInferencePerformanceGroup,
        color: Color,
        isHovered: Bool
    ) -> some View {
        GeometryReader { barProxy in
            let trackWidth = max(barProxy.size.width, 1)
            let barFraction: Double = switch barScale {
            case .share:
                1.0
            case .averagePerCall:
                min(max(group.averageOutputTokensPerCall / maxAverageOutputPerCall, 0), 1)
            }
            let totalWidth = group.outputTokens > 0
                ? max(4, trackWidth * CGFloat(barFraction))
                : 0
            let hasReasoning = group.clampedReasoningOutputTokens > 0
            let hasVisible = group.visibleOutputTokens > 0
            let gap: CGFloat = (hasReasoning && hasVisible && totalWidth > 6) ? 1.5 : 0
            let rawReasoningWidth = totalWidth * CGFloat(group.reasoningTokenShare)
            let reasoningWidth: CGFloat = if !hasReasoning {
                0
            } else if !hasVisible {
                totalWidth
            } else {
                min(max(rawReasoningWidth, 2), max(totalWidth - gap - 2, 2))
            }
            let visibleWidth: CGFloat = hasVisible
                ? max(0, totalWidth - reasoningWidth - gap)
                : 0

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(FixedVisualPalette.surfaceTrack)

                ForEach([0.25, 0.5, 0.75], id: \.self) { tick in
                    Rectangle()
                        .fill(FixedVisualPalette.cardStroke(colorScheme, elevated: true).opacity(0.55))
                        .frame(width: 0.7)
                        .offset(x: trackWidth * CGFloat(tick))
                }

                HStack(spacing: gap) {
                    if reasoningWidth > 0 {
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(color.opacity(isHovered ? 0.96 : 0.84))
                            .frame(width: reasoningWidth)
                    }
                    if visibleWidth > 0 {
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(color.opacity(isHovered ? 0.34 : 0.24))
                            .overlay(
                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                    .strokeBorder(color.opacity(isHovered ? 0.62 : 0.45), lineWidth: 0.75)
                            )
                            .frame(width: visibleWidth)
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    @ViewBuilder
    private func rowNumericReadout(group: ModelInferencePerformanceGroup) -> some View {
        switch barScale {
        case .share:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(formatPercentage(group.reasoningTokenShare))
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .frame(width: 34, alignment: .trailing)
                Text(language.text(
                    "均 \(formatCompactTokens(group.averageReasoningTokensPerCall)) / \(formatCompactTokens(group.averageOutputTokensPerCall))",
                    "avg \(formatCompactTokens(group.averageReasoningTokensPerCall)) / \(formatCompactTokens(group.averageOutputTokensPerCall))"
                ))
                .font(.system(size: 8.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .frame(width: 108, alignment: .trailing)
            }
        case .averagePerCall:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(formatCompactTokens(group.averageReasoningTokensPerCall)) tok")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
                    .frame(width: 58, alignment: .trailing)
                Text(language.text(
                    "\(formatPercentage(group.reasoningTokenShare)) · \(group.callCount)次",
                    "\(formatPercentage(group.reasoningTokenShare)) · \(group.callCount)"
                ))
                .font(.system(size: 8.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .frame(width: 84, alignment: .trailing)
            }
        }
    }

    private var scaleFooterAxis: some View {
        HStack(spacing: 0) {
            ForEach(0...4, id: \.self) { index in
                if index > 0 {
                    Spacer(minLength: 0)
                }
                Text(axisTickLabel(step: index))
                    .font(.system(size: 8, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.leading, labelColumnWidth + 8 + rowHorizontalPadding)
        .padding(.trailing, readoutColumnWidth + 8 + rowHorizontalPadding)
        .frame(height: 12)
        .accessibilityHidden(true)
    }

    private func axisTickLabel(step: Int) -> String {
        let fraction = Double(step) / 4.0
        switch barScale {
        case .share:
            return "\(Int((fraction * 100).rounded()))%"
        case .averagePerCall:
            let value = maxAverageOutputPerCall * fraction
            if step == 0 { return "0" }
            if step == 4 {
                return language.text(
                    "\(formatCompactTokens(value)) tok/次",
                    "\(formatCompactTokens(value)) tok"
                )
            }
            return formatCompactTokens(value)
        }
    }

    private func tooltipPosition(anchor: CGPoint, containerSize: CGSize, rowCount: Int) -> CGPoint {
        let base = ChartTooltipLayout.position(
            anchor: anchor,
            containerSize: containerSize,
            rowCount: rowCount,
            compact: true
        )
        let margin: CGFloat = 8
        let halfWidth = tooltipWidth / 2
        let clampedX = min(
            max(base.x, halfWidth + margin),
            max(halfWidth + margin, containerSize.width - halfWidth - margin)
        )
        return CGPoint(x: clampedX, y: base.y)
    }

    private func tooltipPayload(_ group: ModelInferencePerformanceGroup) -> ChartTooltipPayload {
        var rows: [ChartTooltipRow] = [
            ChartTooltipRow(
                id: "model-calls",
                label: language.text("模型调用", "Model calls"),
                value: language.text("\(group.callCount) 次 · 跨 Session", "\(group.callCount) · across sessions")
            )
        ]
        if performance.period != .today {
            rows.append(
                ChartTooltipRow(
                    id: "daily-average-calls",
                    label: language.text("日均调用", "Daily avg calls"),
                    value: language.text(
                        "\(formatCallAverage(group.averageDailyCallCount)) 次 · \(performance.coverageDayCount) 日记录",
                        "\(formatCallAverage(group.averageDailyCallCount)) · \(performance.coverageDayCount)d recorded"
                    )
                )
            )
        }
        rows.append(
            ChartTooltipRow(
                id: "reasoning-total",
                label: language.text("总体思考占比", "Reasoning share"),
                value: "\(TokenFormatter.format(group.clampedReasoningOutputTokens)) / \(TokenFormatter.format(group.outputTokens)) · \(formatPercentage(group.reasoningTokenShare))"
            )
        )
        rows.append(
            ChartTooltipRow(
                id: "per-call-average",
                label: language.text("单次均值", "Avg per call"),
                value: language.text(
                    "思考 \(formatCompactTokens(group.averageReasoningTokensPerCall)) · 可见 \(formatCompactTokens(group.averageVisibleOutputTokensPerCall))",
                    "reas \(formatCompactTokens(group.averageReasoningTokensPerCall)) · vis \(formatCompactTokens(group.averageVisibleOutputTokensPerCall))"
                )
            )
        )
        if let p50Reas = group.p50ReasoningTokens, let p90Reas = group.p90ReasoningTokens {
            rows.append(
                ChartTooltipRow(
                    id: "reasoning-distribution",
                    label: language.text("单次思考分位", "Reasoning P50/P90"),
                    value: "P50 \(formatCompactTokens(p50Reas)) · P90 \(formatCompactTokens(p90Reas))"
                )
            )
        }
        if let triggerRate = group.reasoningTriggerRate, let triggered = group.reasoningCallCount {
            rows.append(
                ChartTooltipRow(
                    id: "trigger-rate",
                    label: language.text("思考触发率", "Trigger rate"),
                    value: language.text(
                        "\(formatPercentage(triggerRate)) (\(triggered)/\(group.callCount) 次)",
                        "\(formatPercentage(triggerRate)) (\(triggered)/\(group.callCount))"
                    )
                )
            )
        }
        rows.append(
            ChartTooltipRow(
                id: "visible-throughput",
                label: language.text("可见交付吞吐", "Visible throughput"),
                value: language.text(
                    "\(formatThroughput(group.visibleOutputTokensPerSecond)) tok/s（总 \(formatThroughput(group.effectiveOutputTokensPerSecond))）",
                    "\(formatThroughput(group.visibleOutputTokensPerSecond)) tok/s (all \(formatThroughput(group.effectiveOutputTokensPerSecond)))"
                )
            )
        )
        let reasoningCost = group.estimatedReasoningCost()
        rows.append(
            ChartTooltipRow(
                id: "reasoning-cost",
                label: language.text("思考等效费用", "Est. reasoning cost"),
                value: formatEstimatedCost(
                    reasoningCost.costUSD,
                    usesReferencePricing: reasoningCost.usesReferencePricing
                )
            )
        )
        return ChartTooltipPayload(
            title: "\(group.model) · \(formattedModelInferenceEffort(group.effort))",
            rows: rows
        )
    }

    private func rowAccessibilityLabel(_ group: ModelInferencePerformanceGroup) -> String {
        var parts = [
            language.text(
                "\(group.model)，推理强度 \(formattedModelInferenceEffort(group.effort))，\(group.callCount) 次调用，总体思考占 \(formatPercentage(group.reasoningTokenShare))，单次平均思考 \(formatCompactTokens(group.averageReasoningTokensPerCall)) tokens，单次平均可见输出 \(formatCompactTokens(group.averageVisibleOutputTokensPerCall)) tokens",
                "\(group.model), reasoning effort \(formattedModelInferenceEffort(group.effort)), \(group.callCount) calls, overall reasoning share \(formatPercentage(group.reasoningTokenShare)), average reasoning \(formatCompactTokens(group.averageReasoningTokensPerCall)) tokens, average visible output \(formatCompactTokens(group.averageVisibleOutputTokensPerCall)) tokens"
            )
        ]
        if let p50 = group.p50ReasoningTokens, let p90 = group.p90ReasoningTokens {
            parts.append(language.text(
                "单次思考 P50 \(formatCompactTokens(p50))，P90 \(formatCompactTokens(p90))",
                "per-call reasoning P50 \(formatCompactTokens(p50)), P90 \(formatCompactTokens(p90))"
            ))
        }
        if let trigger = group.reasoningTriggerRate {
            parts.append(language.text(
                "思考触发率 \(formatPercentage(trigger))",
                "reasoning trigger rate \(formatPercentage(trigger))"
            ))
        }
        parts.append(language.text(
            "可见交付吞吐 \(formatThroughput(group.visibleOutputTokensPerSecond)) tokens 每秒",
            "visible throughput \(formatThroughput(group.visibleOutputTokensPerSecond)) tokens per second"
        ))
        return parts.joined(separator: language.text("，", ", "))
    }

    private var accessibilityChartLabel: String {
        switch performance.period {
        case .today:
            language.text("今日模型推理思考占比图", "Today's model reasoning token share chart")
        case .sevenDays:
            language.text("最近 7 日模型推理思考占比图", "7-day model reasoning token share chart")
        case .twentyEightDays:
            language.text("最近 28 日模型推理思考占比图", "28-day model reasoning token share chart")
        }
    }

    private func modelColor(_ model: String) -> Color {
        let colors = visualTokens.data.modelSeries ?? visualTokens.data.series
        guard !colors.isEmpty else { return visualTokens.accent.primary.color }
        return colors[stableColorSlot(model, count: colors.count)].color
    }

    private func stableColorSlot(_ value: String, count: Int) -> Int {
        guard count > 0 else { return 0 }
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return Int(hash % UInt64(count))
    }

    private func shortModelName(_ model: String) -> String {
        model.replacingOccurrences(of: "gpt-", with: "")
    }

    private func formatPercentage(_ ratio: Double) -> String {
        let clamped = min(max(ratio, 0), 1)
        if clamped > 0 && clamped < 0.005 {
            return "<1%"
        }
        return "\(Int((clamped * 100).rounded()))%"
    }

    private func formatCompactTokens(_ value: Double) -> String {
        let safe = max(value, 0)
        if safe >= 1_000_000 {
            return String(format: "%.1fM", safe / 1_000_000)
        }
        if safe >= 10_000 {
            return String(format: "%.0fK", safe / 1_000)
        }
        if safe >= 1_000 {
            return String(format: "%.1fK", safe / 1_000)
        }
        if safe > 0 && safe < 1 {
            return String(format: "%.1f", safe)
        }
        return String(format: "%.0f", safe)
    }

    private func formatThroughput(_ value: Double) -> String {
        value < 10 ? String(format: "%.1f", value) : String(format: "%.0f", value)
    }

    private func formatCallAverage(_ value: Double) -> String {
        value < 10 ? String(format: "%.1f", value) : String(format: "%.0f", value)
    }

    private func formatEstimatedCost(_ costUSD: Double, usesReferencePricing: Bool) -> String {
        let base: String
        if costUSD <= 0 {
            base = "$0"
        } else if costUSD < 0.005 {
            base = "≈ <$0.01"
        } else if costUSD >= 1_000 {
            base = String(format: "≈ $%.0f", costUSD)
        } else {
            base = String(format: "≈ $%.2f", costUSD)
        }
        guard usesReferencePricing && costUSD > 0 else { return base }
        return language.text("\(base) · 参考价", "\(base) · ref")
    }
}
