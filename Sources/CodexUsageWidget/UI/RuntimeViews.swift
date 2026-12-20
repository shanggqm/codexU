import AppKit
import ImageIO
import SwiftUI

enum RuntimeTierChipStyle {
    case titlebar
    case ringCard
    case settingsPreview

    var height: CGFloat {
        switch self {
        case .titlebar: return 24
        case .ringCard: return 18
        case .settingsPreview: return 22
        }
    }

    var iconSize: CGFloat {
        switch self {
        case .titlebar: return 15
        case .ringCard: return 10.5
        case .settingsPreview: return 13
        }
    }

    var nameFontSize: CGFloat {
        switch self {
        case .titlebar: return 11
        case .ringCard: return 8.5
        case .settingsPreview: return 10.5
        }
    }

    var tierFontSize: CGFloat {
        switch self {
        case .titlebar: return 9
        case .ringCard: return 7.6
        case .settingsPreview: return 8.5
        }
    }

    var glyphSize: CGFloat {
        switch self {
        case .titlebar: return 7.5
        case .ringCard: return 6.2
        case .settingsPreview: return 7
        }
    }

    var contentSpacing: CGFloat {
        switch self {
        case .titlebar: return 5
        case .ringCard: return 3.5
        case .settingsPreview: return 4.5
        }
    }

    var leadingPadding: CGFloat {
        switch self {
        case .titlebar: return 6
        case .ringCard: return 4.5
        case .settingsPreview: return 5.5
        }
    }

    var trailingPadding: CGFloat {
        switch self {
        case .titlebar: return 8.5
        case .ringCard: return 6
        case .settingsPreview: return 7.5
        }
    }

    func cornerRadius(for level: RuntimeTierVisualLevel) -> CGFloat {
        let isSquared = level.usesOrgFrame || level.usesDashedFrame
        switch self {
        case .titlebar:
            return isSquared ? 6.5 : 8
        case .ringCard:
            return isSquared ? 5 : 6.5
        case .settingsPreview:
            return isSquared ? 5.5 : 7
        }
    }
}

private struct TierSparkleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let cy = rect.midY
        let rx = rect.width * 0.5
        let ry = rect.height * 0.5
        let innerX = rx * 0.30
        let innerY = ry * 0.30

        var path = Path()
        path.move(to: CGPoint(x: cx, y: cy - ry))
        path.addLine(to: CGPoint(x: cx + innerX, y: cy - innerY))
        path.addLine(to: CGPoint(x: cx + rx, y: cy))
        path.addLine(to: CGPoint(x: cx + innerX, y: cy + innerY))
        path.addLine(to: CGPoint(x: cx, y: cy + ry))
        path.addLine(to: CGPoint(x: cx - innerX, y: cy + innerY))
        path.addLine(to: CGPoint(x: cx - rx, y: cy))
        path.addLine(to: CGPoint(x: cx - innerX, y: cy - innerY))
        path.closeSubpath()
        return path
    }
}

struct RuntimeTierOpticalArtwork: View {
    let level: RuntimeTierVisualLevel
    let palette: RuntimeTierGhostPalette

