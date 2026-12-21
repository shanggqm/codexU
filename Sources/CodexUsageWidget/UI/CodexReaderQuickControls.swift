import AppKit
import SwiftUI

enum CodexReaderClientBadgeTone {
    case success
    case warning
    case info
    case danger
    case neutral

    var dotColor: Color {
        switch self {
        case .success: return FixedVisualPalette.statusSuccess
        case .warning: return FixedVisualPalette.statusWarning
        case .info: return FixedVisualPalette.statusInfo
        case .danger: return FixedVisualPalette.statusDanger
        case .neutral: return FixedVisualPalette.statusNeutral
        }
    }

    func badgeTextColor(_ colorScheme: ColorScheme) -> Color {
        switch self {
        case .success:
            return colorScheme == .dark ? FixedVisualPalette.statusSuccess : FixedVisualPalette.statusSuccessLightText
        case .warning:
            return colorScheme == .dark ? FixedVisualPalette.statusWarning : FixedVisualPalette.statusWarningLightText
        case .info:
            return FixedVisualPalette.statusInfo
        case .danger:
            return colorScheme == .dark ? FixedVisualPalette.statusDanger : FixedVisualPalette.statusDangerLightText
        case .neutral:
            return colorScheme == .dark ? FixedVisualPalette.statusNeutral : FixedVisualPalette.statusNeutralLightText
        }
    }

    func badgeBackground(_ colorScheme: ColorScheme) -> Color {
        switch self {
        case .success: return FixedVisualPalette.statusSuccess.opacity(colorScheme == .dark ? 0.18 : 0.13)
        case .warning: return FixedVisualPalette.statusWarning.opacity(colorScheme == .dark ? 0.18 : 0.13)
        case .info: return FixedVisualPalette.statusInfo.opacity(colorScheme == .dark ? 0.18 : 0.13)
        case .danger: return FixedVisualPalette.statusDanger.opacity(colorScheme == .dark ? 0.18 : 0.13)
        case .neutral: return FixedVisualPalette.controlFill(colorScheme)
        }
    }
}

struct CodexReaderClientPresentation {
    let tone: CodexReaderClientBadgeTone
    let statusBadge: String
    let subtitle: String
    let primaryButtonTitle: String
    let isUpgradeAction: Bool
    let isPrimaryDisabled: Bool

