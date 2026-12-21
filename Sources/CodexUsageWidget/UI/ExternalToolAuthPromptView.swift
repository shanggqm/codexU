import AppKit
import SwiftUI

final class ExternalToolAuthPromptModel: ObservableObject {
    @Published var request: ExternalToolAuthPromptRequest?
    @Published var copiedCommand = false
    @Published var errorMessage: String?

    func present(_ request: ExternalToolAuthPromptRequest) {
        self.request = request
        self.copiedCommand = false
        self.errorMessage = nil
    }

    func clear() {
        self.request = nil
        self.copiedCommand = false
        self.errorMessage = nil
    }
}

struct ExternalToolAuthPromptView: View {
    static let windowWidth: CGFloat = 440
    static let windowHeight: CGFloat = 398
    private static let controlCornerRadius: CGFloat = 8

    @ObservedObject var settings: AppSettings
    @ObservedObject var model: ExternalToolAuthPromptModel
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.visualTokens) private var visualTokens
    @State private var isHoveringSuppress = false
    @State private var isHoveringCopy = false
    @State private var isHoveringLater = false
    @State private var isHoveringPrimary = false

    private var language: WidgetLanguage { model.request?.language ?? settings.language }
    private var effectiveColorScheme: ColorScheme {
        settings.themeMode.preferredColorScheme ?? colorScheme
    }

    var body: some View {
        ZStack {
            LiquidGlassWindowBackdrop(colorScheme: effectiveColorScheme)

            if let request = model.request {
                VStack(alignment: .leading, spacing: 14) {
                    headerSection(for: request)
                    executionSummaryRow(for: request)
                    commandAndHighlightsCard(for: request)
                    if let errorMessage = model.errorMessage {
                        errorBanner(errorMessage)
                    }
                    footerActions(for: request)
                }
                .padding(.horizontal, 20)
                .padding(.top, 28)
                .padding(.bottom, 18)
            }
        }
        .frame(width: Self.windowWidth, height: Self.windowHeight, alignment: .topLeading)
        .appVisualEnvironment(
            catalog: settings.paletteCatalog,
            paletteID: settings.paletteID,
            appearance: PaletteAppearance(effectiveColorScheme)
        )
        .appTypography(
            sizeLevel: settings.fontSizeLevel,
            weightLevel: settings.fontWeightLevel
        )
        .environment(\.colorScheme, effectiveColorScheme)
        .preferredColorScheme(settings.themeMode.preferredColorScheme)
        .readableForegroundHierarchy(effectiveColorScheme)
    }

    private func headerSection(for request: ExternalToolAuthPromptRequest) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(visualTokens.accent.primary.color.opacity(effectiveColorScheme == .dark ? 0.20 : 0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(visualTokens.accent.primary.color.opacity(0.32), lineWidth: 0.8)
                    )
                Image(systemName: headerSymbolName(for: request.tool))
                    .appFont(.metricEmphasis)
                    .foregroundStyle(visualTokens.accent.primary.color)
            }
            .frame(width: 40, height: 40)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: 6) {
                    Text(headerTitle(for: request.tool))
                        .appFont(.metricEmphasis, design: .rounded)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if let badge = headerBadgeText(for: request.tool) {
                        Text(badge)
                            .appFont(.captionMetric)
                            .foregroundStyle(headerBadgeColor(for: request.tool))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(headerBadgeColor(for: request.tool).opacity(0.14))
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(headerBadgeColor(for: request.tool).opacity(0.32), lineWidth: 0.7)
                                    )
                            )
                    }
                }

                headerSubtitle(for: request.tool)
            }

            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func headerSubtitle(for tool: ExternalInstallableTool) -> some View {
        switch tool {
        case .antigravityCLI:
            Text(language.text(
                "仅 5h / 7d 官方配额需要独立 CLI · 本机用量统计不受影响",
                "Only 5h / 7d quotas need the standalone CLI · local stats work without it"
            ))
            .appFont(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(1)

        case let .codexReader(isUpgrade, currentVersion):
            if isUpgrade {
                HStack(alignment: .center, spacing: 6) {
                    Text(currentVersion.map { "v\($0)" } ?? language.text("旧版", "Older"))
                        .appFont(.calloutMetric)
                        .foregroundStyle(.secondary)

                    Image(systemName: "arrow.right")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)

                    Text("v\(CodexReaderLocator.recommendedVersion)")
                        .appFont(.calloutMetric)
                        .foregroundStyle(visualTokens.accent.primary.color)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule(style: .continuous)
                                .fill(visualTokens.accent.primary.color.opacity(0.14))
                        )

                    Text(language.text("· Codex & Antigravity 共享阅读主题", "· Shared Reader themes"))
                        .appFont(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                Text(language.text(
                    "@easyuseai/codex-md-reader · 7 套东方书笺样式双端实时同步",
                    "@easyuseai/codex-md-reader · 7 shared themes across Codex & Antigravity"
                ))
                .appFont(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
    }

    private func executionSummaryRow(for request: ExternalToolAuthPromptRequest) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "terminal")
                .appFont(.callout)
                .foregroundStyle(FixedVisualPalette.statusInfo)
                .frame(width: 16)

            Text(executionSummaryText(for: request.tool))
                .appFont(.footnote)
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

    private func commandAndHighlightsCard(for request: ExternalToolAuthPromptRequest) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 8) {
                Label(
                    language.text("将执行的官方命令", "Official Command"),
                    systemImage: "chevron.left.forwardslash.chevron.right"
                )
                .appFont(.sectionTitle)
                .foregroundStyle(.primary)

                Spacer(minLength: 6)

                Button {
                    copyCommand(for: request)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: model.copiedCommand ? "checkmark" : "doc.on.doc")
                            .appFont(.caption)
                        Text(model.copiedCommand
                             ? language.text("已复制", "Copied")
                             : language.text("复制命令", "Copy"))
                            .appFont(.footnote)
                    }
                    .foregroundStyle(
                        model.copiedCommand
                            ? FixedVisualPalette.statusSuccess
                            : (isHoveringCopy ? visualTokens.accent.primary.color : .secondary)
                    )
                }
                .buttonStyle(.plain)
                .onHover { isHoveringCopy = $0 }
            }

            Text(request.tool.commandString)
                .appFont(.callout, design: .monospaced)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .padding(.horizontal, 10)
                .padding(.vertical, 7.5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(FixedVisualPalette.controlFill(effectiveColorScheme))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(FixedVisualPalette.controlStroke(effectiveColorScheme), lineWidth: 0.75)
                        )
                )

            Divider()
                .opacity(0.45)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(highlights(for: request.tool).enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .top, spacing: 7) {
                        Circle()
                            .fill(visualTokens.accent.primary.color.opacity(0.75))
                            .frame(width: 4.5, height: 4.5)
                            .padding(.top, 5.5)
                        Text(line)
                            .appFont(.callout)
                            .foregroundStyle(.primary.opacity(0.9))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
                .appFont(.callout)
                .foregroundStyle(FixedVisualPalette.statusWarning)
            Text(message)
                .appFont(.footnote)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(FixedVisualPalette.statusWarning.opacity(effectiveColorScheme == .dark ? 0.18 : 0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(FixedVisualPalette.statusWarning.opacity(0.32), lineWidth: 0.75)
                )
        )
    }

    private func footerActions(for request: ExternalToolAuthPromptRequest) -> some View {
        HStack(alignment: .center, spacing: 8) {
            if request.isAutomatic {
                Button {
                    ExternalToolInstallService.setSuppressed(true, for: request.tool, defaults: request.defaults)
                    onClose()
                } label: {
                    Text(language.text("不再提示", "Don't Ask Again"))
                        .appFont(.callout)
                        .foregroundStyle(isHoveringSuppress ? .primary : .secondary)
                        .padding(.vertical, 5)
                        .padding(.horizontal, 4)
                }
                .buttonStyle(.plain)
                .onHover { isHoveringSuppress = $0 }
                .help(language.text(
                    "之后仍可在诊断卡片、Reader 面板或设置中手动安装",
                    "You can still install anytime from the diagnostic card, Reader panel, or Settings"
                ))
            } else {
                Button {
                    copyCommand(for: request)
                } label: {
                    Text(model.copiedCommand
                         ? language.text("已复制命令", "Copied")
                         : language.text("仅复制命令", "Copy Command"))
                        .appFont(.callout)
                        .foregroundStyle(isHoveringSuppress ? .primary : .secondary)
                        .padding(.vertical, 5)
                        .padding(.horizontal, 4)
                }
                .buttonStyle(.plain)
                .onHover { isHoveringSuppress = $0 }
            }

            Spacer(minLength: 8)

            Button {
                onClose()
            } label: {
                Text(cancelButtonTitle(for: request.tool))
                    .appFont(.calloutMetric, design: .default)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: Self.controlCornerRadius, style: .continuous)
                            .fill(
                                isHoveringLater
                                    ? FixedVisualPalette.controlSelectedFill(effectiveColorScheme)
                                    : FixedVisualPalette.controlFill(effectiveColorScheme)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: Self.controlCornerRadius, style: .continuous)
                                    .strokeBorder(FixedVisualPalette.controlStroke(effectiveColorScheme), lineWidth: 0.8)
                            )
                    )
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .onHover { isHoveringLater = $0 }

            Button {
                authorizeAndLaunch(request)
            } label: {
                Label(
                    primaryButtonTitle(for: request.tool),
                    systemImage: primaryButtonSymbol(for: request.tool)
                )
                .appFont(.calloutMetric, design: .default)
                .foregroundStyle(Color.white)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(
                    RoundedRectangle(cornerRadius: Self.controlCornerRadius, style: .continuous)
                        .fill(visualTokens.accent.primary.color.opacity(isHoveringPrimary ? 0.92 : 1.0))
                )
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
            .onHover { isHoveringPrimary = $0 }
        }
    }

    private func copyCommand(for request: ExternalToolAuthPromptRequest) {
        ExternalToolInstallService.copyToPasteboard(request.tool.commandString)
        request.onCopiedCommand?()
        model.copiedCommand = true
        let activeID = request.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            if model.request?.id == activeID {
                model.copiedCommand = false
            }
        }
    }

    private func authorizeAndLaunch(_ request: ExternalToolAuthPromptRequest) {
        do {
            try ExternalToolInstallService.launchAuthorizedInTerminal(tool: request.tool)
            request.onLaunchedTerminal?()
            onClose()
        } catch {
            ExternalToolInstallService.copyToPasteboard(request.tool.commandString)
            request.onCopiedCommand?()
            model.copiedCommand = true
            model.errorMessage = language.text(
                "无法自动打开 Terminal.app，已将命令复制到剪贴板，请手动在终端粘贴运行。",
                "Could not open Terminal.app automatically. The command was copied to your clipboard."
            )
        }
    }

    private func headerSymbolName(for tool: ExternalInstallableTool) -> String {
        switch tool {
        case .antigravityCLI: return "terminal.fill"
        case .codexReader: return "book.pages.fill"
        }
    }

    private func headerTitle(for tool: ExternalInstallableTool) -> String {
        switch tool {
        case .antigravityCLI:
            return language.text("安装 Antigravity CLI", "Install Antigravity CLI")
        case let .codexReader(isUpgrade, _):
            return isUpgrade
                ? language.text("升级 AI Reader", "Upgrade AI Reader")
                : language.text("安装 AI Reader 组件", "Install AI Reader")
        }
    }

    private func headerBadgeText(for tool: ExternalInstallableTool) -> String? {
        switch tool {
        case .antigravityCLI:
            return language.text("可选", "Optional")
        case let .codexReader(isUpgrade, _):
            return isUpgrade
                ? language.text("推荐升级", "Update")
                : "v\(CodexReaderLocator.recommendedVersion)"
        }
    }

    private func headerBadgeColor(for tool: ExternalInstallableTool) -> Color {
        switch tool {
        case .antigravityCLI: return FixedVisualPalette.statusInfo
        case let .codexReader(isUpgrade, _):
            return isUpgrade ? FixedVisualPalette.statusWarning : FixedVisualPalette.statusInfo
        }
    }

    private func executionSummaryText(for tool: ExternalInstallableTool) -> String {
        switch tool {
        case .antigravityCLI:
            return language.text(
                "授权后打开 Terminal.app 执行官方安装脚本（继承代理环境），完成后自动启动 agy 登录，切回 codexU 立即刷新配额。",
                "Opens Terminal.app to run the official installer (inheriting shell proxy), launches agy sign-in, and refreshes quota on return."
            )
        case let .codexReader(isUpgrade, _):
            return isUpgrade
                ? language.text(
                    "授权后打开 Terminal.app 执行 npm 全局升级（继承 nvm / Homebrew 与代理），完成后切回 codexU 自动识别新版。",
                    "Opens Terminal.app to run global npm upgrade (inheriting nvm/Homebrew & proxy) and refreshes automatically on return."
                )
                : language.text(
                    "授权后打开 Terminal.app 执行 npm 全局安装（继承 nvm / Homebrew 与代理），完成后切回 codexU 自动生效。",
                    "Opens Terminal.app to run global npm install (inheriting nvm/Homebrew & proxy) and activates automatically on return."
                )
        }
    }

    private func highlights(for tool: ExternalInstallableTool) -> [String] {
        switch tool {
        case .antigravityCLI:
            return [
                language.text(
                    "Antigravity.app 桌面端不自带 agy CLI；不安装也不影响本机 Token 与任务统计。",
                    "Antigravity.app does not bundle agy CLI; local token and task stats continue working without it."
                ),
                language.text(
                    "安装脚本完成后会自动运行 agy 引导 Google OAuth 登录，不会在后台静默访问账户凭证。",
                    "After install, Terminal launches agy for Google OAuth sign-in without reading private credentials."
                ),
                language.text(
                    "完成登录并切回 codexU 后，官方 5h / 7d 配额桶会自动刷新显示，无需重启应用。",
                    "Switch back to codexU after signing in and 5h / 7d quotas refresh automatically."
                )
            ]
        case let .codexReader(isUpgrade, _):
            if isUpgrade {
                return [
                    language.text(
                        "解锁 Antigravity 独立客户端阅读模式与侧栏文档预览（不含 IDE）。",
                        "Unlocks Antigravity standalone Reader Mode and sidebar file previews."
                    ),
                    language.text(
                        "支持 Codex 与 Antigravity 共享 7 套东方书笺主题，并在多窗口间实时热刷新。",
                        "Enables live hot-reloading of 7 shared themes across Codex and Antigravity."
                    ),
                    language.text(
                        "切回 codexU 自动识别新版，下次启动阅读模式时同步更新本地运行时。",
                        "Automatically detected upon returning to codexU; local runtime syncs on next launch."
                    )
                ]
            }
            return [
                language.text(
                    "为 Codex 与 Antigravity 独立客户端提供 7 套东方书笺阅读主题与网页编辑器。",
                    "Provides 7 curated reading themes and a live web theme editor for Codex & Antigravity."
                ),
                language.text(
                    "不改动官方应用签名，只通过本地阅读模式注入样式，可随时切回原生模式。",
                    "Never modifies official app signatures; switch back to native mode anytime."
                ),
                language.text(
                    "安装完成切回 codexU 自动生效，无需手动复制路径或重启。",
                    "Activates automatically when returning to codexU."
                )
            ]
        }
    }

    private func primaryButtonTitle(for tool: ExternalInstallableTool) -> String {
        switch tool {
        case .antigravityCLI:
            return language.text("授权安装并登录", "Install & Sign In")
        case let .codexReader(isUpgrade, _):
            return isUpgrade
                ? language.text("授权升级", "Upgrade Now")
                : language.text("授权安装", "Install Now")
        }
    }

    private func primaryButtonSymbol(for tool: ExternalInstallableTool) -> String {
        switch tool {
        case .antigravityCLI: return "terminal.fill"
        case let .codexReader(isUpgrade, _):
            return isUpgrade ? "arrow.up.circle.fill" : "arrow.down.circle.fill"
        }
    }

    private func cancelButtonTitle(for tool: ExternalInstallableTool) -> String {
        switch tool {
        case .antigravityCLI:
            return language.text("暂不安装", "Not Now")
        case let .codexReader(isUpgrade, _):
            return isUpgrade
                ? language.text("暂不升级", "Not Now")
                : language.text("暂不安装", "Not Now")
        }
    }
}