    var body: some View {
        if level == .free || level == .unclassified {
            EmptyView()
        } else {
            Canvas { context, size in
                let w = size.width
                let h = size.height
                guard w > 12, h > 6 else { return }

                switch level {
                case .flagship:
                    var beam1 = Path()
                    beam1.move(to: CGPoint(x: w * 0.62, y: -h * 0.2))
                    beam1.addLine(to: CGPoint(x: w * 0.86, y: h * 1.2))
                    beam1.addLine(to: CGPoint(x: w * 0.98, y: h * 1.2))
                    beam1.addLine(to: CGPoint(x: w * 0.74, y: -h * 0.2))
                    beam1.closeSubpath()
                    context.fill(beam1, with: .color(palette.artworkPrimary.opacity(0.70)))

                    var beam2 = Path()
                    beam2.move(to: CGPoint(x: w * 0.80, y: -h * 0.2))
                    beam2.addLine(to: CGPoint(x: w * 1.00, y: h * 0.92))
                    beam2.addLine(to: CGPoint(x: w * 1.07, y: h * 0.92))
                    beam2.addLine(to: CGPoint(x: w * 0.87, y: -h * 0.2))
                    beam2.closeSubpath()
                    context.fill(beam2, with: .color(palette.artworkPrimary.opacity(0.45)))

                    var arc1 = Path()
                    arc1.move(to: CGPoint(x: w * 0.64, y: h * 1.05))
                    arc1.addQuadCurve(
                        to: CGPoint(x: w * 1.02, y: h * 0.14),
                        control: CGPoint(x: w * 0.80, y: h * 0.40)
                    )
                    context.stroke(arc1, with: .color(palette.artworkSecondary.opacity(0.68)), lineWidth: 0.9)

                    var arc2 = Path()
                    arc2.move(to: CGPoint(x: w * 0.74, y: h * 1.05))
                    arc2.addQuadCurve(
                        to: CGPoint(x: w * 1.02, y: h * 0.40),
                        control: CGPoint(x: w * 0.88, y: h * 0.56)
                    )
                    context.stroke(arc2, with: .color(palette.artworkSecondary.opacity(0.44)), lineWidth: 0.65)

                    let starSize = min(h * 0.34, 8.5)
                    let starRect = CGRect(
                        x: w - starSize - max(5, w * 0.05),
                        y: max(2.2, h * 0.14),
                        width: starSize,
                        height: starSize
                    )
                    context.fill(TierSparkleShape().path(in: starRect), with: .color(palette.artworkSecondary))

                    let dotRect = CGRect(x: w * 0.82, y: h * 0.66, width: 1.9, height: 1.9)
                    context.fill(Path(ellipseIn: dotRect), with: .color(palette.artworkSecondary.opacity(0.65)))

                case .high:
                    var waveFill = Path()
                    waveFill.move(to: CGPoint(x: w * 0.52, y: h * 1.05))
                    waveFill.addCurve(
                        to: CGPoint(x: w * 1.02, y: h * 0.10),
                        control1: CGPoint(x: w * 0.68, y: h * 0.45),
                        control2: CGPoint(x: w * 0.83, y: h * 0.80)
                    )
                    waveFill.addLine(to: CGPoint(x: w * 1.02, y: h * 1.05))
                    waveFill.closeSubpath()
                    context.fill(waveFill, with: .color(palette.artworkPrimary.opacity(0.62)))

                    var wave1 = Path()
                    wave1.move(to: CGPoint(x: w * 0.46, y: h * 0.90))
                    wave1.addCurve(
                        to: CGPoint(x: w * 1.02, y: h * 0.05),
                        control1: CGPoint(x: w * 0.65, y: h * 0.25),
                        control2: CGPoint(x: w * 0.81, y: h * 0.70)
                    )
                    context.stroke(wave1, with: .color(palette.artworkSecondary.opacity(0.85)), lineWidth: 1.0)

                    var wave2 = Path()
                    wave2.move(to: CGPoint(x: w * 0.58, y: h * 1.04))
                    wave2.addCurve(
                        to: CGPoint(x: w * 1.02, y: h * 0.36),
                        control1: CGPoint(x: w * 0.74, y: h * 0.55),
                        control2: CGPoint(x: w * 0.88, y: h * 0.84)
                    )
                    context.stroke(wave2, with: .color(palette.artworkSecondary.opacity(0.55)), lineWidth: 0.75)

                case .standard:
                    var prism = Path()
                    prism.move(to: CGPoint(x: w * 0.66, y: 0))
                    prism.addLine(to: CGPoint(x: w * 0.90, y: 0))
                    prism.addLine(to: CGPoint(x: w * 0.77, y: h))
                    prism.addLine(to: CGPoint(x: w * 0.53, y: h))
                    prism.closeSubpath()
                    context.fill(prism, with: .color(palette.artworkPrimary.opacity(0.78)))

                    var edge1 = Path()
                    edge1.move(to: CGPoint(x: w * 0.66, y: 0))
                    edge1.addLine(to: CGPoint(x: w * 0.53, y: h))
                    context.stroke(edge1, with: .color(palette.artworkSecondary.opacity(0.85)), lineWidth: 0.85)

                    var edge2 = Path()
                    edge2.move(to: CGPoint(x: w * 0.90, y: 0))
                    edge2.addLine(to: CGPoint(x: w * 0.77, y: h))
                    context.stroke(edge2, with: .color(palette.artworkSecondary.opacity(0.50)), lineWidth: 0.65)

                case .organization, .enterprise:
                    let step: CGFloat = max(8, h * 0.36)
                    let startX = w * 0.62
                    var grid = Path()
                    var x = startX
                    while x < w {
                        grid.move(to: CGPoint(x: x, y: 0))
                        grid.addLine(to: CGPoint(x: x, y: h))
                        x += step
                    }
                    var y = step * 0.75
                    while y < h {
                        grid.move(to: CGPoint(x: startX - step * 0.5, y: y))
                        grid.addLine(to: CGPoint(x: w, y: y))
                        y += step
                    }
                    context.stroke(grid, with: .color(palette.artworkPrimary), lineWidth: 0.6)

                    let cell1 = CGRect(x: startX + step, y: step * 0.75, width: step, height: step)
                    context.fill(Path(cell1), with: .color(palette.artworkSecondary))
                    let cell2 = CGRect(x: startX + step * 2, y: step * 1.75, width: step, height: step)
                    context.fill(Path(cell2), with: .color(palette.artworkSecondary.opacity(0.70)))

                case .metered:
                    let step: CGFloat = max(5.5, h * 0.24)
                    let startX = w * 0.60
                    let span = max(1, w - startX)
                    var x = startX
                    while x < w - 3 {
                        let ratio = min(1, max(0.15, (x - startX) / span))
                        var y = step * 0.85
                        while y < h - 2.5 {
                            let dot = CGRect(x: x, y: y, width: 1.5, height: 1.5)
                            context.fill(
                                Path(ellipseIn: dot),
                                with: .color(palette.artworkPrimary.opacity(Double(ratio)))
                            )
                            y += step
                        }
                        x += step
                    }

                case .free, .unclassified:
                    break
                }
            }
            .allowsHitTesting(false)
        }
    }
}