    static func build(
        clientSnapshot: CodexReaderClientSnapshot,
        installation: CodexReaderInstallation,
        activeThemeName: String?,
        defaultLaunchMode: CodexLaunchMode,
        operationInFlight: CodexReaderOperation?,
        language: WidgetLanguage,
        galleryMode: Bool
    ) -> CodexReaderClientPresentation {
        let client = clientSnapshot.client

        if let op = operationInFlight, op.targetClient == client {
            let busyTitle: String
            switch op {
            case .launchingReader, .launchingNative:
                busyTitle = language.text("正在启动…", "Launching…")
            case .restartingToReader, .restartingToNative:
                busyTitle = language.text("正在重启…", "Restarting…")
            case .switchingTheme:
                busyTitle = language.text("正在切换…", "Switching…")
            case .openingEditor:
                busyTitle = language.text("正在打开…", "Opening…")
            }
            return CodexReaderClientPresentation(
                tone: .info,
                statusBadge: busyTitle,
                subtitle: language.text("正在与 \(client.displayName) 交互…", "Working with \(client.displayName)…"),
                primaryButtonTitle: busyTitle,
                isUpgradeAction: false,
                isPrimaryDisabled: true
            )
        }

        if installation.isAvailable && !clientSnapshot.readerSupported {
            let ver = installation.versionString.map { "v\($0)" } ?? language.text("旧版", "older")
            return CodexReaderClientPresentation(
                tone: .warning,
                statusBadge: language.text("需升级 v\(CodexReaderLocator.recommendedVersion)", "Upgrade v\(CodexReaderLocator.recommendedVersion)"),
                subtitle: language.text(
                    "当前 \(ver) 仅支持 Codex · 不含 IDE",
                    "\(ver) supports Codex only · no IDE"
                ),
                primaryButtonTitle: language.text("一键升级…", "Upgrade…"),
                isUpgradeAction: true,
                isPrimaryDisabled: false
            )
        }

        if !clientSnapshot.isInstalled {
            return CodexReaderClientPresentation(
                tone: .danger,
                statusBadge: language.text("未安装", "Not Found"),
                subtitle: client == .antigravity
                    ? language.text("未找到 Antigravity.app（不含 IDE）", "Antigravity.app not found (no IDE)")
                    : language.text("请将 Codex.app 放进应用程序", "Install Codex.app in Applications"),
                primaryButtonTitle: language.text("未安装", "Missing"),
                isUpgradeAction: false,
                isPrimaryDisabled: true
            )
        }

        if !installation.isAvailable {
            let isNative = clientSnapshot.isRunningNative
            return CodexReaderClientPresentation(
                tone: isNative ? .warning : .neutral,
                statusBadge: isNative
                    ? language.text("原生运行中", "Native")
                    : language.text("未运行", "Stopped"),
                subtitle: language.text("未安装 Reader · 仅原生启动", "Reader missing · native only"),
                primaryButtonTitle: isNative
                    ? language.text("唤起", "Show")
                    : language.text("原生启动", "Native"),
                isUpgradeAction: false,
                isPrimaryDisabled: false
            )
        }

        switch clientSnapshot.processState {
        case .appNotInstalled:
            return CodexReaderClientPresentation(
                tone: .danger,
                statusBadge: language.text("未安装", "Not Found"),
                subtitle: language.text("未在应用程序中找到客户端", "Desktop app not found"),
                primaryButtonTitle: language.text("未安装", "Missing"),
                isUpgradeAction: false,
                isPrimaryDisabled: true
            )

        case let .runningReader(_, _, awaitingLogin):
            if awaitingLogin {
                return CodexReaderClientPresentation(
                    tone: .info,
                    statusBadge: language.text("等待登录", "Sign In"),
                    subtitle: language.text("已启动，登录后自动应用共享主题", "Launched · applies after sign-in"),
                    primaryButtonTitle: language.text("唤起登录", "Open"),
                    isUpgradeAction: false,
                    isPrimaryDisabled: false
                )
            }
            return CodexReaderClientPresentation(
                tone: .success,
                statusBadge: language.text("阅读模式", "Reader"),
                subtitle: client == .codex
                    ? language.text("实时同步共享主题 · 2s 热刷新", "Live shared theme · 2s reload")
                    : language.text("实时同步共享主题 · 侧栏文件预览", "Live shared theme · file preview"),
                primaryButtonTitle: language.text("唤起", "Show"),
                isUpgradeAction: false,
                isPrimaryDisabled: false
            )

        case .runningNative:
            return CodexReaderClientPresentation(
                tone: .warning,
                statusBadge: language.text("原生模式", "Native"),
                subtitle: language.text("需确认保存并重启进入阅读模式", "Confirm & restart for Reader Mode"),
                primaryButtonTitle: language.text("切到阅读", "Reader"),
                isUpgradeAction: false,
                isPrimaryDisabled: false
            )

        case .notRunning:
            let useReader = galleryMode || defaultLaunchMode == .reader
            let themeSuffix = activeThemeName.map { " · \($0)" } ?? ""
            return CodexReaderClientPresentation(
                tone: .neutral,
                statusBadge: language.text("未运行", "Stopped"),
                subtitle: useReader
                    ? language.text("阅读模式启动\(themeSuffix)", "Launch Reader\(themeSuffix)")
                    : language.text("默认原生启动 · 可切阅读", "Native default · Reader ready"),
                primaryButtonTitle: useReader
                    ? language.text("阅读启动", "Launch")
                    : language.text("原生启动", "Native"),
                isUpgradeAction: false,
                isPrimaryDisabled: false
            )
        }
    }
}

struct CodexTitlebarLauncherButton: View {
    @ObservedObject var readerStore: CodexReaderStore
    @ObservedObject var settings: AppSettings
    let onOpenGallery: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isPopoverPresented = false
    @State private var isHovering = false

    private var language: WidgetLanguage { settings.language }
    private var snapshot: CodexReaderSnapshot { readerStore.snapshot }
    private var displayedClients: [CodexReaderClient] {
        snapshot.displayedClients(visibleRuntimeScopes: settings.visibleRuntimeScopes)
    }

