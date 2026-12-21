import AppKit
import SwiftUI

struct CodexReaderGalleryView: View {
    @ObservedObject var readerStore: CodexReaderStore
    @ObservedObject var settings: AppSettings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.visualTokens) private var visualTokens

    @State private var previewDarkPaper = false
    @State private var didInitializePaperScheme = false
    @State private var peekTheme: CodexReaderTheme?

    private var language: WidgetLanguage { settings.language }
    private var snapshot: CodexReaderSnapshot { readerStore.snapshot }
    private var displayedClients: [CodexReaderClient] {
        CodexReaderClient.allCases
    }

    private let gridColumns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        ZStack {
            LiquidGlassWindowBackdrop(colorScheme: colorScheme)

            VStack(spacing: 0) {
                topBar

                dualClientControlBar
                    .padding(.horizontal, 18)
                    .padding(.bottom, 10)

                if !snapshot.installation.isAvailable {
                    uninstalledView
                } else {
                    sharedSyncBanner
                        .padding(.horizontal, 18)
                        .padding(.bottom, 10)

                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 14) {
                            ForEach(snapshot.themes) { theme in
                                CodexReaderFolioCard(
                                    theme: theme,
                                    coverImage: readerStore.coverImage(for: theme, maxPixelSize: 640),
                                    paperDark: previewDarkPaper,
                                    isActive: isHighlightedTheme(theme),
                                    isReadingModeLive: isAnyReadingModeLive,
                                    language: language,
                                    accentRingColor: visualTokens.selection.focusRing.color,
                                    onSelect: {
                                        handleCardSelection(theme)
                                    },
                                    onPeek: {
                                        peekTheme = theme
                                    }
                                )
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 2)
                        .padding(.bottom, 22)
                    }
                }
            }

            if let peekTheme {
                lightboxOverlay(for: peekTheme)
                    .transition(.opacity)
            }

            if let toast = readerStore.toast {
                VStack {
                    Spacer()
                    toastPill(toast)
                        .padding(.bottom, 14)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .frame(minWidth: 660, minHeight: 480)
        .onAppear {
            if !didInitializePaperScheme {
                previewDarkPaper = (colorScheme == .dark)
                didInitializePaperScheme = true
            }
            readerStore.refresh(forceReloadCatalog: false)
            readerStore.prefetchCovers(maxPixelSize: 640)
            readerStore.promptInstallOrUpgradeIfNeeded()
        }
        .onChange(of: snapshot.checkedAt) { _ in
            readerStore.promptInstallOrUpgradeIfNeeded()
        }
        .onChange(of: snapshot.themes) { _ in
            readerStore.prefetchCovers(maxPixelSize: 640)
        }
        .appVisualEnvironment(
            catalog: settings.paletteCatalog,
            paletteID: settings.paletteID,
            appearance: PaletteAppearance(colorScheme)
        )
        .appTypography(
            sizeLevel: settings.fontSizeLevel,
            weightLevel: settings.fontWeightLevel
        )
        .readableForegroundHierarchy(colorScheme)
    }

    private var isAnyReadingModeLive: Bool {
        snapshot.isAnyReaderRunning
    }

    private var hasAnySupportedNativeClient: Bool {
        CodexReaderClient.allCases.contains { client in
            let clientSnap = snapshot.clientSnapshot(client)
            return clientSnap.isRunningNative && clientSnap.readerSupported
        }
    }

    private func isHighlightedTheme(_ theme: CodexReaderTheme) -> Bool {
        if isAnyReadingModeLive {
            return theme.id == snapshot.activeThemeID
        }
        return theme.id == readerStore.selectedThemeID
    }

    private func handleCardSelection(_ theme: CodexReaderTheme) {
        if isAnyReadingModeLive || hasAnySupportedNativeClient {
            readerStore.perform(intent: .tapSharedThemeCard(themeID: theme.id))
        } else {
            readerStore.selectPreviewTheme(theme.id)
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Color.clear.frame(width: 66, height: 1)

            Text(language.text("阅读样式", "Reader Styles"))
                .appFont(.sectionTitle)
                .foregroundStyle(.primary)

            statusCapsule

            Spacer(minLength: 8)

            Button {
                previewDarkPaper.toggle()
            } label: {
                Image(systemName: previewDarkPaper ? "sun.max" : "moon")
                    .appFont(.callout)
                    .foregroundStyle(.primary)
                    .frame(width: 28, height: 28)
                    .background(FixedVisualPalette.controlFill(colorScheme), in: Circle())
                    .overlay(Circle().strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .help(language.text("切换样张浅色 / 深色", "Toggle Light / Dark Specimen"))
            .accessibilityLabel(language.text("切换样张浅色或深色", "Toggle specimen appearance"))

            Menu {
                Button(language.text("打开完整色谱", "Open Full Swatches")) {
                    readerStore.openSwatchesHTML()
                }
                .disabled(snapshot.installation.swatchesHTMLURL == nil)

                Button(
                    snapshot.installation.isAvailable && !snapshot.installation.supportsWebEditor
                        ? language.text("网页主题编辑器（需 v0.3.0）", "Web Theme Editor (v0.3.0+)")
                        : language.text("网页主题编辑器", "Open Web Theme Editor")
                ) {
                    let target = isAnyReadingModeLive ? snapshot.activeThemeID : readerStore.selectedThemeID
                    readerStore.openWebEditor(themeID: target)
                }
                .disabled(!snapshot.installation.supportsWebEditor || readerStore.isBusy)

                Divider()

                ForEach(displayedClients) { client in
                    let clientSnap = snapshot.clientSnapshot(client)
                    if clientSnap.isRunningReader {
                        Button(language.text("\(client.displayName) 切回原生模式", "Switch \(client.displayName) to Native")) {
                            readerStore.perform(intent: .switchToNativeMode(client: client))
                        }
                        .disabled(readerStore.isBusy)
                    } else {
                        Button(language.text("原生启动 \(client.displayName)", "Launch Native \(client.displayName)")) {
                            readerStore.perform(intent: .launchNativeExplicit(client: client))
                        }
                        .disabled(readerStore.isBusy || !clientSnap.isInstalled)
                    }
                }

                Divider()

                if !snapshot.installation.isAvailable {
                    Button(language.text("授权安装 AI Reader…", "Install AI Reader…")) {
                        readerStore.requestInstallOrUpgrade()
                    }
                } else if snapshot.installation.needsRecommendedUpgrade {
                    Button(language.text(
                        "升级 AI Reader 至 v\(CodexReaderLocator.recommendedVersion)…",
                        "Upgrade AI Reader to v\(CodexReaderLocator.recommendedVersion)…"
                    )) {
                        readerStore.requestInstallOrUpgrade()
                    }
                }

                Button(language.text("刷新双端检测", "Refresh Status")) {
                    readerStore.refresh(forceReloadCatalog: true)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .appFont(.callout)
                    .foregroundStyle(.primary)
                    .frame(width: 28, height: 28)
                    .background(FixedVisualPalette.controlFill(colorScheme), in: Circle())
                    .overlay(Circle().strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.75))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(language.text("更多操作", "More Actions"))
            .accessibilityLabel(language.text("更多操作", "More Actions"))
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(height: 46)
    }

    private var statusCapsule: some View {
        let needsInstallOrUpgrade = !snapshot.installation.isAvailable || snapshot.installation.needsRecommendedUpgrade
        let isWarning = needsInstallOrUpgrade
        let dotColor: Color = {
            if isWarning { return FixedVisualPalette.statusWarning }
            return isAnyReadingModeLive ? FixedVisualPalette.statusSuccess : FixedVisualPalette.statusNeutral
        }()
        let recommended = CodexReaderLocator.recommendedVersion
        let text: String = {
            if !snapshot.installation.isAvailable {
                return language.text("未安装 AI Reader · 点击安装", "AI Reader Missing · Install")
            }
            let ver = (snapshot.installation.effectiveStartVersionString ?? snapshot.installation.versionString)
                .map { "v\($0)" } ?? "Reader"
            if !snapshot.installation.supportsAntigravity {
                return language.text("\(ver) · 升级至 v\(recommended) 解锁 Antigravity", "\(ver) · Upgrade to v\(recommended)")
            }
            if snapshot.installation.needsRecommendedUpgrade {
                return language.text("\(ver) · 可升级至 v\(recommended)", "\(ver) · Update to v\(recommended)")
            }
            let liveCount = snapshot.liveReaderClients.count
            if liveCount > 0 {
                return language.text("AI Reader \(ver) · \(liveCount) 端实时同步", "AI Reader \(ver) · \(liveCount) live")
            }
            return language.text("AI Reader \(ver) · 共享主题就绪", "AI Reader \(ver) · Ready")
        }()

        let badge = HStack(spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: 6.5, height: 6.5)
            Text(text)
                .appFont(.footnoteMetric, design: .default)
                .foregroundStyle(isWarning ? CodexReaderClientBadgeTone.warning.badgeTextColor(colorScheme) : .secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(
            isWarning
                ? CodexReaderClientBadgeTone.warning.badgeBackground(colorScheme)
                : FixedVisualPalette.controlFill(colorScheme),
            in: Capsule(style: .continuous)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(
                    isWarning ? FixedVisualPalette.statusWarning.opacity(0.32) : FixedVisualPalette.controlStroke(colorScheme),
                    lineWidth: 0.75
                )
        )

        return Group {
            if needsInstallOrUpgrade {
                Button {
                    readerStore.requestInstallOrUpgrade()
                } label: {
                    badge
                }
                .buttonStyle(.plain)
            } else {
                badge
            }
        }
    }

    private var dualClientControlBar: some View {
        HStack(spacing: 10) {
            ForEach(displayedClients) { client in
                clientControlCard(for: client)
            }
        }
    }

    private func clientControlCard(for client: CodexReaderClient) -> some View {
        let clientSnap = snapshot.clientSnapshot(client)
        let activeName = snapshot.theme(id: isAnyReadingModeLive ? snapshot.activeThemeID : readerStore.selectedThemeID)?
            .localizedName(language: language)
        let pres = CodexReaderClientPresentation.build(
            clientSnapshot: clientSnap,
            installation: snapshot.installation,
            activeThemeName: activeName,
            defaultLaunchMode: settings.defaultLaunchMode(for: client),
            operationInFlight: readerStore.operationInFlight,
            language: language,
            galleryMode: true
        )
        let isClientOperating = readerStore.operationInFlight?.targetClient == client
        let disabled = readerStore.isBusy || pres.isPrimaryDisabled
        let borderColor: Color = {
            if pres.isUpgradeAction {
                return FixedVisualPalette.statusWarning.opacity(0.38)
            }
            if clientSnap.isRunningReader && snapshot.installation.isAvailable {
                return (clientSnap.isAwaitingLogin ? FixedVisualPalette.statusInfo : FixedVisualPalette.statusSuccess)
                    .opacity(0.36)
            }
            return FixedVisualPalette.sectionStroke(colorScheme)
        }()

        return HStack(spacing: 9) {
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(FixedVisualPalette.cardFill(colorScheme, elevated: true))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(FixedVisualPalette.cardStroke(colorScheme), lineWidth: 0.7)
                    )
                    .frame(width: 28, height: 28)
                    .overlay {
                        RuntimeLogoView(scope: client.runtimeScope, size: 17)
                    }
                Circle()
                    .fill(pres.tone.dotColor)
                    .frame(width: 7, height: 7)
                    .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.3))
                    .offset(x: 2, y: 2)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(client.displayName)
                        .appFont(.bodyEmphasis)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(pres.statusBadge)
                        .appFont(.captionMetric, design: .default)
                        .foregroundStyle(pres.tone.badgeTextColor(colorScheme))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(pres.tone.badgeBackground(colorScheme), in: Capsule(style: .continuous))
                        .lineLimit(1)
                }
                Text(pres.subtitle)
                    .appFont(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                let targetID = isAnyReadingModeLive ? snapshot.activeThemeID : readerStore.selectedThemeID
                readerStore.perform(intent: .launchReaderFromGallery(client: client, themeID: targetID))
            } label: {
                HStack(spacing: 4) {
                    if isClientOperating {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.68)
                    }
                    Text(pres.primaryButtonTitle)
                        .appFont(.calloutMetric, design: .default)
                        .lineLimit(1)
                }
                .foregroundStyle(pres.isUpgradeAction ? pres.tone.badgeTextColor(colorScheme) : Color.white)
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(
                    pres.isUpgradeAction
                        ? pres.tone.badgeBackground(colorScheme)
                        : visualTokens.accent.primary.color,
                    in: Capsule(style: .continuous)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            pres.isUpgradeAction ? FixedVisualPalette.statusWarning.opacity(0.38) : Color.clear,
                            lineWidth: 0.75
                        )
                )
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .opacity(disabled ? 0.45 : 1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 48)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(FixedVisualPalette.sectionFill(colorScheme))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 0.9)
                )
        )
    }

    private var sharedSyncBanner: some View {
        let activeID = isAnyReadingModeLive ? snapshot.activeThemeID : readerStore.selectedThemeID
        let activeName = snapshot.theme(id: activeID)?.localizedName(language: language) ?? activeID
        let hintText = isAnyReadingModeLive
            ? language.text(
                "当前共享样式「\(activeName)」· 点击任意书笺卡片 2 秒内同步热刷新",
                "Active shared style \"\(activeName)\" · Click any folio card to hot-reload in 2s"
            )
            : language.text(
                "当前共享默认「\(activeName)」· 点击卡片预设，从上方按需启动客户端",
                "Shared default \"\(activeName)\" · Select a folio card, then launch either client above"
            )

        return HStack(spacing: 8) {
            Text(hintText)
                .appFont(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 6)

            HStack(spacing: 6) {
                ForEach(displayedClients) { client in
                    let clientSnap = snapshot.clientSnapshot(client)
                    let isSynced = clientSnap.isRunningReader && clientSnap.readerSupported
                    let dotColor: Color = {
                        if isSynced {
                            return clientSnap.isAwaitingLogin ? FixedVisualPalette.statusInfo : FixedVisualPalette.statusSuccess
                        }
                        if snapshot.installation.isAvailable && !clientSnap.readerSupported {
                            return FixedVisualPalette.statusWarning
                        }
                        return FixedVisualPalette.statusNeutral
                    }()
                    HStack(spacing: 4) {
                        Circle()
                            .fill(dotColor)
                            .frame(width: 5.5, height: 5.5)
                        Text(client.displayName)
                            .appFont(.captionMetric, design: .default)
                            .foregroundStyle(isSynced ? .primary : .secondary)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(FixedVisualPalette.cardFill(colorScheme, elevated: true), in: Capsule(style: .continuous))
                    .overlay(Capsule(style: .continuous).strokeBorder(FixedVisualPalette.cardStroke(colorScheme), lineWidth: 0.6))
                    .opacity(isSynced ? 1 : 0.64)
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(FixedVisualPalette.controlFill(colorScheme))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.75)
                )
        )
    }

    private var uninstalledView: some View {
        VStack {
            Spacer(minLength: 10)
            VStack(spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [Color(red: 0.11, green: 0.17, blue: 0.16), Color(red: 0.14, green: 0.20, blue: 0.18)]
                            : [Color(red: 0.91, green: 0.93, blue: 0.90), Color(red: 0.97, green: 0.96, blue: 0.92)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    VStack(alignment: .leading, spacing: 3) {
                        Text(language.text("尚未安装 AI Reader 组件", "AI Reader Not Installed"))
                            .font(.custom("Songti SC", size: 17).weight(.semibold))
                        Text(language.text(
                            "macOS · 支持 Codex 与 Antigravity 独立客户端（不含 Antigravity IDE）",
                            "macOS · Supports Codex & Antigravity standalone apps (not Antigravity IDE)"
                        ))
                        .appFont(.footnote)
                        .opacity(0.78)
                    }
                    .foregroundStyle(colorScheme == .dark ? Color(red: 0.91, green: 0.93, blue: 0.86) : Color(red: 0.13, green: 0.24, blue: 0.23))
                    .padding(.horizontal, 18)
                    .padding(.bottom, 13)
                }
                .frame(height: 108)

                VStack(alignment: .leading, spacing: 12) {
                    Text(language.text(
                        "在终端安装后点击「重新检测」，即可在此统一预览全部 7 套东方书笺样式，并在 Codex 与 Antigravity 阅读模式间共享热切换。",
                        "Install in Terminal and click Re-check to preview all 7 reading themes and switch live across Codex and Antigravity."
                    ))
                    .appFont(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                    Text(CodexReaderLocator.installCommand)
                        .appFont(.callout, design: .monospaced)
                        .textSelection(.enabled)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(FixedVisualPalette.controlFill(colorScheme))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.75)
                                )
                        )

                    HStack(spacing: 8) {
                        Button {
                            readerStore.requestInstallOrUpgrade()
                        } label: {
                            Label(language.text("授权在终端安装…", "Install in Terminal…"), systemImage: "terminal.fill")
                                .appFont(.calloutMetric, design: .default)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .frame(height: 29)
                                .background(visualTokens.accent.primary.color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            readerStore.copyInstallCommand()
                        } label: {
                            Label(language.text("复制命令", "Copy Command"), systemImage: "doc.on.doc")
                                .appFont(.callout)
                                .padding(.horizontal, 11)
                                .frame(height: 29)
                                .background(FixedVisualPalette.controlFill(colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)

                        Button {
                            readerStore.refresh(forceReloadCatalog: true)
                        } label: {
                            Text(language.text("重新检测", "Re-check"))
                                .appFont(.callout)
                                .padding(.horizontal, 11)
                                .frame(height: 29)
                                .background(FixedVisualPalette.controlFill(colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(18)
                .background(FixedVisualPalette.cardFill(colorScheme, elevated: true))
            }
            .frame(maxWidth: 460)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(FixedVisualPalette.cardStroke(colorScheme, elevated: true), lineWidth: 0.85)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.32 : 0.10), radius: 18, y: 6)
            Spacer(minLength: 20)
        }
        .padding(.horizontal, 24)
    }

    private func lightboxOverlay(for theme: CodexReaderTheme) -> some View {
        let palette = theme.palette(dark: previewDarkPaper)
        let titleFont: Font = theme.isSerifBody
            ? .custom("Songti SC", size: 17).weight(.semibold)
            : .system(size: 16, weight: .semibold)
        let bodyFont: Font = theme.isSerifBody
            ? .custom("Songti SC", size: 12.5)
            : .system(size: 12.5)
        let isCurrentLive = isAnyReadingModeLive && snapshot.activeThemeID == theme.id
        let isCurrentDefault = !isAnyReadingModeLive && readerStore.selectedThemeID == theme.id

        return ZStack {
            Color.black.opacity(0.42)
                .ignoresSafeArea()
                .onTapGesture {
                    peekTheme = nil
                }

            VStack(spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    CodexReaderCoverBanner(
                        image: readerStore.coverImage(for: theme, maxPixelSize: 640),
                        palette: theme.light,
                        height: 128
                    )
                    LinearGradient(
                        colors: [Color.black.opacity(0.06), Color.black.opacity(0.62)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(theme.zhName)
                            .font(theme.isSerifBody ? .custom("Songti SC", size: 19).weight(.bold) : .system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                        Text(theme.description.isEmpty ? theme.enName : "\(theme.enName) · \(theme.description)")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.88))
                            .lineLimit(2)
                    }
                    .shadow(color: Color.black.opacity(0.45), radius: 6, y: 1)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 12)
                }
                .frame(height: 128)
                .overlay(alignment: .topTrailing) {
                    Button {
                        peekTheme = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Color.black.opacity(0.44), in: Circle())
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.36), lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.escape, modifiers: [])
                    .padding(10)
                    .accessibilityLabel(language.text("关闭详览", "Close Preview"))
                }

                VStack(alignment: .leading, spacing: 11) {
                    Text(language.text("1. 跨客户端共享排版变量", "1. Shared Cross-Client Typography Tokens"))
                        .font(titleFont)
                        .foregroundStyle(palette.title.swiftUIColor)
                        .padding(.horizontal, 3)
                        .background(alignment: .bottom) {
                            palette.headingMark.swiftUIColor
                                .frame(height: 6)
                                .offset(y: -1)
                        }

                    (
                        Text(language.text("读取本地 ", "Read local "))
                            .foregroundColor(palette.ink.swiftUIColor)
                        + Text(".reader/reader.css")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(palette.inlineText.swiftUIColor)
                        + Text(language.text(" 中的 ", " "))
                            .foregroundColor(palette.ink.swiftUIColor)
                        + Text(language.text("共享主题变量", "shared theme tokens"))
                            .fontWeight(.semibold)
                            .foregroundColor(palette.strong.swiftUIColor)
                            .underline(true, color: palette.accent.swiftUIColor)
                        + Text(language.text("，不修改原应用安装包，不上传正文。", ", without modifying app bundles or uploading content."))
                            .foregroundColor(palette.ink.swiftUIColor)
                    )
                    .font(bodyFont)
                    .lineSpacing(4)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 7) {
                            RuntimeLogoView(scope: .codex, size: 13)
                            Text(language.text(
                                "Codex：CodeMirror 完整 Markdown 排版与语法高亮",
                                "Codex: full CodeMirror Markdown styling & syntax highlighting"
                            ))
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.quoteText.swiftUIColor)
                        }
                        HStack(spacing: 7) {
                            RuntimeLogoView(scope: .antigravity, size: 13)
                            Text(language.text(
                                "Antigravity：侧栏文件预览 CSS，保留原生高亮、表格与评论控件",
                                "Antigravity: native preview CSS preserving code colors, tables & comments"
                            ))
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.quoteText.swiftUIColor)
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(palette.quoteBackground.swiftUIColor)
                    )

                    HStack(spacing: 0) {
                        (
                            Text("cmr ")
                                .foregroundColor(palette.syntaxKeyword.swiftUIColor)
                            + Text("use ")
                                .foregroundColor(palette.syntaxCall.swiftUIColor)
                            + Text("\(theme.id) ")
                                .foregroundColor(palette.syntaxString.swiftUIColor)
                            + Text(language.text("# Codex 与 Antigravity 2 秒内同步刷新", "# syncs Codex & Antigravity in 2s"))
                                .foregroundColor(palette.syntaxComment.swiftUIColor)
                        )
                        .font(.system(size: 11, design: .monospaced))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(palette.codeBackground.swiftUIColor)
                    )

                    Divider()
                        .overlay(palette.rule.swiftUIColor)
                        .padding(.top, 2)

                    HStack {
                        Button {
                            previewDarkPaper.toggle()
                        } label: {
                            Label(
                                previewDarkPaper
                                    ? language.text("切到浅色样张", "Light Specimen")
                                    : language.text("切到深色样张", "Dark Specimen"),
                                systemImage: previewDarkPaper ? "sun.max" : "moon"
                            )
                            .appFont(.callout)
                            .foregroundStyle(palette.ink.swiftUIColor)
                            .padding(.horizontal, 10)
                            .frame(height: 27)
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(palette.rule.swiftUIColor, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Button {
                            let targetID = theme.id
                            peekTheme = nil
                            readerStore.perform(intent: .tapSharedThemeCard(themeID: targetID))
                        } label: {
                            Text(lightboxActionTitle(for: theme, isCurrentLive: isCurrentLive, isCurrentDefault: isCurrentDefault))
                                .appFont(.calloutMetric, design: .default)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .frame(height: 28)
                                .background(visualTokens.accent.primary.color, in: Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(isCurrentLive || isCurrentDefault || readerStore.isBusy)
                        .opacity((isCurrentLive || isCurrentDefault || readerStore.isBusy) ? 0.48 : 1)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .background(palette.paper.swiftUIColor)
            }
            .frame(width: 520)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.9)
            )
            .shadow(color: Color.black.opacity(0.36), radius: 28, y: 10)
        }
    }

    private func lightboxActionTitle(
        for theme: CodexReaderTheme,
        isCurrentLive: Bool,
        isCurrentDefault: Bool
    ) -> String {
        let name = theme.localizedName(language: language)
        if isCurrentLive {
            return language.text("当前生效", "Active")
        }
        if isAnyReadingModeLive {
            return language.text("应用「\(name)」并热刷新", "Apply \"\(name)\" Live")
        }
        if isCurrentDefault {
            return language.text("当前共享默认", "Current Default")
        }
        return language.text("设为共享样式「\(name)」", "Set Shared \"\(name)\"")
    }

    private func toastPill(_ toast: CodexReaderToast) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(toast.isError ? FixedVisualPalette.statusWarning : FixedVisualPalette.statusSuccess)
                .frame(width: 6.5, height: 6.5)
            Text(toast.message)
                .appFont(.calloutMetric, design: .default)
                .foregroundStyle(.white)
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.black.opacity(0.84), in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75))
        .shadow(color: Color.black.opacity(0.24), radius: 10, y: 4)
    }
}