private struct FlagshipGoldSheenOverlay: View {
    @Environment(\.colorScheme) private var colorScheme
    let initialDelaySeconds: Double
    let intervalSeconds: Double
    let sweepDurationSeconds: Double
    let hoverTriggerToken: Int
    let periodicEnabled: Bool

    @State private var sweepProgress: CGFloat = 0
    @State private var isSweeping = false
    @State private var resetTask: Task<Void, Never>? = nil

    private var ribbonStops: [Gradient.Stop] {
        let colors = FixedVisualPalette.flagshipSheenColors(colorScheme)
        if colorScheme == .dark {
            return [
                .init(color: .clear, location: 0.0),
                .init(color: colors.gold.opacity(0.14), location: 0.24),
                .init(color: colors.ivory.opacity(0.46), location: 0.48),
                .init(color: colors.ivory.opacity(0.50), location: 0.54),
                .init(color: colors.gold.opacity(0.14), location: 0.78),
                .init(color: .clear, location: 1.0)
            ]
        }
        return [
            .init(color: .clear, location: 0.0),
            .init(color: colors.gold.opacity(0.18), location: 0.24),
            .init(color: colors.ivory.opacity(0.76), location: 0.50),
            .init(color: colors.gold.opacity(0.18), location: 0.76),
            .init(color: .clear, location: 1.0)
        ]
    }

    private var companionLineColor: Color {
        FixedVisualPalette.flagshipSheenColors(colorScheme).companionLine
    }

    var body: some View {
        GeometryReader { proxy in
            let w = max(proxy.size.width, 1)
            let h = max(proxy.size.height, 1)
            let bandWidth = max(28, w * 0.42)
            let travelStart = -bandWidth * 1.15
            let travelEnd = w + bandWidth * 1.15
            let currentX = travelStart + (travelEnd - travelStart) * sweepProgress

            HStack(spacing: 3.5) {
                Rectangle()
                    .fill(LinearGradient(stops: ribbonStops, startPoint: .leading, endPoint: .trailing))
                    .frame(width: bandWidth, height: h * 2.4)
                Rectangle()
                    .fill(companionLineColor)
                    .frame(width: 1.4, height: h * 2.4)
                    .blur(radius: 0.4)
            }
            .rotationEffect(.degrees(22))
            .offset(x: currentX, y: -h * 0.7)
            .blendMode(colorScheme == .dark ? .plusLighter : .normal)
            .opacity(isSweeping ? 1 : 0)
        }
        .allowsHitTesting(false)
        .task(id: periodicEnabled) {
            guard periodicEnabled else { return }
            let delayNs = UInt64(max(0.2, initialDelaySeconds) * 1_000_000_000)
            let intervalNs = UInt64(max(2.0, intervalSeconds) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: delayNs)
            while !Task.isCancelled {
                triggerSweep()
                try? await Task.sleep(nanoseconds: intervalNs)
            }
        }
        .onAppear {
            if !periodicEnabled {
                triggerSweep()
            }
        }
        .onChange(of: hoverTriggerToken) { _ in
            triggerSweep()
        }
        .onDisappear {
            resetTask?.cancel()
            resetTask = nil
        }
    }

    @MainActor
    private func triggerSweep() {
        guard !isSweeping else { return }
        resetTask?.cancel()
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            sweepProgress = 0
            isSweeping = true
        }
        withAnimation(.timingCurve(0.25, 0.08, 0.22, 1.0, duration: sweepDurationSeconds)) {
            sweepProgress = 1
        }
        let clearAfter = sweepDurationSeconds + 0.08
        resetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(clearAfter * 1_000_000_000))
            guard !Task.isCancelled else { return }
            var resetInstant = Transaction()
            resetInstant.disablesAnimations = true
            withTransaction(resetInstant) {
                isSweeping = false
                sweepProgress = 0
            }
        }
    }
}

