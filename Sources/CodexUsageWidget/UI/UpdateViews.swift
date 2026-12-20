import SwiftUI

private let updateControlCornerRadius: CGFloat = 8

struct AppUpdateFooterButton: View {
    @ObservedObject var updateStore: AppUpdateStore
    let language: WidgetLanguage

    var body: some View {
        if updateStore.result.status == .updateAvailable, let version = updateStore.result.latestVersionLabel {
            Button {
                updateStore.requestPromptForCurrentUpdate()
            } label: {
                Label(language.text("新版 \(version)", "Update \(version)"), systemImage: "arrow.down.circle.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.plain)
            .foregroundStyle(FixedVisualPalette.statusInfo)
            .help(language.text("查看新版更新说明并下载", "View release notes and download the latest codexU"))
        }
    }
}

struct AppUpdateMenuRow: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var updateStore: AppUpdateStore
    let language: WidgetLanguage

    var body: some View {
        Button {
            if updateStore.result.status == .updateAvailable {
                updateStore.requestPromptForCurrentUpdate()
            } else {
                updateStore.checkNow()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: statusIcon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(statusColor)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(statusDetail)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
                Spacer(minLength: 8)
                Image(systemName: trailingIcon)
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
        .disabled(updateStore.isChecking)
        .help(statusDetail)
    }

    private var statusTitle: String {
        switch updateStore.result.status {
        case .updateAvailable:
            return language.text("发现新版本", "Update available")
        case .checking:
            return language.text("正在检查更新", "Checking for updates")
        case .upToDate:
            return language.text("已是最新版本", "Up to date")
        case .failed:
            return language.text("更新检查失败", "Update check failed")
        case .disabled:
            return language.text("自动检查已关闭", "Auto-check disabled")
        case .idle:
            return language.text("检查更新", "Check for updates")
        }
    }

    private var statusDetail: String {
        switch updateStore.result.status {
        case .updateAvailable:
            let version = updateStore.result.latestVersionLabel ?? "--"
            return language.text("可下载 \(version)", "\(version) is ready")
        case .checking:
            return language.text("正在读取 GitHub Release", "Reading GitHub Releases")
        case .upToDate:
            return language.text("当前版本 \(updateStore.result.currentVersion)", "Current \(updateStore.result.currentVersion)")
        case .failed:
            return language.text("稍后可在设置中重试", "Retry from Settings later")
        case .disabled:
            return language.text("点击可手动检查", "Click to check manually")
        case .idle:
            return language.text("从 GitHub Release 获取版本", "Read version from GitHub Releases")
        }
    }

    private var statusIcon: String {
        switch updateStore.result.status {
        case .updateAvailable:
            return "arrow.down.circle.fill"
        case .checking:
            return "hourglass"
        case .upToDate:
            return "checkmark.circle.fill"
        case .failed:
            return "exclamationmark.triangle.fill"
        case .disabled:
            return "pause.circle.fill"
        case .idle:
            return "arrow.clockwise.circle"
        }
    }

    private var trailingIcon: String {
        updateStore.result.status == .updateAvailable ? "arrow.up.right" : "arrow.clockwise"
    }

    private var statusColor: Color {
        switch updateStore.result.status {
        case .updateAvailable, .checking:
            return FixedVisualPalette.statusInfo
        case .upToDate:
            return FixedVisualPalette.statusSuccess
        case .failed:
            return FixedVisualPalette.statusWarning
        case .disabled, .idle:
            return FixedVisualPalette.statusNeutral
        }
    }
}

struct AppUpdateSettingsRows: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var updateStore: AppUpdateStore
    let language: WidgetLanguage

    var body: some View {
        SettingsToggleRow(
            title: language.text("自动检查更新", "Check automatically"),
            detail: language.text("每天最多读取一次 GitHub Release，包含 beta 版本", "Reads GitHub Releases at most once per day, including beta releases")
        ) {
            SettingsSwitchToggle(isOn: $settings.automaticUpdateChecksEnabled)
        }

        SettingsBaseRow(
            title: language.text("更新检查", "Update check"),
            detail: settingsStatusDetail
        ) {
            HStack(spacing: 8) {
                UpdateIconButton(
                    systemName: updateStore.isChecking ? "hourglass" : "arrow.clockwise",
                    help: language.text("检查更新", "Check for updates"),
                    isDisabled: updateStore.isChecking
                ) {
                    updateStore.checkNow()
                }

                if updateStore.result.status == .updateAvailable {
                    UpdateIconButton(
                        systemName: "arrow.down.circle.fill",
                        help: language.text("下载新版", "Download update"),
                        tint: FixedVisualPalette.statusInfo
                    ) {
                        updateStore.openPreferredUpdateURL()
                    }

                    UpdateIconButton(
                        systemName: "eye.slash",
                        help: language.text("忽略此版本", "Skip this version")
                    ) {
                        updateStore.skipCurrentAvailableVersion()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var settingsStatusDetail: String {
        switch updateStore.result.status {
        case .updateAvailable:
            let version = updateStore.result.latestVersionLabel ?? "--"
            let asset = updateStore.result.preferredAsset == nil
                ? language.text("未找到匹配架构安装包，将打开 Release 页面", "No matching DMG; opens release page")
                : language.text("已匹配当前 Mac 的 DMG", "Matched a DMG for this Mac")
            return language.text("发现 \(version) · \(asset)", "\(version) available · \(asset)")
        case .checking:
            return language.text("正在读取 GitHub Release", "Reading GitHub Releases")
        case .upToDate:
            return language.text("当前版本 \(updateStore.result.currentVersion) 已是最新", "Current \(updateStore.result.currentVersion) is up to date")
        case .failed:
            return updateStore.result.errorMessage ?? language.text("暂时无法检查更新", "Unable to check right now")
        case .disabled:
            return language.text("自动检查已关闭，仍可手动检查", "Automatic checks are off; manual checks still work")
        case .idle:
            return language.text("默认接收 beta 版本", "Beta releases are included")
        }
    }
}

private struct UpdateIconButton: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false
    let systemName: String
    let help: String
    var tint: Color?
    var isDisabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(foregroundColor)
                .frame(width: 30, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: updateControlCornerRadius, style: .continuous)
                        .fill(isHovering ? FixedVisualPalette.controlSelectedFill(colorScheme) : FixedVisualPalette.controlFill(colorScheme))
                        .overlay(
                            RoundedRectangle(cornerRadius: updateControlCornerRadius, style: .continuous)
                                .strokeBorder(FixedVisualPalette.controlStroke(colorScheme), lineWidth: 0.8)
                        )
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .help(help)
        .onHover { hovering in
            isHovering = hovering
        }
    }

    private var foregroundColor: Color {
        if isDisabled {
            return Color.secondary.opacity(0.55)
        }
        return tint ?? Color.secondary
    }
}

struct AppUpdatePromptView: View {
    static let windowWidth: CGFloat = 440
    static let windowHeight: CGFloat = 412
    private static let publishedDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    @ObservedObject var settings: AppSettings
    @ObservedObject var updateStore: AppUpdateStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.visualTokens) private var visualTokens
    @State private var isHoveringSkip = false
    @State private var isHoveringLater = false
    @State private var isHoveringDownload = false
    @State private var isHoveringReleaseLink = false

    private var language: WidgetLanguage { settings.language }
    private var effectiveColorScheme: ColorScheme {
        settings.themeMode.preferredColorScheme ?? colorScheme
    }
    private var promptResult: AppUpdateResult {
        updateStore.activePromptResult ?? updateStore.result
    }
    private var release: GitHubReleaseInfo? {
        promptResult.latestRelease
    }
    private var releaseNotesItems: [AppUpdateReleaseNotesItem] {
        guard let body = release?.body, !body.isEmpty else { return [] }
        return AppUpdateReleaseNotesFormatter.items(from: body)
    }

    var body: some View {
        ZStack {
            LiquidGlassWindowBackdrop(colorScheme: effectiveColorScheme)

            VStack(alignment: .leading, spacing: 14) {
                headerSection
                assetSummaryRow
                releaseNotesCard
                footerActions
            }
            .padding(.horizontal, 20)
            .padding(.top, 28)
            .padding(.bottom, 18)
        }
        .frame(width: Self.windowWidth, height: Self.windowHeight, alignment: .topLeading)
        .appVisualEnvironment(
            catalog: settings.paletteCatalog,
            paletteID: settings.paletteID,
            appearance: PaletteAppearance(effectiveColorScheme)
        )
        .environment(\.colorScheme, effectiveColorScheme)
        .preferredColorScheme(settings.themeMode.preferredColorScheme)
        .readableForegroundHierarchy(effectiveColorScheme)
    }

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .scaledToFit()
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: 6) {
                    Text(language.text("发现 codexU 新版本", "New codexU Update Available"))
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if release?.prerelease == true {
                        Text("Beta")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(FixedVisualPalette.statusInfo)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(FixedVisualPalette.statusInfo.opacity(0.14))
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(FixedVisualPalette.statusInfo.opacity(0.32), lineWidth: 0.7)
                                    )
                            )
                    }
                }

                HStack(alignment: .center, spacing: 6) {
                    Text("v\(promptResult.currentVersion)")
                        .font(.system(size: 11.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)

                    Image(systemName: "arrow.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)

                    Text("v\(promptResult.latestVersionLabel ?? "--")")
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(visualTokens.accent.primary.color)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule(style: .continuous)
                                .fill(visualTokens.accent.primary.color.opacity(0.14))
                        )

                    if let publishedDateText {
                        Text("· \(publishedDateText)")
                            .font(.system(size: 10.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 0)
        }
    }

    private var assetSummaryRow: some View {
        HStack(spacing: 8) {
            Image(systemName: promptResult.preferredAsset == nil ? "globe" : "desktopcomputer")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(FixedVisualPalette.statusInfo)
                .frame(width: 16)

            Text(assetSummaryText)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(FixedVisualPalette.controlFill(effectiveColorScheme))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(FixedVisualPalette.controlStroke(effectiveColorScheme), lineWidth: 0.75)
                )
        )
    }

    private var releaseNotesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Label(language.text("更新内容", "What's New"), systemImage: "doc.text")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)

                Spacer(minLength: 6)

                if promptResult.releaseURL != nil {
                    Button {
                        updateStore.openReleasePageFromPrompt()
                    } label: {
                        HStack(spacing: 3) {
                            Text(language.text("完整说明", "Release Page"))
                                .font(.system(size: 10.5, weight: .medium))
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(isHoveringReleaseLink ? visualTokens.accent.primary.color : .secondary)
                    }
                    .buttonStyle(.plain)
                    .onHover { isHoveringReleaseLink = $0 }
                }
            }

            Divider()
                .opacity(0.45)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 6) {
                    if releaseNotesItems.isEmpty {
                        Text(language.text(
                            "暂无摘要说明，可点击右上角「完整说明」查看 GitHub Release 页面。",
                            "No summary notes provided. Open the Release Page above for full details."
                        ))
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ForEach(releaseNotesItems) { item in
                            releaseNotesRow(item)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(FixedVisualPalette.cardFill(effectiveColorScheme))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(FixedVisualPalette.cardStroke(effectiveColorScheme), lineWidth: 0.8)
                )
        )
    }