    var body: some View {
        Button {
            if !isPopoverPresented {
                readerStore.refresh(forceReloadCatalog: false)
                readerStore.prefetchCovers(maxPixelSize: 128)
            }
            isPopoverPresented.toggle()
        } label: {
            HStack(spacing: 5) {
                HStack(spacing: 3) {
                    ForEach(displayedClients) { client in
                        Circle()
                            .fill(dotColor(for: client))
                            .frame(width: 6, height: 6)
                    }
                }
                Text("Reader")
                    .appFont(.callout)
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: titlebarControlHeight)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        isPopoverPresented || isHovering
                            ? FixedVisualPalette.controlSelectedFill(colorScheme)
                            : Color.clear
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(launcherTooltip)
        .accessibilityLabel(language.text("AI Reader 客户端启动与共享阅读样式", "AI Reader launcher and shared reading styles"))
        .popover(isPresented: $isPopoverPresented, arrowEdge: .bottom) {
            CodexQuickLauncherPopover(
                readerStore: readerStore,
                settings: settings,
                onClosePopover: { isPopoverPresented = false },
                onOpenGallery: {
                    isPopoverPresented = false
                    onOpenGallery()
                }
            )
        }
    }

    private func dotColor(for client: CodexReaderClient) -> Color {
        CodexReaderClientPresentation.build(
            clientSnapshot: snapshot.clientSnapshot(client),
            installation: snapshot.installation,
            activeThemeName: snapshot.activeTheme?.localizedName(language: language),
            defaultLaunchMode: settings.defaultLaunchMode(for: client),
            operationInFlight: readerStore.operationInFlight,
            language: language,
            galleryMode: false
        ).tone.dotColor
    }

    private var launcherTooltip: String {
        let summaries = displayedClients.map { client -> String in
            let pres = CodexReaderClientPresentation.build(
                clientSnapshot: snapshot.clientSnapshot(client),
                installation: snapshot.installation,
                activeThemeName: snapshot.activeTheme?.localizedName(language: language),
                defaultLaunchMode: settings.defaultLaunchMode(for: client),
                operationInFlight: readerStore.operationInFlight,
                language: language,
                galleryMode: false
            )
            return "\(client.displayName)：\(pres.statusBadge)"
        }.joined(separator: " · ")

        if snapshot.installation.isAvailable, let theme = snapshot.activeTheme {
            let themeName = theme.localizedName(language: language)
            return language.text(
                "\(summaries) · 共享样式「\(themeName)」",
                "\(summaries) · Shared theme \"\(themeName)\""
            )
        }
        return summaries
    }
}

private struct CodexQuickLauncherPopover: View {
    @ObservedObject var readerStore: CodexReaderStore
    @ObservedObject var settings: AppSettings
    let onClosePopover: () -> Void
    let onOpenGallery: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.visualTokens) private var visualTokens

    private var language: WidgetLanguage { settings.language }
    private var snapshot: CodexReaderSnapshot { readerStore.snapshot }
    private var displayedClients: [CodexReaderClient] {
        snapshot.displayedClients(visibleRuntimeScopes: settings.visibleRuntimeScopes)
    }

    private var featuredThemes: [CodexReaderTheme] {
        let all = snapshot.themes
        guard all.count > 6 else { return all }
        var picked = Array(all.prefix(6))
        if let active = snapshot.activeTheme, !picked.contains(where: { $0.id == active.id }) {
            picked[5] = active
        }
        return picked
    }