struct RuntimeTierUnifiedChip: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let viewScope: RuntimeViewScope
    let tier: ResolvedRuntimeMembershipTier?
    let isSelected: Bool
    let style: RuntimeTierChipStyle
    let language: WidgetLanguage
    var isHovered: Bool = false
    var visualEnergyMode: VisualEnergyMode = .suspended
    var particleAnimationMode: ParticleAnimationMode = .standard
    @State private var hoverSheenToken = 0

    private var effectiveLevel: RuntimeTierVisualLevel {
        tier?.visualLevel ?? .unclassified
    }

    private var allowsPeriodicSheen: Bool {
        shouldMountSheen && particleAnimationMode == .standard
    }

    private var shouldMountSheen: Bool {
        guard isSelected,
              effectiveLevel == .flagship,
              style == .titlebar,
              !reduceMotion,
              visualEnergyMode == .normal else {
            return false
        }
        switch particleAnimationMode {
        case .standard:
            return true
        case .powerSaving:
            return isHovered
        }
    }

    private var palette: RuntimeTierGhostPalette {
        FixedVisualPalette.runtimeTierGhostPalette(
            for: effectiveLevel,
            colorScheme: colorScheme,
            selected: isSelected,
            increasedContrast: colorSchemeContrast == .increased
        )
    }

    private var cornerRadius: CGFloat {
        style.cornerRadius(for: effectiveLevel)
    }

    private var borderLineWidth: CGFloat {
        if isSelected { return 1.2 }
        if colorSchemeContrast == .increased { return 1.0 }
        return effectiveLevel == .unclassified ? 0.8 : 0.9
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        HStack(spacing: style.contentSpacing) {
            RuntimeViewLogoView(scope: viewScope, size: style.iconSize)

            Text(viewScope.localizedDisplayName(language))
                .font(.system(size: style.nameFontSize, weight: .semibold))
                .foregroundStyle(palette.nameColor)
                .lineLimit(1)
                .minimumScaleFactor(0.84)

            if let tier, tier.hasVisibleBadge, let shortLabel = tier.shortLabel {
                Text("·")
                    .font(.system(size: style.nameFontSize, weight: .medium))
                    .foregroundStyle(palette.accentColor.opacity(0.46))
                    .padding(.horizontal, -2)

                HStack(spacing: 2) {
                    if effectiveLevel == .flagship {
                        TierSparkleShape()
                            .fill(palette.accentColor)
                            .frame(width: style.glyphSize, height: style.glyphSize)
                    } else if effectiveLevel.usesOrgFrame {
                        Image(systemName: "building.2.fill")
                            .font(.system(size: style.glyphSize, weight: .semibold))
                            .foregroundStyle(palette.accentColor.opacity(0.88))
                    }

                    Text(shortLabel)
                        .font(.system(
                            size: style.tierFontSize,
                            weight: .bold,
                            design: effectiveLevel.usesMonospaceBadge ? .monospaced : .rounded
                        ))
                        .foregroundStyle(palette.accentColor)
                        .lineLimit(1)
                }
            }
        }
        .padding(.leading, style.leadingPadding)
        .padding(.trailing, style.trailingPadding)
        .frame(height: style.height)
        .background {
            ZStack {
                LinearGradient(
                    colors: palette.backgroundColors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .opacity(isHovered && !isSelected ? 1.18 : 1.0)

                RuntimeTierOpticalArtwork(level: effectiveLevel, palette: palette)

                if shouldMountSheen {
                    FlagshipGoldSheenOverlay(
                        initialDelaySeconds: 2.2,
                        intervalSeconds: 16.0,
                        sweepDurationSeconds: 1.35,
                        hoverTriggerToken: hoverSheenToken,
                        periodicEnabled: allowsPeriodicSheen
                    )
                }

                if isSelected {
                    shape
                        .strokeBorder(
                            LinearGradient(
                                colors: [palette.topHighlight, Color.clear],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.75
                        )
                        .padding(0.6)
                }
            }
        }
        .clipShape(shape)
        .overlay(borderOverlay(shape: shape))
        .shadow(
            color: isSelected ? palette.glowColor : Color.clear,
            radius: isSelected ? 5 : 0,
            x: 0,
            y: isSelected ? 1.5 : 0
        )
        .contentShape(shape)
        .onChange(of: isHovered) { hovering in
            if hovering, shouldMountSheen {
                hoverSheenToken &+= 1
            }
        }
    }

    @ViewBuilder
    private func borderOverlay(shape: RoundedRectangle) -> some View {
        let strokeColor = isHovered && !isSelected
            ? palette.borderColor.opacity(1.25)
            : palette.borderColor
        if effectiveLevel.usesDashedFrame {
            shape.strokeBorder(
                strokeColor,
                style: StrokeStyle(
                    lineWidth: borderLineWidth,
                    lineCap: .round,
                    dash: [3.4, 2.2]
                )
            )
        } else {
            shape.strokeBorder(strokeColor, lineWidth: borderLineWidth)
        }
    }
}

struct RuntimeSelector: View {
    @Environment(\.colorScheme) private var colorScheme
    let selected: RuntimeViewScope
    let scopes: [RuntimeViewScope]
    let language: WidgetLanguage
    var visualEnergyMode: VisualEnergyMode = .suspended
    var particleAnimationMode: ParticleAnimationMode = .standard
    var resolvedTier: (RuntimeScope) -> ResolvedRuntimeMembershipTier? = { _ in nil }
    var manualTierOverride: (RuntimeScope) -> RuntimeMembershipTierOption? = { _ in nil }
    var onSelectTierOverride: ((RuntimeScope, RuntimeMembershipTierOption?) -> Void)? = nil
    var onOpenSettings: (() -> Void)? = nil
    let onSelect: (RuntimeViewScope) -> Void
    @State private var hoveredScope: RuntimeViewScope? = nil

    private var hasAllScope: Bool {
        scopes.contains(.all)
    }

    private var concreteViewScopes: [RuntimeViewScope] {
        scopes.filter { !$0.isAll }
    }

    var body: some View {
        HStack(spacing: 5) {
            if hasAllScope {
                selectorButton(for: .all)

                if !concreteViewScopes.isEmpty {
                    Rectangle()
                        .fill(FixedVisualPalette.titlebarDivider(colorScheme))
                        .frame(width: 1, height: 14)
                        .padding(.horizontal, 1)
                }
            }

            ForEach(concreteViewScopes) { scope in
                selectorButton(for: scope)
            }
        }
    }

    @ViewBuilder
    private func selectorButton(for scope: RuntimeViewScope) -> some View {
        let concrete = scope.concreteScope
        let tier = concrete.flatMap(resolvedTier)
        let isSelected = selected == scope

        Button {
            onSelect(scope)
        } label: {
            RuntimeTierUnifiedChip(
                viewScope: scope,
                tier: tier,
                isSelected: isSelected,
                style: .titlebar,
                language: language,
                isHovered: hoveredScope == scope,
                visualEnergyMode: visualEnergyMode,
                particleAnimationMode: particleAnimationMode
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredScope = hovering ? scope : (hoveredScope == scope ? nil : hoveredScope)
        }
        .help(helpText(for: scope, tier: tier))
        .accessibilityLabel(accessibilityLabel(for: scope, tier: tier))
        .accessibilityValue(isSelected ? language.text("已选中", "Selected") : "")
        .contextMenu {
            if let concrete, let onSelectTierOverride {
                let currentOverride = manualTierOverride(concrete)
                Button {
                    onSelectTierOverride(concrete, nil)
                } label: {
                    if currentOverride == nil {
                        Label(language.text("自动检测", "Auto-detect"), systemImage: "checkmark")
                    } else {
                        Text(language.text("自动检测", "Auto-detect"))
                    }
                }

                Divider()

                ForEach(RuntimeMembershipTierOption.options(for: concrete)) { option in
                    Button {
                        onSelectTierOverride(concrete, option)
                    } label: {
                        if currentOverride == option {
                            Label(option.displayName(language), systemImage: "checkmark")
                        } else {
                            Text(option.displayName(language))
                        }
                    }
                }

                if let onOpenSettings {
                    Divider()
                    Button(language.text("打开设置…", "Open Settings…")) {
                        onOpenSettings()
                    }
                }
            }
        }
    }

    private func helpText(for scope: RuntimeViewScope, tier: ResolvedRuntimeMembershipTier?) -> String {
        if let tier {
            return tier.tooltipText(language: language)
        }
        return scope.localizedDisplayName(language)
    }

    private func accessibilityLabel(for scope: RuntimeViewScope, tier: ResolvedRuntimeMembershipTier?) -> String {
        let base = scope.localizedDisplayName(language)
        guard let tier, tier.hasVisibleBadge else { return base }
        return "\(base)，\(tier.fullName)"
    }
}

struct RuntimeStatusMenuView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: UsageStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var updateStore: AppUpdateStore
    @ObservedObject var readerStore: CodexReaderStore
    let openViewScope: (RuntimeViewScope) -> Void
    let openCurrent: () -> Void
    let openAttention: (TaskAttentionItem) -> Void
    let openSettings: () -> Void
    let openReaderGallery: () -> Void
    let launchOrActivateReaderClient: (CodexReaderClient) -> Void
    let quit: () -> Void

    private var language: WidgetLanguage { settings.language }
    private var displayedScopes: [RuntimeScope] { settings.visibleRuntimeScopes }
    private var showsAllSummaryStrip: Bool { displayedScopes.count >= 2 }
    private var showsCodexLauncherStrip: Bool {
        displayedScopes.contains(.codex) || displayedScopes.contains(.antigravity)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            VStack(spacing: 9) {
                if showsAllSummaryStrip {
                    AllRuntimePopoverStrip(
                        summary: store.aggregateQuotaSummary,
                        todayTokens: store.optionalTotalTodayTokens(for: displayedScopes),
                        isSelected: store.selectedViewScope == .all,
                        language: language
                    ) {
                        openViewScope(.all)
                    }
                }
                ForEach(displayedScopes) { scope in
                    RuntimeSummaryCard(
                        summary: summary(for: scope),
                        isSelected: store.selectedViewScope == RuntimeViewScope(scope),
                        language: language,
                        quotaStatus: store.homeStatus(scope: scope, kind: .quota)
                    ) {
                        openViewScope(RuntimeViewScope(scope))
                    }
                }
            }
            if showsCodexLauncherStrip {
                CodexMenuBarQuickStrip(
                    readerStore: readerStore,
                    settings: settings,
                    onLaunchClient: launchOrActivateReaderClient,
                    onOpenGallery: openReaderGallery
                )
            }
            if let attentionItem {
                attentionRow(attentionItem)
            }
            footer
        }
        .padding(14)
        .frame(
            width: 380,
            height: runtimeStatusPopoverHeight(
                for: displayedScopes.count,
                hasAttention: attentionItem != nil,
                showsCodexLauncherStrip: showsCodexLauncherStrip,
                showsAllSummaryStrip: showsAllSummaryStrip
            ),
            alignment: .top
        )
        .appVisualEnvironment(
            catalog: settings.paletteCatalog,
            paletteID: settings.paletteID,
            appearance: PaletteAppearance(colorScheme)
        )
        .readableForegroundHierarchy(colorScheme)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .scaledToFit()
                .frame(width: 24, height: 24)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("codexU")
                    .font(.system(size: 14, weight: .semibold))
                Text(store.homeStatusText(kind: .quota, language: language))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                store.refresh()
            } label: {
                Image(systemName: store.isRefreshing ? "hourglass" : "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(store.isRefreshing)
            .help(language.text("刷新", "Refresh"))
        }
    }

    private var attentionItem: TaskAttentionItem? {
        store.highestPriorityAttention(for: displayedScopes, updateResult: updateStore.result)
    }

    private func attentionRow(_ item: TaskAttentionItem) -> some View {
        Button {
            if item.kind == .update {
                updateStore.openPreferredUpdateURL()
            } else {
                openAttention(item)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: attentionIcon(item.kind))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(attentionColor(item.kind))
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(attentionTitle(item.kind))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(attentionDetail(item))
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: item.kind == .update ? "arrow.up.right" : "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(FixedVisualPalette.controlFill(colorScheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.8)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func attentionTitle(_ kind: TaskAttentionKind) -> String {
        switch kind {
        case .userInput:
            return language.text("等待回答", "Input needed")
        case .failure:
            return language.text("任务失败", "Task failed")
        case .inferenceDegradation:
            return language.text("疑似降智偏高", "High drift risk")
        case .dataIssue:
            return language.text("数据读取异常", "Data unavailable")
        case .update:
            return language.text("发现新版本", "Update available")
        }
    }

    private func attentionDetail(_ item: TaskAttentionItem) -> String {
        let runtime = item.runtimeScope?.displayName
        let wait = item.since.map(attentionWaitText)
        return [runtime, item.title, wait]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private func attentionWaitText(_ date: Date) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        if seconds < 60 { return language.text("刚刚", "now") }
        let minutes = seconds / 60
        if minutes < 60 { return language.text("等待 \(minutes) 分钟", "waiting \(minutes)m") }
        let hours = minutes / 60
        return language.text("等待 \(hours) 小时", "waiting \(hours)h")
    }

    private func attentionIcon(_ kind: TaskAttentionKind) -> String {
        switch kind {
        case .userInput:
            return "questionmark.bubble.fill"
        case .failure:
            return "exclamationmark.triangle.fill"
        case .inferenceDegradation:
            return "waveform.path.ecg"
        case .dataIssue:
            return "externaldrive.badge.exclamationmark"
        case .update:
            return "arrow.down.circle.fill"
        }
    }

    private func attentionColor(_ kind: TaskAttentionKind) -> Color {
        switch kind {
        case .failure, .inferenceDegradation:
            return FixedVisualPalette.statusDanger
        case .userInput, .dataIssue:
            return FixedVisualPalette.statusWarning
        case .update:
            return FixedVisualPalette.statusInfo
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            menuCommandButton(
                title: language.text("打开主界面", "Open"),
                systemName: "rectangle.on.rectangle",
                action: openCurrent
            )
            menuCommandButton(
                title: language.text("设置", "Settings"),
                systemName: "gearshape",
                action: openSettings
            )
            menuCommandButton(
                title: language.text("退出", "Quit"),
                systemName: "power",
                action: quit
            )
        }
    }

    private func menuCommandButton(title: String, systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(FixedVisualPalette.controlFill(colorScheme))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.8)
                        )
                )
        }
        .buttonStyle(.plain)
    }

    private func summary(for scope: RuntimeScope) -> RuntimeMenuSummary {
        store.runtimeSnapshot(for: scope)?.summary ?? RuntimeMenuSummary(
            scope: scope,
            displayName: scope.displayName,
            status: .unavailable,
            fiveHourRemainingPercent: nil,
            fiveHourResetsAt: nil,
            sevenDayRemainingPercent: nil,
            sevenDayResetsAt: nil,
            monthlyRemainingPercent: nil,
            monthlyResetsAt: nil,
            todayTokens: nil,
            sourceLabel: language.text("等待本机统计", "Waiting for local records")
        )
    }
}