    @ViewBuilder
    private func releaseNotesRow(_ item: AppUpdateReleaseNotesItem) -> some View {
        switch item.kind {
        case .heading:
            Text(item.text)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.primary)
                .padding(.top, item.id == 0 ? 0 : 4)
                .fixedSize(horizontal: false, vertical: true)
        case .bullet:
            HStack(alignment: .top, spacing: 7) {
                Circle()
                    .fill(visualTokens.accent.primary.color.opacity(0.75))
                    .frame(width: 4.5, height: 4.5)
                    .padding(.top, 5.5)
                Text(item.text)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(.primary.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .paragraph:
            Text(item.text)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footerActions: some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                updateStore.skipVersionFromPrompt()
            } label: {
                Text(language.text("跳过此版本", "Skip Version"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isHoveringSkip ? .primary : .secondary)
                    .padding(.vertical, 5)
                    .padding(.horizontal, 4)
            }
            .buttonStyle(.plain)
            .onHover { isHoveringSkip = $0 }
            .help(language.text("此版本不再主动弹窗提醒", "Do not prompt again for this version"))

            Spacer(minLength: 8)

            Button {
                updateStore.remindLaterFromPrompt()
            } label: {
                Text(language.text("稍后提醒", "Remind Later"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: updateControlCornerRadius, style: .continuous)
                            .fill(
                                isHoveringLater
                                    ? FixedVisualPalette.controlSelectedFill(effectiveColorScheme)
                                    : FixedVisualPalette.controlFill(effectiveColorScheme)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: updateControlCornerRadius, style: .continuous)
                                    .strokeBorder(FixedVisualPalette.controlStroke(effectiveColorScheme), lineWidth: 0.8)
                            )
                    )
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .onHover { isHoveringLater = $0 }
            .help(language.text("24 小时内不再自动弹出", "Snooze automatic reminder for 24 hours"))

            Button {
                updateStore.downloadFromPrompt()
            } label: {
                Label(
                    promptResult.preferredAsset == nil
                        ? language.text("前往下载", "Open Release")
                        : language.text("下载新版", "Download"),
                    systemImage: "arrow.down.circle.fill"
                )
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(
                    RoundedRectangle(cornerRadius: updateControlCornerRadius, style: .continuous)
                        .fill(visualTokens.accent.primary.color.opacity(isHoveringDownload ? 0.92 : 1.0))
                )
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
            .onHover { isHoveringDownload = $0 }
            .disabled(promptResult.preferredOpenURL == nil)
        }
    }

    private var publishedDateText: String? {
        guard let date = release?.publishedAt else { return nil }
        return Self.publishedDateFormatter.string(from: date)
    }

    private var assetSummaryText: String {
        guard let asset = promptResult.preferredAsset else {
            return language.text(
                "未匹配当前 Mac 的 DMG 安装包，点击后将在默认浏览器打开 GitHub Release 页面。",
                "No matching DMG found for this Mac. Opens the GitHub Release page in your browser."
            )
        }
        let archLabel: String
        switch asset.architecture {
        case .arm64:
            archLabel = "Apple Silicon"
        case .x86_64:
            archLabel = "Intel"
        case .unknown:
            archLabel = "macOS"
        }
        let sizeSuffix: String
        if asset.size > 0 {
            let formattedSize = ByteCountFormatter.string(fromByteCount: asset.size, countStyle: .file)
            sizeSuffix = " (\(formattedSize))"
        } else {
            sizeSuffix = ""
        }
        return language.text(
            "已匹配 \(archLabel) DMG\(sizeSuffix)，将通过默认浏览器下载，不会静默替换应用。",
            "Matched \(archLabel) DMG\(sizeSuffix). Downloads in your default browser without silently replacing the app."
        )
    }
}