private struct CodexReaderFolioCard: View {
    let theme: CodexReaderTheme
    let coverImage: NSImage?
    let paperDark: Bool
    let isActive: Bool
    let isReadingModeLive: Bool
    let language: WidgetLanguage
    let accentRingColor: Color
    let onSelect: () -> Void
    let onPeek: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var hovering = false

    private var palette: CodexReaderThemePalette { theme.palette(dark: paperDark) }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Button(action: onSelect) {
                VStack(spacing: 0) {
                    ZStack(alignment: .bottomLeading) {
                        CodexReaderCoverBanner(image: coverImage, palette: theme.light, height: 98)

                        LinearGradient(
                            colors: [Color.black.opacity(0.03), Color.black.opacity(0.12), Color.black.opacity(0.56)],
                            startPoint: .top,
                            endPoint: .bottom
                        )

                        VStack(alignment: .leading, spacing: 1) {
                            Text(theme.zhName)
                                .font(theme.isSerifBody ? .custom("Songti SC", size: 13.5).weight(.bold) : .system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(theme.enName)
                                .font(.custom("Georgia-Italic", size: 9.5))
                                .foregroundStyle(Color.white.opacity(0.86))
                                .lineLimit(1)
                        }
                        .shadow(color: Color.black.opacity(0.42), radius: 5, y: 1)
                        .padding(.horizontal, 11)
                        .padding(.bottom, 8)
                    }
                    .frame(height: 98)
                    .overlay(alignment: .topLeading) {
                        if !theme.isBuiltIn {
                            Text(language.text("自定义", "Custom"))
                                .appFont(.caption)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.42), in: Capsule(style: .continuous))
                                .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.28), lineWidth: 0.6))
                                .padding(8)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if isActive {
                            Image(systemName: "checkmark")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 20, height: 20)
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.52), lineWidth: 0.8))
                                .shadow(color: Color.black.opacity(0.24), radius: 4, y: 1)
                                .padding(8)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(language.text("增量数仓与会话归因", "Warehouse Attribution"))
                            .font(theme.isSerifBody ? .custom("Songti SC", size: 11.5).weight(.semibold) : .system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.title.swiftUIColor)
                            .lineLimit(1)
                            .padding(.horizontal, 2)
                            .background(alignment: .bottom) {
                                palette.headingMark.swiftUIColor
                                    .frame(height: 4.5)
                                    .offset(y: -1)
                            }

                        (
                            Text(language.text("本地读取 ", "Local "))
                                .foregroundColor(palette.ink.swiftUIColor)
                            + Text("reader.css")
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundColor(palette.inlineText.swiftUIColor)
                            + Text(language.text(" 共享变量，", " tokens, "))
                                .foregroundColor(palette.ink.swiftUIColor)
                            + Text(language.text("双端同步", "live sync"))
                                .fontWeight(.semibold)
                                .foregroundColor(palette.strong.swiftUIColor)
                                .underline(true, color: palette.accent.swiftUIColor)
                            + Text(language.text("，不上传正文。", ", never uploaded."))
                                .foregroundColor(palette.ink.swiftUIColor)
                        )
                        .font(theme.isSerifBody ? .custom("Songti SC", size: 10) : .system(size: 9.8))
                        .lineLimit(2)
                        .lineSpacing(2)

                        Spacer(minLength: 2)

                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 2).fill(palette.syntaxKeyword.swiftUIColor).frame(width: 22, height: 4)
                            RoundedRectangle(cornerRadius: 2).fill(palette.syntaxCall.swiftUIColor).frame(width: 34, height: 4)
                            RoundedRectangle(cornerRadius: 2).fill(palette.syntaxString.swiftUIColor).frame(width: 44, height: 4)
                            RoundedRectangle(cornerRadius: 2).fill(palette.syntaxComment.swiftUIColor).frame(width: 18, height: 4)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(palette.codeBackground.swiftUIColor)
                        )
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 10)
                    .frame(height: 98, alignment: .topLeading)
                    .background(palette.paper.swiftUIColor)
                }
            }
            .buttonStyle(.plain)
            .focused($focused)
            .accessibilityLabel("\(theme.localizedName(language: language)), \(theme.description)")
            .accessibilityValue(isActive ? language.text("已选择", "Selected") : "")

            Button(action: onPeek) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.75))
                    .frame(width: 22, height: 22)
                    .background(Color.white.opacity(0.88), in: Circle())
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.14), lineWidth: 0.6))
                    .shadow(color: Color.black.opacity(0.14), radius: 4, y: 1)
            }
            .buttonStyle(.plain)
            .padding(8)
            .opacity(hovering || focused ? 1 : 0)
            .allowsHitTesting(hovering || focused)
            .help(language.text("展开详览", "Inspect Specimen"))
            .accessibilityLabel(language.text("展开 \(theme.zhName) 详览", "Inspect \(theme.enName)"))
        }
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(
                    isActive || focused
                        ? (isReadingModeLive ? accentRingColor : accentRingColor.opacity(0.75))
                        : Color.primary.opacity(hovering ? 0.26 : 0.14),
                    lineWidth: isActive || focused ? 2.0 : 0.8
                )
        )
        .shadow(
            color: isActive
                ? accentRingColor.opacity(0.24)
                : Color.black.opacity(hovering ? 0.18 : 0.10),
            radius: isActive ? 10 : (hovering ? 9 : 5),
            y: hovering ? 4 : 2
        )
        .offset(y: hovering && !reduceMotion ? -2 : 0)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovering)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isActive)
    }
}

struct CodexReaderCoverBanner: View {
    let image: NSImage?
    let palette: CodexReaderThemePalette
    let height: CGFloat

    var body: some View {
        GeometryReader { proxy in
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: height)
                    .clipped()
            } else {
                LinearGradient(
                    colors: [
                        palette.title.swiftUIColor.opacity(0.82),
                        palette.accent.swiftUIColor.opacity(0.72),
                        palette.paper.swiftUIColor
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .frame(width: proxy.size.width, height: height)
            }
        }
        .frame(height: height)
        .clipped()
    }
}