struct RuntimeSummaryCard: View {
    @Environment(\.visualTokens) private var visualTokens
    @Environment(\.colorScheme) private var colorScheme
    let summary: RuntimeMenuSummary
    let isSelected: Bool
    let language: WidgetLanguage
    var quotaStatus: HomeLoadStatus? = nil
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .center, spacing: 8) {
                    RuntimeLogoView(scope: summary.scope, size: 24)
                    Text(summary.displayName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(quotaStatus?.label(language, kind: .quota) ?? summary.status.localized(language))
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            Capsule(style: .continuous)
                                .fill(statusTint.opacity(0.16))
                        )
                        .foregroundStyle(statusTint)
                }

                HStack(spacing: 10) {
                    if quotaItems.isEmpty {
                        quotaUnavailableColumn
                    } else {
                        ForEach(quotaItems) { item in
                            quotaColumn(item, width: quotaColumnWidth)
                        }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(language.text("今日 token", "Today"))
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(TokenFormatter.format(summary.todayTokens))
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .monospacedDigit()
                    }
                    .frame(width: 82, alignment: .leading)
                }

                Text(localizedSourceLabel)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, minHeight: 118, maxHeight: 118, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? selectedFill : FixedVisualPalette.cardFill(colorScheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(isSelected ? selectedStroke : FixedVisualPalette.cardStroke(colorScheme), lineWidth: 0.9)
                    )
            )
        }
        .buttonStyle(.plain)
        .help(cardHelpText)
    }

    private var cardHelpText: String {
        let base = language.text("打开 \(summary.displayName)", "Open \(summary.displayName)")
        if let secondary = summary.secondaryQuotaSummary, !secondary.isEmpty {
            return "\(base) · \(secondary)"
        }
        return base
    }

    private var quotaItems: [RuntimeQuotaSummaryItem] {
        var items: [RuntimeQuotaSummaryItem] = []
        if let value = summary.fiveHourRemainingPercent {
            items.append(RuntimeQuotaSummaryItem(
                id: "five-hour",
                title: language.text("5小时剩余", "5h left"),
                value: value,
                resetsAt: summary.fiveHourResetsAt
            ))
        }
        if let value = summary.sevenDayRemainingPercent {
            items.append(RuntimeQuotaSummaryItem(
                id: "seven-day",
                title: language.text("7日剩余", "7d left"),
                value: value,
                resetsAt: summary.sevenDayResetsAt
            ))
        }
        if let value = summary.monthlyRemainingPercent {
            items.append(RuntimeQuotaSummaryItem(
                id: "monthly",
                title: language.text("月剩余", "mo left"),
                value: value,
                resetsAt: summary.monthlyResetsAt
            ))
        }
        return items
    }

    private var quotaColumnWidth: CGFloat {
        quotaItems.count == 1 ? 182 : 86
    }

    private func quotaColumn(_ item: RuntimeQuotaSummaryItem, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.title)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
            Text(runtimeFormatPercent(item.value))
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .monospacedDigit()
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(FixedVisualPalette.surfaceTrack)
                    Capsule(style: .continuous)
                        .fill(statusTint.opacity(0.72))
                        .frame(width: proxy.size.width * CGFloat(max(0, min(100, item.value)) / 100))
                }
            }
            .frame(height: 4)
            Text(item.resetsAt.map { runtimeTimeOnly($0) } ?? "--")
                .font(.system(size: 8, weight: .medium))
                .foregroundStyle(.tertiary)
        }
        .frame(width: width, alignment: .leading)
    }

    private var quotaUnavailableColumn: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(language.text("额度", "Quota"))
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
            HStack(spacing: 5) {
                Image(systemName: quotaUnavailableSystemName)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(statusTint)
                Text(quotaUnavailableTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
            Text(quotaUnavailableDetail)
                .font(.system(size: 8, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
        .frame(width: 182, alignment: .leading)
    }

    private var quotaUnavailableTitle: String {
        if let quotaStatus, quotaStatus.isWaiting { return quotaStatus.label(language, kind: .quota) }
        switch summary.status {
        case .available:
            return language.text("当前无额度限制", "No active quota limits")
        case .localOnly:
            return language.text("暂无额度数据", "No quota data")
        case .snapshotNeeded:
            return language.text("需要额度快照", "Quota snapshot needed")
        case .stale:
            return language.text("额度快照已过期", "Quota snapshot is stale")
        case .unavailable:
            return language.text("额度暂不可用", "Quota unavailable")
        }
    }

    private var quotaUnavailableDetail: String {
        if let quotaStatus, quotaStatus.isWaiting { return language.text("额度单独更新", "Quota updates independently") }
        switch summary.status {
        case .available:
            return language.text("服务端未返回活动额度窗口", "No active quota window was returned")
        case .localOnly:
            return language.text("当前仅显示本机统计", "Showing local records only")
        case .snapshotNeeded:
            return language.text("打开 Runtime 后刷新", "Open the runtime, then refresh")
        case .stale:
            return language.text("打开 Runtime 获取最新快照", "Open the runtime for a fresh snapshot")
        case .unavailable:
            return language.text("可点击刷新重试", "Refresh to retry")
        }
    }

    private var quotaUnavailableSystemName: String {
        switch summary.status {
        case .available:
            return "checkmark.circle"
        case .snapshotNeeded:
            return "waveform.path.ecg"
        case .stale:
            return "clock.badge.exclamationmark"
        case .localOnly:
            return "info.circle"
        case .unavailable:
            return "exclamationmark.triangle.fill"
        }
    }

    private var statusTint: Color {
        switch summary.status {
        case .available:
            return FixedVisualPalette.statusSuccess
        case .localOnly, .snapshotNeeded:
            return FixedVisualPalette.statusWarning
        case .stale:
            return FixedVisualPalette.statusInfo
        case .unavailable:
            return FixedVisualPalette.statusDanger
        }
    }

    private var selectedFill: Color {
        visualTokens.selection.fill.color
    }

    private var selectedStroke: Color {
        visualTokens.selection.stroke.color
    }

    private var localizedSourceLabel: String {
        let hasQuota = summary.fiveHourRemainingPercent != nil
            || summary.sevenDayRemainingPercent != nil
            || summary.monthlyRemainingPercent != nil
        if language.isChinese {
            switch summary.scope {
            case .codex:
                if hasQuota { return "官方额度 + 本机统计" }
                return summary.status == .available
                    ? "官方额度：当前无限制 · 本机统计"
                    : "本机统计；额度暂不可用"
            case .claudeCode:
                if hasQuota {
                    return summary.status == .stale ? "过期快照 + 本机统计" : "active snapshot + 本机统计"
                }
                return "本机统计；额度需 active snapshot"
            case .antigravity:
                if hasQuota {
                    return summary.status == .stale ? "过期额度 + 本机统计" : "官方额度 + 本机统计"
                }
                return summary.status == .available
                    ? "当前套餐无独立 5h/7d 桶 · 本机统计"
                    : "本机统计；额度需 agy CLI"
            }
        }
        switch summary.scope {
        case .codex:
            if hasQuota { return "Official quota + local records" }
            return summary.status == .available
                ? "Official quota: no active limits · local records"
                : "Local records; quota unavailable"
        case .claudeCode:
            if hasQuota {
                return summary.status == .stale ? "Stale snapshot + local records" : "Active snapshot + local records"
            }
            return "Local records; quota needs active snapshot"
        case .antigravity:
            if hasQuota {
                return summary.status == .stale ? "Stale quota + local records" : "Official quota + local records"
            }
            return summary.status == .available
                ? "No separate 5h/7d quota buckets · local records"
                : "Local records; quota requires agy CLI"
        }
    }
}

private struct RuntimeQuotaSummaryItem: Identifiable {
    let id: String
    let title: String
    let value: Double
    let resetsAt: Date?
}

struct AllRuntimePopoverStrip: View {
    @Environment(\.visualTokens) private var visualTokens
    @Environment(\.colorScheme) private var colorScheme
    let summary: AggregateQuotaSummary
    let todayTokens: Int64?
    let isSelected: Bool
    let language: WidgetLanguage
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                RuntimeViewLogoView(scope: .all, size: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(language.text("全部汇总", "All Runtimes"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(language.text("今日总 token", "Today total"))
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(TokenFormatter.format(todayTokens))
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 56, maxHeight: 56, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? visualTokens.selection.fill.color : FixedVisualPalette.cardFill(colorScheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                isSelected ? visualTokens.selection.stroke.color : FixedVisualPalette.cardStroke(colorScheme),
                                lineWidth: 0.9
                            )
                    )
            )
        }
        .buttonStyle(.plain)
        .help(language.text("打开全部汇总视图", "Open all-runtimes summary"))
    }

    private var subtitle: String {
        let livePart = language.text(
            "\(summary.availableQuotaCount)/\(summary.totalRuntimeCount) 额度可用",
            "\(summary.availableQuotaCount)/\(summary.totalRuntimeCount) quotas live"
        )
        if let bottleneck = summary.bottleneck {
            let pct = formatQuotaCompactPercent(bottleneck.remainingPercent)
            return language.text("\(livePart) · 最低剩余 \(pct)", "\(livePart) · lowest \(pct)")
        }
        if summary.allAuthoritativelyUnlimited {
            return language.text("\(livePart) · 无限制", "\(livePart) · unlimited")
        }
        return livePart
    }
}

struct RuntimeViewLogoView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.visualTokens) private var visualTokens
    let scope: RuntimeViewScope
    let size: CGFloat

    var body: some View {
        if let concrete = scope.concreteScope {
            RuntimeLogoView(scope: concrete, size: size)
        } else {
            Image(systemName: "square.grid.2x2.fill")
                .font(.system(size: max(8, size * 0.54), weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: size, height: size)
                .background(
                    LinearGradient(
                        colors: [visualTokens.accent.primary.color, visualTokens.accent.secondary.color],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: max(4, size * 0.22), style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: max(4, size * 0.22), style: .continuous)
                        .strokeBorder(FixedVisualPalette.cardStroke(colorScheme), lineWidth: 0.7)
                )
                .accessibilityHidden(true)
        }
    }
}