    private let tileColumns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 6) {
                ForEach(displayedClients) { client in
                    clientRow(for: client)
                }
            }

            if snapshot.installation.isAvailable && !featuredThemes.isEmpty {
                HStack {
                    Text(language.text("共享书笺样式", "Shared Folio Styles"))
                        .appFont(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let active = snapshot.activeTheme {
                        Text(active.localizedName(language: language))
                            .appFont(.footnoteMetric, design: .default)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 2)
                .padding(.top, 1)

                LazyVGrid(columns: tileColumns, spacing: 6) {
                    ForEach(featuredThemes) { theme in
                        miniCoverTile(theme)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text(language.text(
                        "尚未安装 AI Reader 组件，授权后可在终端一键安装并共享 7 套阅读主题。",
                        "AI Reader is not installed. Authorize Terminal install for 7 shared reading themes."
                    ))
                    .appFont(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)

                    Button {
                        readerStore.requestInstallOrUpgrade(beforePrompt: onClosePopover)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.down.circle.fill")
                                .appFont(.footnote)
                            Text(language.text("授权安装 AI Reader…", "Install AI Reader…"))
                                .appFont(.calloutMetric, design: .default)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(visualTokens.accent.primary.color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 2)
            }

            if snapshot.installation.needsRecommendedUpgrade {
                Button {
                    readerStore.requestInstallOrUpgrade(beforePrompt: onClosePopover)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.circle.fill")
                            .appFont(.footnote)
                        Text(language.text(
                            "升级 AI Reader 至 v\(CodexReaderLocator.recommendedVersion)…",
                            "Upgrade AI Reader to v\(CodexReaderLocator.recommendedVersion)…"
                        ))
                        .appFont(.footnoteMetric, design: .default)
                    }
                    .foregroundStyle(CodexReaderClientBadgeTone.warning.badgeTextColor(colorScheme))
                    .frame(maxWidth: .infinity, minHeight: 26)
                    .background(
                        CodexReaderClientBadgeTone.warning.badgeBackground(colorScheme),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(FixedVisualPalette.statusWarning.opacity(0.36), lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
            }

            Button(action: onOpenGallery) {
                HStack(spacing: 5) {
                    Image(systemName: "square.grid.2x2")
                        .appFont(.footnote)
                    Text(language.text("全部样张与双端设置…", "All Specimens & Settings…"))
                        .appFont(.callout)
                }
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(FixedVisualPalette.controlFill(colorScheme))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.75)
                        )
                )
            }
            .buttonStyle(.plain)
        }
        .padding(11)
        .frame(width: 296)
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
        .onAppear {
            readerStore.promptInstallOrUpgradeIfNeeded(beforePrompt: onClosePopover)
        }
        .onChange(of: snapshot.checkedAt) { _ in
            readerStore.promptInstallOrUpgradeIfNeeded(beforePrompt: onClosePopover)
        }
    }

    private func clientRow(for client: CodexReaderClient) -> some View {
        let clientSnap = snapshot.clientSnapshot(client)
        let pres = CodexReaderClientPresentation.build(
            clientSnapshot: clientSnap,
            installation: snapshot.installation,
            activeThemeName: snapshot.activeTheme?.localizedName(language: language),
            defaultLaunchMode: settings.defaultLaunchMode(for: client),
            operationInFlight: readerStore.operationInFlight,
            language: language,
            galleryMode: false
        )
        let disabled = readerStore.isBusy || pres.isPrimaryDisabled

        return HStack(spacing: 8) {
            RuntimeLogoView(scope: client.runtimeScope, size: 17)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(client.displayName)
                        .appFont(.calloutMetric, design: .default)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Circle()
                        .fill(pres.tone.dotColor)
                        .frame(width: 6, height: 6)
                }
                Text(pres.statusBadge)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                onClosePopover()
                readerStore.perform(
                    intent: .primaryLaunchOrActivate(client: client, preferredThemeID: nil),
                    fromTransientPopover: true
                )
            } label: {
                Text(pres.primaryButtonTitle)
                    .appFont(.footnoteMetric, design: .default)
                    .foregroundStyle(pres.isUpgradeAction ? pres.tone.badgeTextColor(colorScheme) : Color.white)
                    .padding(.horizontal, 9)
                    .frame(height: 23)
                    .background(
                        pres.isUpgradeAction
                            ? pres.tone.badgeBackground(colorScheme)
                            : visualTokens.accent.primary.color,
                        in: Capsule(style: .continuous)
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                pres.isUpgradeAction ? FixedVisualPalette.statusWarning.opacity(0.36) : Color.clear,
                                lineWidth: 0.75
                            )
                    )
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .opacity(disabled ? 0.45 : 1)
        }
        .padding(.horizontal, 8)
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

    private func miniCoverTile(_ theme: CodexReaderTheme) -> some View {
        let isCurrent = theme.id == snapshot.activeThemeID
        return Button {
            onClosePopover()
            readerStore.perform(intent: .tapSharedThemeCard(themeID: theme.id), fromTransientPopover: true)
        } label: {
            ZStack(alignment: .bottomLeading) {
                CodexReaderCoverBanner(
                    image: readerStore.coverImage(for: theme, maxPixelSize: 128),
                    palette: theme.light,
                    height: 44
                )
                LinearGradient(
                    colors: [Color.black.opacity(0.60), Color.black.opacity(0.14)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                Text(theme.localizedName(language: language))
                    .appFont(.footnoteMetric, design: .default)
                    .foregroundStyle(.white)
                    .shadow(color: Color.black.opacity(0.5), radius: 3, y: 1)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 5)
            }
            .frame(height: 44)
            .overlay(alignment: .topTrailing) {
                if isCurrent {
                    Image(systemName: "checkmark")
                        .appFont(.caption)
                        .foregroundStyle(.white)
                        .frame(width: 15, height: 15)
                        .background(visualTokens.accent.primary.color, in: Circle())
                        .padding(5)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isCurrent ? visualTokens.selection.focusRing.color : Color.primary.opacity(0.16),
                        lineWidth: isCurrent ? 1.8 : 0.75
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(readerStore.isBusy)
    }
}

struct CodexMenuBarQuickStrip: View {
    @ObservedObject var readerStore: CodexReaderStore
    @ObservedObject var settings: AppSettings
    let onLaunchClient: (CodexReaderClient) -> Void
    let onOpenGallery: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.visualTokens) private var visualTokens

    private var language: WidgetLanguage { settings.language }
    private var snapshot: CodexReaderSnapshot { readerStore.snapshot }
    private var displayedClients: [CodexReaderClient] {
        snapshot.displayedClients(visibleRuntimeScopes: settings.visibleRuntimeScopes)
    }

    var body: some View {
        HStack(spacing: 8) {
            if let theme = snapshot.activeTheme, snapshot.installation.isAvailable {
                CodexReaderCoverBanner(
                    image: readerStore.coverImage(for: theme, maxPixelSize: 128),
                    palette: theme.light,
                    height: 28
                )
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(FixedVisualPalette.cardStroke(colorScheme), lineWidth: 0.7)
                )
            } else {
                Circle()
                    .fill(FixedVisualPalette.statusWarning)
                    .frame(width: 8, height: 8)
                    .padding(.horizontal, 4)
            }

            VStack(alignment: .leading, spacing: 1.5) {
                Text(titleLine)
                    .appFont(.calloutMetric, design: .default)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitleLine)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                ForEach(displayedClients) { client in
                    clientQuickChip(for: client)
                }

                Button(action: onOpenGallery) {
                    Text(language.text("样式", "Styles"))
                        .appFont(.footnoteMetric, design: .default)
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(FixedVisualPalette.cardFill(colorScheme, elevated: true))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.75)
                                )
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 42)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(FixedVisualPalette.controlFill(colorScheme))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.8)
                )
        )
    }

    private func clientQuickChip(for client: CodexReaderClient) -> some View {
        let clientSnap = snapshot.clientSnapshot(client)
        let pres = CodexReaderClientPresentation.build(
            clientSnapshot: clientSnap,
            installation: snapshot.installation,
            activeThemeName: snapshot.activeTheme?.localizedName(language: language),
            defaultLaunchMode: settings.defaultLaunchMode(for: client),
            operationInFlight: readerStore.operationInFlight,
            language: language,
            galleryMode: false
        )
        let disabled = readerStore.isBusy || pres.isPrimaryDisabled

        return Button {
            onLaunchClient(client)
        } label: {
            HStack(spacing: 4) {
                RuntimeLogoView(scope: client.runtimeScope, size: 13)
                Circle()
                    .fill(pres.tone.dotColor)
                    .frame(width: 5.5, height: 5.5)
            }
            .padding(.horizontal, 7)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(FixedVisualPalette.cardFill(colorScheme, elevated: true))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.75)
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.42 : 1)
        .help("\(client.displayName) · \(pres.primaryButtonTitle)（\(pres.statusBadge)）")
        .accessibilityLabel("\(client.displayName), \(pres.statusBadge), \(pres.primaryButtonTitle)")
    }

    private var titleLine: String {
        if snapshot.installation.isAvailable, let active = snapshot.activeTheme {
            let name = active.localizedName(language: language)
            return language.text("阅读样式 · \(name)", "Reader · \(name)")
        }
        return language.text("AI Reader 未安装", "AI Reader Missing")
    }

    private var subtitleLine: String {
        guard snapshot.installation.isAvailable else {
            return language.text("未安装 Reader · 可原生启动", "Reader missing · native launch")
        }
        return displayedClients.map { client -> String in
            let pres = CodexReaderClientPresentation.build(
                clientSnapshot: snapshot.clientSnapshot(client),
                installation: snapshot.installation,
                activeThemeName: snapshot.activeTheme?.localizedName(language: language),
                defaultLaunchMode: settings.defaultLaunchMode(for: client),
                operationInFlight: readerStore.operationInFlight,
                language: language,
                galleryMode: false
            )
            return "\(client.shortName) \(pres.statusBadge)"
        }.joined(separator: " · ")
    }
}