struct RuntimeLogoView: View {
    @Environment(\.colorScheme) private var colorScheme
    let scope: RuntimeScope
    let size: CGFloat

    var body: some View {
        Group {
            if let image = RuntimeLogo.image(for: scope) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: fallbackSystemName)
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.18)
                    .foregroundStyle(.secondary)
                    .background(FixedVisualPalette.controlFill(colorScheme))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: max(4, size * 0.22), style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: max(4, size * 0.22), style: .continuous)
                .strokeBorder(FixedVisualPalette.cardStroke(colorScheme), lineWidth: 0.7)
        )
        .accessibilityHidden(true)
    }

    private var fallbackSystemName: String {
        switch scope {
        case .codex:
            return "terminal"
        case .claudeCode:
            return "curlybraces"
        case .antigravity:
            return "sparkle"
        }
    }
}

/// Decodes an image asset directly to a bounded pixel thumbnail so ImageIO never retains
/// full-resolution (640x640 / 1024x1024) RGBA backing stores for small UI icons and badges.
func codexULoadDownsampledImage(from url: URL, maxPixelSize: Int) -> NSImage? {
    let sourceOptions: [CFString: Any] = [
        kCGImageSourceShouldCache: false
    ]
    if maxPixelSize > 0,
       let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) {
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) {
            return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        }
    }
    return NSImage(contentsOf: url)
}

private enum RuntimeLogo {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 8
        return cache
    }()

    static func image(for scope: RuntimeScope) -> NSImage? {
        let name: String
        switch scope {
        case .codex:
            name = "codex-color"
        case .claudeCode:
            name = "claudecode-color"
        case .antigravity:
            name = "antigravity-color"
        }
        let key = name as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let image = codexULoadDownsampledImage(from: url, maxPixelSize: 96) else {
            return nil
        }
        cache.setObject(image, forKey: key)
        return image
    }
}

private func runtimeFormatPercent(_ value: Double?) -> String {
    guard let value else { return "--" }
    if value > 0, value < 1 {
        return "<1%"
    }
    return "\(Int(value.rounded()))%"
}

private func runtimeTimeOnly(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
}