struct CodexReaderSettingsRows: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var readerStore: CodexReaderStore
    let onOpenGallery: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.visualTokens) private var visualTokens

    private var language: WidgetLanguage { settings.language }
    private var snapshot: CodexReaderSnapshot { readerStore.snapshot }
    private var isAntigravityReaderOutdated: Bool {
        snapshot.installation.isAvailable && !snapshot.installation.supportsAntigravity
    }

    var body: some View {
        SettingsPickerRow(
            title: language.text("Codex 默认启动", "Codex default launch"),
            detail: language.text("标题栏与菜单栏一键拉起方式", "Launch mode from titlebar and menu bar")
        ) {
            SettingsSegmentedControl(
                selection: $settings.codexDefaultLaunchMode,
                options: [
                    SettingsSegmentOption(value: .reader, title: language.text("阅读模式", "Reader")),
                    SettingsSegmentOption(value: .native, title: language.text("原生模式", "Native"))
                ],
                width: settingsAccessoryColumnWidth
            )
        }

        SettingsPickerRow(
            title: language.text("Antigravity 默认启动", "Antigravity default launch"),
            detail: isAntigravityReaderOutdated
                ? language.text(
                    "需升级 @easyuseai/codex-md-reader ≥ 0.3.0",
                    "Requires @easyuseai/codex-md-reader ≥ 0.3.0"
                )
                : language.text(
                    "仅作用于独立客户端，不含 Antigravity IDE",
                    "Standalone app only; Antigravity IDE is unsupported"
                )
        ) {
            SettingsSegmentedControl(
                selection: $settings.antigravityDefaultLaunchMode,
                options: [
                    SettingsSegmentOption(value: .reader, title: language.text("阅读模式", "Reader")),
                    SettingsSegmentOption(value: .native, title: language.text("原生模式", "Native"))
                ],
                width: settingsAccessoryColumnWidth
            )
            .disabled(isAntigravityReaderOutdated)
            .opacity(isAntigravityReaderOutdated ? 0.55 : 1)
        }

        SettingsPickerRow(
            title: language.text("共享阅读样式", "Shared reader style"),
            detail: language.text("预览书笺样张，双端同步热切换", "Browse folio specimens and switch live across clients")
        ) {
            Button(action: onOpenGallery) {
                HStack(spacing: 8) {
                    if let theme = snapshot.activeTheme, snapshot.installation.isAvailable {
                        CodexReaderCoverBanner(
                            image: readerStore.coverImage(for: theme, maxPixelSize: 128),
                            palette: theme.light,
                            height: 22
                        )
                        .frame(width: 34, height: 22)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(FixedVisualPalette.cardStroke(colorScheme), lineWidth: 0.6)
                        )
                    }
                    Text(styleCardTitle)
                        .appFont(.calloutMetric, design: .default)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, snapshot.installation.isAvailable ? 6 : 10)
                .padding(.trailing, 10)
                .frame(width: settingsAccessoryColumnWidth, height: settingsControlVisualHeight, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(FixedVisualPalette.controlFill(colorScheme))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(visualTokens.selection.stroke.color, lineWidth: 1)
                        )
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(language.text("当前共享阅读样式：\(styleCardTitle)，打开画廊", "Current shared reader style: \(styleCardTitle). Open gallery"))
        }
    }

    private var styleCardTitle: String {
        guard snapshot.installation.isAvailable else {
            return language.text("未安装 · 查看指引", "Not installed · Setup")
        }
        return snapshot.activeTheme?.localizedName(language: language)
            ?? language.text("查看画廊", "Open Gallery")
    }
}
