import Foundation
import SwiftUI

enum CodexReaderClient: String, CaseIterable, Identifiable, Hashable, Codable, Sendable {
    case codex
    case antigravity

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        }
    }

    var shortName: String {
        switch self {
        case .codex: return "Codex"
        case .antigravity: return "AG"
        }
    }

    var runtimeScope: RuntimeScope {
        switch self {
        case .codex: return .codex
        case .antigravity: return .antigravity
        }
    }

    var bundleIdentifier: String {
        switch self {
        case .codex: return "com.openai.codex"
        case .antigravity: return "com.google.antigravity"
        }
    }

    var appFileNames: [String] {
        switch self {
        case .codex: return ["Codex.app", "ChatGPT.app"]
        case .antigravity: return ["Antigravity.app"]
        }
    }

    var envAppPathKey: String {
        switch self {
        case .codex: return "CODEX_READER_APP"
        case .antigravity: return "ANTIGRAVITY_READER_APP"
        }
    }

    var savedPathFileName: String {
        switch self {
        case .codex: return "app-path"
        case .antigravity: return "antigravity-path"
        }
    }

    var logFileName: String {
        switch self {
        case .codex: return "reader.log"
        case .antigravity: return "antigravity.log"
        }
    }

    /// CLI subcommand passed to `reader` / `cli.mjs` when launching Reader Mode.
    /// Codex keeps `start` so both v0.2.x and v0.3.x work seamlessly.
    var cliStartSubcommand: String {
        switch self {
        case .codex: return "start"
        case .antigravity: return "antigravity"
        }
    }

    var minimumReaderVersion: String? {
        switch self {
        case .codex: return nil
        case .antigravity: return "0.3.0"
        }
    }

    var launchModeStorageKey: String {
        switch self {
        case .codex: return "codexU.codexDefaultLaunchMode"
        case .antigravity: return "codexU.antigravityDefaultLaunchMode"
        }
    }

    func launchProcessSuffix(runtimeDirectoryURL: URL) -> String {
        let launchPath = runtimeDirectoryURL.appendingPathComponent("launch.mjs").path
        switch self {
        case .codex:
            return " \(launchPath)"
        case .antigravity:
            return " \(launchPath) --antigravity"
        }
    }
}

enum CodexLaunchMode: String, Codable, CaseIterable, Hashable, Sendable {
    case reader
    case native

    static func storedOrDefault(
        for client: CodexReaderClient = .codex,
        defaults: UserDefaults = .standard
    ) -> CodexLaunchMode {
        guard let raw = defaults.string(forKey: client.launchModeStorageKey),
              let mode = CodexLaunchMode(rawValue: raw) else {
            return .reader
        }
        return mode
    }

    func persist(
        for client: CodexReaderClient = .codex,
        defaults: UserDefaults = .standard
    ) {
        defaults.set(rawValue, forKey: client.launchModeStorageKey)
    }
}

struct CodexDesktopAppInfo: Equatable, Sendable {
    let bundleURL: URL
    let executableURL: URL
    let displayName: String
}

enum CodexProcessState: Equatable, Sendable {
    case appNotInstalled
    case notRunning
    case runningNative(pid: pid_t)
    case runningReader(pid: pid_t, activeThemeID: String, awaitingLogin: Bool = false)

    var isRunningReader: Bool {
        if case .runningReader = self { return true }
        return false
    }

    var isAwaitingLogin: Bool {
        if case let .runningReader(_, _, awaitingLogin) = self {
            return awaitingLogin
        }
        return false
    }

    var isRunningNative: Bool {
        if case .runningNative = self { return true }
        return false
    }
}

struct CodexReaderClientSnapshot: Equatable, Sendable {
    let client: CodexReaderClient
    let desktopApp: CodexDesktopAppInfo?
    let processState: CodexProcessState
    let readerSupported: Bool

    static func placeholder(for client: CodexReaderClient) -> CodexReaderClientSnapshot {
        CodexReaderClientSnapshot(
            client: client,
            desktopApp: nil,
            processState: .notRunning,
            readerSupported: false
        )
    }

    var isInstalled: Bool {
        desktopApp != nil
    }

    var isRunningReader: Bool {
        processState.isRunningReader
    }

    var isAwaitingLogin: Bool {
        processState.isAwaitingLogin
    }

    var isRunningNative: Bool {
        processState.isRunningNative
    }

    var needsReaderUpgrade: Bool {
        !readerSupported && client.minimumReaderVersion != nil
    }
}

enum CodexCoverCropRegion: String, Equatable, Hashable, Sendable {
    case full
    case topThird
    case middleThird
    case bottomThird
    case bottomLandscape
}

struct CodexReaderCoverArtSource: Equatable, Hashable, Sendable {
    let relativePath: String
    let cropRegion: CodexCoverCropRegion

    static func resolve(themeID: String, lightAccent: CodexReaderRGB) -> CodexReaderCoverArtSource {
        switch themeID {
        case "misty-jiangnan":
            return CodexReaderCoverArtSource(relativePath: "landing/mist.webp", cropRegion: .full)
        case "spring-breeze":
            return CodexReaderCoverArtSource(relativePath: "landing/spring.webp", cropRegion: .full)
        case "changan-drums":
            return CodexReaderCoverArtSource(relativePath: "editor/folio-a.webp", cropRegion: .topThird)
        case "pine-dew":
            return CodexReaderCoverArtSource(relativePath: "editor/lake.webp", cropRegion: .bottomLandscape)
        case "violet-stars":
            return CodexReaderCoverArtSource(relativePath: "editor/folio-a.webp", cropRegion: .bottomThird)
        case "silent-snow":
            return CodexReaderCoverArtSource(relativePath: "editor/folio-a.webp", cropRegion: .middleThird)
        case "begonia-letter":
            return CodexReaderCoverArtSource(relativePath: "editor/folio-b.webp", cropRegion: .topThird)
        default:
            if lightAccent.r > lightAccent.b + 0.18 {
                return CodexReaderCoverArtSource(relativePath: "editor/folio-b.webp", cropRegion: .middleThird)
            }
            if lightAccent.b > lightAccent.r + 0.10 {
                return CodexReaderCoverArtSource(relativePath: "editor/folio-b.webp", cropRegion: .bottomThird)
            }
            return CodexReaderCoverArtSource(relativePath: "editor/landscape.webp", cropRegion: .full)
        }
    }
}

enum CodexReaderInstallation: Equatable, Sendable {
    case initialized(
        readerScriptURL: URL,
        runtimeDirectoryURL: URL,
        swatchesHTMLURL: URL?,
        version: String?,
        supportsAntigravity: Bool,
        supportsWebEditor: Bool = false,
        newerGlobalCLIURL: URL?,
        newerGlobalNodeURL: URL?,
        newerGlobalVersion: String? = nil,
        newerGlobalSupportsAntigravity: Bool,
        newerGlobalSupportsWebEditor: Bool = false
    )
    case globalCLIOnly(
        cliURL: URL,
        nodeURL: URL,
        packageDirectoryURL: URL,
        version: String?,
        supportsAntigravity: Bool,
        supportsWebEditor: Bool = false
    )
    case unavailable

    var isAvailable: Bool {
        if case .unavailable = self { return false }
        return true
    }

    var versionString: String? {
        switch self {
        case let .initialized(_, _, _, version, _, _, _, _, _, _, _),
             let .globalCLIOnly(_, _, _, version, _, _):
            return version
        case .unavailable:
            return nil
        }
    }

    var effectiveStartVersionString: String? {
        switch self {
        case let .initialized(_, _, _, version, _, _, newerCLI, newerNode, newerVersion, _, _):
            if newerCLI != nil, newerNode != nil {
                return newerVersion ?? version
            }
            return version
        case let .globalCLIOnly(_, _, _, version, _, _):
            return version
        case .unavailable:
            return nil
        }
    }

    /// `@easyuseai/codex-md-reader` v0.2.0+ accepts `start [theme]` and auto-runs `prepare()`.
    /// v0.1.x only accepts `start` with no theme argument and requires prior `install`.
    var supportsStartWithThemeArgument: Bool {
        guard isAvailable else { return false }
        guard let version = effectiveStartVersionString else { return true }
        return CodexReaderLocator.compareSemver(version, "0.2.0") >= 0
    }

    /// v0.1.x `globalCLIOnly` requires running `install [--theme ID]` before `use` or `start`.
    var requiresExplicitInstallBeforeUse: Bool {
        guard case let .globalCLIOnly(_, _, _, version, _, _) = self,
              let version else {
            return false
        }
        return CodexReaderLocator.compareSemver(version, "0.2.0") < 0
    }

    var supportsAntigravity: Bool {
        switch self {
        case let .initialized(_, _, _, _, supports, _, _, _, _, newerSupports, _):
            return supports || newerSupports
        case let .globalCLIOnly(_, _, _, _, supports, _):
            return supports
        case .unavailable:
            return false
        }
    }

    /// True when Reader is installed locally/globally but older than `CodexReaderLocator.recommendedVersion`
    /// (e.g. v0.2.x lacking Antigravity support or v0.3.0 lacking live Antigravity theme hot-reload).
    var needsRecommendedUpgrade: Bool {
        guard isAvailable else { return false }
        if !supportsAntigravity { return true }
        guard let version = effectiveStartVersionString else { return false }
        return CodexReaderLocator.compareSemver(version, CodexReaderLocator.recommendedVersion) < 0
    }

    var runtimeSupportsWebEditor: Bool {
        switch self {
        case let .initialized(_, _, _, _, _, supportsEditor, _, _, _, _, _),
             let .globalCLIOnly(_, _, _, _, _, supportsEditor):
            return supportsEditor
        case .unavailable:
            return false
        }
    }

    var supportsWebEditor: Bool {
        switch self {
        case let .initialized(_, _, _, _, _, supportsEditor, _, _, _, _, newerSupportsEditor):
            return supportsEditor || newerSupportsEditor
        case let .globalCLIOnly(_, _, _, _, _, supportsEditor):
            return supportsEditor
        case .unavailable:
            return false
        }
    }

    func supports(_ client: CodexReaderClient) -> Bool {
        guard isAvailable else { return false }
        switch client {
        case .codex:
            return true
        case .antigravity:
            return supportsAntigravity
        }
    }

    var assetsBaseDirectoryURL: URL? {
        switch self {
        case let .initialized(_, runtimeDir, _, _, _, _, _, _, _, _, _):
            return runtimeDir
        case let .globalCLIOnly(_, _, packageDir, _, _, _):
            return packageDir
        case .unavailable:
            return nil
        }
    }

    var swatchesHTMLURL: URL? {
        switch self {
        case let .initialized(_, _, swatches, _, _, _, _, _, _, _, _):
            return swatches
        case .globalCLIOnly, .unavailable:
            return nil
        }
    }
}

struct CodexReaderRGB: Equatable, Hashable, Sendable {
    let r: Double
    let g: Double
    let b: Double
    let hex: String

    var swiftUIColor: Color {
        Color(red: r, green: g, blue: b)
    }

    static func parse(hex raw: String) -> CodexReaderRGB? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 7, trimmed.first == "#",
              let value = UInt32(trimmed.dropFirst(), radix: 16) else {
            return nil
        }
        return CodexReaderRGB(
            r: Double((value >> 16) & 0xFF) / 255.0,
            g: Double((value >> 8) & 0xFF) / 255.0,
            b: Double(value & 0xFF) / 255.0,
            hex: trimmed.lowercased()
        )
    }

    func blended(percent: Int, with other: CodexReaderRGB) -> CodexReaderRGB {
        let p = max(0.0, min(1.0, Double(percent) / 100.0))
        let nr = r * p + other.r * (1.0 - p)
        let ng = g * p + other.g * (1.0 - p)
        let nb = b * p + other.b * (1.0 - p)
        let hex = String(
            format: "#%02x%02x%02x",
            Int((nr * 255.0).rounded()),
            Int((ng * 255.0).rounded()),
            Int((nb * 255.0).rounded())
        )
        return CodexReaderRGB(r: nr, g: ng, b: nb, hex: hex)
    }
}

struct CodexReaderThemePalette: Equatable, Sendable {
    let paper: CodexReaderRGB
    let ink: CodexReaderRGB
    let title: CodexReaderRGB
    let muted: CodexReaderRGB
    let accent: CodexReaderRGB
    let rule: CodexReaderRGB
    let strong: CodexReaderRGB
    let headingMark: CodexReaderRGB
    let strongMark: CodexReaderRGB
    let quoteBackground: CodexReaderRGB
    let quoteText: CodexReaderRGB
    let inlineBackground: CodexReaderRGB
    let inlineText: CodexReaderRGB
    let codeBackground: CodexReaderRGB
    let codeForeground: CodexReaderRGB
    let syntaxKeyword: CodexReaderRGB
    let syntaxCall: CodexReaderRGB
    let syntaxString: CodexReaderRGB
    let syntaxComment: CodexReaderRGB
}

struct CodexReaderTheme: Identifiable, Equatable, Sendable {
    let id: String
    let zhName: String
    let enName: String
    let description: String
    let isBuiltIn: Bool
    let sortOrder: Int
    let bodyFontStack: [String]
    let headingFontStack: [String]
    let isSerifBody: Bool
    let coverArt: CodexReaderCoverArtSource
    let light: CodexReaderThemePalette
    let dark: CodexReaderThemePalette

    func localizedName(language: WidgetLanguage) -> String {
        language == .zh ? zhName : enName
    }

    func palette(dark isDark: Bool) -> CodexReaderThemePalette {
        isDark ? dark : light
    }
}

struct CodexReaderSnapshot: Equatable, Sendable {
    let installation: CodexReaderInstallation
    let clients: [CodexReaderClient: CodexReaderClientSnapshot]
    let activeThemeID: String
    let themes: [CodexReaderTheme]
    let skippedInvalidThemeCount: Int
    let checkedAt: Date

    static let initialPlaceholder = CodexReaderSnapshot(
        installation: .unavailable,
        clients: [
            .codex: .placeholder(for: .codex),
            .antigravity: .placeholder(for: .antigravity)
        ],
        activeThemeID: CodexReaderThemeResolver.defaultThemeID,
        themes: [],
        skippedInvalidThemeCount: 0,
        checkedAt: .distantPast
    )

    func clientSnapshot(_ client: CodexReaderClient) -> CodexReaderClientSnapshot {
        clients[client] ?? .placeholder(for: client)
    }

    var codex: CodexReaderClientSnapshot {
        clientSnapshot(.codex)
    }

    var antigravity: CodexReaderClientSnapshot {
        clientSnapshot(.antigravity)
    }

    var liveReaderClients: [CodexReaderClient] {
        CodexReaderClient.allCases.filter { client in
            clientSnapshot(client).isRunningReader
        }
    }

    var isAnyReaderRunning: Bool {
        !liveReaderClients.isEmpty
    }

    var installedAppsByClient: [CodexReaderClient: CodexDesktopAppInfo] {
        var map: [CodexReaderClient: CodexDesktopAppInfo] = [:]
        for client in CodexReaderClient.allCases {
            if let app = clientSnapshot(client).desktopApp {
                map[client] = app
            }
        }
        return map
    }

    var activeTheme: CodexReaderTheme? {
        themes.first { $0.id == activeThemeID } ?? themes.first
    }

    func theme(id: String) -> CodexReaderTheme? {
        themes.first { $0.id == id }
    }

    func displayedClients(visibleRuntimeScopes: [RuntimeScope]) -> [CodexReaderClient] {
        let filtered = CodexReaderClient.allCases.filter { client in
            clientSnapshot(client).isInstalled || visibleRuntimeScopes.contains(client.runtimeScope)
        }
        return filtered.isEmpty ? CodexReaderClient.allCases : filtered
    }
}

enum CodexReaderError: Error, Equatable, Sendable {
    case appNotInstalled(client: CodexReaderClient)
    case readerNotInstalled
    case readerUpgradeRequired(client: CodexReaderClient, requiredVersion: String, installedVersion: String?)
    case webEditorUpgradeRequired(requiredVersion: String, installedVersion: String?)
    case gracefulQuitTimedOut(client: CodexReaderClient, seconds: Int)
    case commandTimedOut(command: String, seconds: Int)
    case commandFailed(message: String, logPath: String?)
    case editorURLNotDetected(snippet: String)

    func localizedMessage(language: WidgetLanguage) -> String {
        switch self {
        case .appNotInstalled(let client):
            switch client {
            case .codex:
                return language.text(
                    "未在“应用程序”中找到 Codex.app 或 ChatGPT.app（com.openai.codex）。",
                    "Codex.app or ChatGPT.app (com.openai.codex) was not found in Applications."
                )
            case .antigravity:
                return language.text(
                    "未在“应用程序”中找到 Antigravity.app（com.google.antigravity）；Antigravity IDE 暂不支持。",
                    "Antigravity.app (com.google.antigravity) was not found in Applications. Antigravity IDE is not supported."
                )
            }
        case .readerNotInstalled:
            return language.text(
                "未检测到 AI Reader 组件，请先安装 @easyuseai/codex-md-reader。",
                "AI Reader is not installed. Install @easyuseai/codex-md-reader first."
            )
        case let .readerUpgradeRequired(client, requiredVersion, installedVersion):
            let currentDesc = installedVersion.map { "v\($0)" } ?? language.text("旧版本", "older version")
            return language.text(
                "当前 Reader 为 \(currentDesc)，需升级 @easyuseai/codex-md-reader 至 v\(requiredVersion) 及以上以支持 \(client.displayName)。",
                "Installed Reader (\(currentDesc)) does not support \(client.displayName). Upgrade @easyuseai/codex-md-reader to v\(requiredVersion)+."
            )
        case let .webEditorUpgradeRequired(requiredVersion, installedVersion):
            let currentDesc = installedVersion.map { "v\($0)" } ?? language.text("旧版本", "older version")
            return language.text(
                "当前 Reader 为 \(currentDesc)，需升级 @easyuseai/codex-md-reader 至 v\(requiredVersion) 及以上以使用网页主题编辑器。",
                "Installed Reader (\(currentDesc)) does not include the web theme editor. Upgrade @easyuseai/codex-md-reader to v\(requiredVersion)+."
            )
        case let .gracefulQuitTimedOut(client, seconds):
            return language.text(
                "\(client.displayName) 未在 \(seconds) 秒内退出，请切换至 \(client.displayName) 保存工作并按 ⌘Q 完全退出后重试。",
                "\(client.displayName) did not quit within \(seconds)s. Save your work in \(client.displayName), press ⌘Q, and try again."
            )
        case let .commandTimedOut(command, seconds):
            return language.text(
                "执行 \(command) 超过 \(seconds) 秒未响应，请检查阅读器日志或稍后重试。",
                "Running \(command) timed out after \(seconds)s. Check reader logs or try again."
            )
        case let .commandFailed(message, logPath):
            let cleaned = message.isEmpty
                ? language.text("操作未能完成", "Operation failed")
                : message
            if let logPath, !logPath.isEmpty {
                return "\(cleaned)（\(logPath)）"
            }
            return cleaned
        case .editorURLNotDetected:
            return language.text(
                "网页主题编辑器未能启动，请检查本机端口或 Node.js 环境。",
                "Failed to start the local web theme editor. Check Node.js and local port availability."
            )
        }
    }
}

enum CodexReaderConfirmationRequest: Identifiable, Equatable, Sendable {
    case restartNativeToReader(client: CodexReaderClient, targetThemeID: String, targetThemeDisplayName: String)
    case restartReaderToNative(client: CodexReaderClient)

    var client: CodexReaderClient {
        switch self {
        case let .restartNativeToReader(client, _, _),
             let .restartReaderToNative(client):
            return client
        }
    }

    var id: String {
        switch self {
        case let .restartNativeToReader(client, themeID, _):
            return "to-reader:\(client.rawValue):\(themeID)"
        case let .restartReaderToNative(client):
            return "to-native:\(client.rawValue)"
        }
    }
}

enum CodexReaderIntent: Equatable, Sendable {
    case primaryLaunchOrActivate(client: CodexReaderClient, preferredThemeID: String?)
    case launchReaderFromGallery(client: CodexReaderClient, themeID: String)
    case tapSharedThemeCard(themeID: String)
    case launchNativeExplicit(client: CodexReaderClient)
    case switchToNativeMode(client: CodexReaderClient)
}

enum CodexReaderPlannedAction: Equatable, Sendable {
    case none
    case showError(CodexReaderError)
    case copyUpgradeCommand(client: CodexReaderClient)
    case activateDesktopApp(client: CodexReaderClient)
    case launchNative(client: CodexReaderClient)
    case startReader(client: CodexReaderClient, themeID: String)
    case hotSwitchSharedTheme(themeID: String, liveClients: [CodexReaderClient])
    case saveDefaultThemeOnly(themeID: String)
    case requestConfirmation(CodexReaderConfirmationRequest)
}

enum CodexReaderActionPlanner {
    static func plan(
        snapshot: CodexReaderSnapshot,
        defaultLaunchMode: (CodexReaderClient) -> CodexLaunchMode,
        intent: CodexReaderIntent,
        language: WidgetLanguage = .zh
    ) -> CodexReaderPlannedAction {
        let displayName: (String) -> String = { id in
            snapshot.theme(id: id)?.localizedName(language: language) ?? id
        }
        let resolvedThemeID: (String?) -> String = { candidate in
            CodexReaderThemeResolver.resolveTargetThemeID(
                requestedID: candidate,
                fallbackActiveID: snapshot.activeThemeID,
                availableThemes: snapshot.themes
            )
        }

        switch intent {
        case .launchNativeExplicit(let client):
            let clientSnap = snapshot.clientSnapshot(client)
            guard clientSnap.desktopApp != nil else { return .showError(.appNotInstalled(client: client)) }
            switch clientSnap.processState {
            case .appNotInstalled:
                return .showError(.appNotInstalled(client: client))
            case .notRunning:
                return .launchNative(client: client)
            case .runningNative:
                return .activateDesktopApp(client: client)
            case .runningReader:
                return .requestConfirmation(.restartReaderToNative(client: client))
            }

        case .switchToNativeMode(let client):
            let clientSnap = snapshot.clientSnapshot(client)
            guard clientSnap.desktopApp != nil else { return .showError(.appNotInstalled(client: client)) }
            if clientSnap.isRunningReader {
                return .requestConfirmation(.restartReaderToNative(client: client))
            }
            return clientSnap.processState == .notRunning
                ? .launchNative(client: client)
                : .activateDesktopApp(client: client)

        case .tapSharedThemeCard(let themeID):
            guard snapshot.installation.isAvailable else { return .showError(.readerNotInstalled) }
            let liveClients = snapshot.liveReaderClients
            if !liveClients.isEmpty {
                if snapshot.activeThemeID == themeID {
                    if liveClients.count == 1 {
                        return .activateDesktopApp(client: liveClients[0])
                    }
                    return .none
                }
                return .hotSwitchSharedTheme(themeID: themeID, liveClients: liveClients)
            }

            let nativeSupportedClients = CodexReaderClient.allCases.filter { client in
                let clientSnap = snapshot.clientSnapshot(client)
                return clientSnap.isRunningNative && clientSnap.readerSupported
            }
            if nativeSupportedClients.count == 1 {
                let targetClient = nativeSupportedClients[0]
                return .requestConfirmation(
                    .restartNativeToReader(
                        client: targetClient,
                        targetThemeID: themeID,
                        targetThemeDisplayName: displayName(themeID)
                    )
                )
            }
            return .saveDefaultThemeOnly(themeID: themeID)

        case let .launchReaderFromGallery(client, themeID):
            let clientSnap = snapshot.clientSnapshot(client)
            if snapshot.installation.isAvailable && !clientSnap.readerSupported {
                return .copyUpgradeCommand(client: client)
            }
            guard clientSnap.desktopApp != nil else { return .showError(.appNotInstalled(client: client)) }
            let targetID = resolvedThemeID(themeID)
            switch clientSnap.processState {
            case .appNotInstalled:
                return .showError(.appNotInstalled(client: client))
            case .runningReader:
                return .activateDesktopApp(client: client)
            case .runningNative:
                if clientSnap.readerSupported {
                    return .requestConfirmation(
                        .restartNativeToReader(
                            client: client,
                            targetThemeID: targetID,
                            targetThemeDisplayName: displayName(targetID)
                        )
                    )
                }
                return .activateDesktopApp(client: client)
            case .notRunning:
                return clientSnap.readerSupported
                    ? .startReader(client: client, themeID: targetID)
                    : .launchNative(client: client)
            }

        case let .primaryLaunchOrActivate(client, preferredThemeID):
            let clientSnap = snapshot.clientSnapshot(client)
            if snapshot.installation.isAvailable && !clientSnap.readerSupported {
                if clientSnap.isRunningNative, clientSnap.desktopApp != nil {
                    return .activateDesktopApp(client: client)
                }
                if defaultLaunchMode(client) == .native, clientSnap.desktopApp != nil {
                    return .launchNative(client: client)
                }
                return .copyUpgradeCommand(client: client)
            }
            guard clientSnap.desktopApp != nil else { return .showError(.appNotInstalled(client: client)) }
            let targetID = resolvedThemeID(preferredThemeID)
            switch clientSnap.processState {
            case .appNotInstalled:
                return .showError(.appNotInstalled(client: client))
            case .runningReader:
                return .activateDesktopApp(client: client)
            case .runningNative:
                if clientSnap.readerSupported {
                    return .requestConfirmation(
                        .restartNativeToReader(
                            client: client,
                            targetThemeID: targetID,
                            targetThemeDisplayName: displayName(targetID)
                        )
                    )
                }
                return .activateDesktopApp(client: client)
            case .notRunning:
                if defaultLaunchMode(client) == .reader && clientSnap.readerSupported {
                    return .startReader(client: client, themeID: targetID)
                }
                return .launchNative(client: client)
            }
        }
    }
}

enum CodexReaderThemeResolver {
    static let builtInOrder: [String] = [
        "misty-jiangnan",
        "spring-breeze",
        "changan-drums",
        "pine-dew",
        "violet-stars",
        "silent-snow",
        "begonia-letter"
    ]
    static let defaultThemeID = "pine-dew"
    /// Bundled in every released version of `@easyuseai/codex-md-reader` (0.1.0 through 0.3.0+).
    static let universalFallbackThemeID = "misty-jiangnan"
    static let maximumThemeFileBytes = 256 * 1024
    static let maximumThemeCount = 128

    private static let fallbackSyntaxKeyword = CodexReaderRGB.parse(hex: "#ff87b7")!
    private static let fallbackSyntaxCall = CodexReaderRGB.parse(hex: "#84c5ff")!
    private static let fallbackSyntaxString = CodexReaderRGB.parse(hex: "#9edba7")!
    private static let fallbackSyntaxComment = CodexReaderRGB.parse(hex: "#97a4b6")!
    private static let fallbackCodeBg = CodexReaderRGB.parse(hex: "#1c1c1e")!
    private static let fallbackCodeFg = CodexReaderRGB.parse(hex: "#ebebf0")!
    private static let fallbackQuoteLightBg = CodexReaderRGB.parse(hex: "#f1f2f4")!
    private static let fallbackQuoteDarkBg = CodexReaderRGB.parse(hex: "#29292d")!
    private static let fallbackQuoteLightFg = CodexReaderRGB.parse(hex: "#48484f")!
    private static let fallbackQuoteDarkFg = CodexReaderRGB.parse(hex: "#d1d1d6")!
    private static let fallbackInlineLightBg = CodexReaderRGB.parse(hex: "#ededf0")!
    private static let fallbackInlineDarkBg = CodexReaderRGB.parse(hex: "#161618")!

    static func parseActiveThemeIDOptional(fromReaderCSSFirstLine line: String?) -> String? {
        guard let line else { return nil }
        let segments = line.components(separatedBy: " | ")
        guard segments.count >= 3 else { return nil }
        let candidate = segments[segments.count - 2].trimmingCharacters(in: .whitespacesAndNewlines)
        return isValidThemeID(candidate) ? candidate : nil
    }

    static func parseActiveThemeID(fromReaderCSSFirstLine line: String?) -> String {
        parseActiveThemeIDOptional(fromReaderCSSFirstLine: line) ?? defaultThemeID
    }

    /// Resolves the effective active theme ID against the actually installed theme catalog so
    /// older `@easyuseai/codex-md-reader` versions (which lack `pine-dew`) never fall back to an
    /// unknown theme ID.
    static func resolveActiveThemeID(
        parsedHeaderID: String?,
        availableThemes: [CodexReaderTheme]
    ) -> String {
        let availableIDs = Set(availableThemes.map(\.id))
        if let parsedHeaderID, isValidThemeID(parsedHeaderID),
           availableIDs.isEmpty || availableIDs.contains(parsedHeaderID) {
            return parsedHeaderID
        }
        if !availableThemes.isEmpty {
            if availableIDs.contains(defaultThemeID) {
                return defaultThemeID
            }
            if availableIDs.contains(universalFallbackThemeID) {
                return universalFallbackThemeID
            }
            return availableThemes[0].id
        }
        return defaultThemeID
    }

    static func resolveTargetThemeID(
        requestedID: String?,
        fallbackActiveID: String,
        availableThemes: [CodexReaderTheme]
    ) -> String {
        guard !availableThemes.isEmpty else {
            if let requestedID, isValidThemeID(requestedID) {
                return requestedID
            }
            return fallbackActiveID
        }
        let availableIDs = Set(availableThemes.map(\.id))
        if let requestedID, availableIDs.contains(requestedID) {
            return requestedID
        }
        if availableIDs.contains(fallbackActiveID) {
            return fallbackActiveID
        }
        return resolveActiveThemeID(parsedHeaderID: nil, availableThemes: availableThemes)
    }

    static func isValidThemeID(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 64 else { return false }
        return id.range(of: "^[a-z][a-z0-9]*(-[a-z0-9]+)*$", options: .regularExpression) != nil
    }

    static func parseTheme(jsonData: Data, expectedID: String) -> CodexReaderTheme? {
        guard jsonData.count <= maximumThemeFileBytes,
              isValidThemeID(expectedID),
              let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let version = root["version"] as? Int, version == 1,
              let id = root["id"] as? String, id == expectedID,
              let zh = root["zh"] as? String, !zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let en = root["en"] as? String, !en.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let paletteDict = root["palette"] as? [String: Any] else {
            return nil
        }

        var palette: [String: (light: CodexReaderRGB, dark: CodexReaderRGB)] = [:]
        for (key, value) in paletteDict {
            guard let entry = value as? [String: Any],
                  let lightHex = entry["light"] as? String,
                  let darkHex = entry["dark"] as? String,
                  let lightRGB = CodexReaderRGB.parse(hex: lightHex),
                  let darkRGB = CodexReaderRGB.parse(hex: darkHex) else {
                continue
            }
            palette[key] = (lightRGB, darkRGB)
        }

        let requiredKeys = ["paper", "ink", "title", "muted", "accent", "rule"]
        guard requiredKeys.allSatisfy({ palette[$0] != nil }) else {
            return nil
        }

        let description = (root["description"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let tokenGroups = root["tokens"] as? [String: [String: Any]] ?? [:]

        let defaultTokenRaw: (String, String) -> Any? = { group, key in
            switch (group, key) {
            case ("text", "paper"): return "{palette.paper}"
            case ("text", "body"): return "{palette.ink}"
            case ("text", "heading"): return "{palette.title}"
            case ("text", "secondary"): return "{palette.muted}"
            case ("text", "list"): return "{text.body}"
            case ("text", "rule"): return "{palette.rule}"
            case ("links", "link"): return "{palette.accent}"
            case ("headings", "heading-mark"): return ["mix": "{links.link}", "percent": 22]
            case ("emphasis", "strong"): return "{text.heading}"
            case ("emphasis", "strong-mark"): return ["mix": "{links.link}", "percent": 16, "darkPercent": 24]
            case ("quote", "quote"): return ["light": "#48484f", "dark": "#d1d1d6"]
            case ("quote", "quote-bg"): return ["light": "#f1f2f4", "dark": "#29292d"]
            case ("inline", "inline"): return "{text.list}"
            case ("inline", "inline-bg"): return ["light": "#ededf0", "dark": "#161618"]
            case ("code", "code-bg"): return "#1c1c1e"
            case ("code", "code-fg"): return "#ebebf0"
            case ("syntax", "key"): return "#ff87b7"
            case ("syntax", "call"): return "#84c5ff"
            case ("syntax", "string"): return "#9edba7"
            case ("syntax", "comment"): return "#97a4b6"
            default: return nil
            }
        }

        let tokenLookup: (String, String) -> Any? = { group, key in
            if let override = tokenGroups[group]?[key] {
                return override
            }
            return defaultTokenRaw(group, key)
        }

        func buildPalette(isDark: Bool) -> CodexReaderThemePalette {
            let pick: (String) -> CodexReaderRGB = { key in
                let pair = palette[key]!
                return isDark ? pair.dark : pair.light
            }
            let paper = pick("paper")
            let ink = pick("ink")
            let title = pick("title")
            let muted = pick("muted")
            let accent = pick("accent")
            let rule = pick("rule")

            func resolve(_ group: String, _ key: String, fallback: CodexReaderRGB) -> CodexReaderRGB {
                resolveColor(
                    tokenLookup(group, key),
                    appearanceIsDark: isDark,
                    palette: palette,
                    tokenLookup: tokenLookup,
                    paper: paper
                ) ?? fallback
            }

            let resolvedPaper = resolve("text", "paper", fallback: paper)
            let resolvedInk = resolve("text", "body", fallback: ink)
            let resolvedTitle = resolve("text", "heading", fallback: title)
            let resolvedMuted = resolve("text", "secondary", fallback: muted)
            let resolvedAccent = resolve("links", "link", fallback: accent)
            let resolvedRule = resolve("text", "rule", fallback: rule)

            return CodexReaderThemePalette(
                paper: resolvedPaper,
                ink: resolvedInk,
                title: resolvedTitle,
                muted: resolvedMuted,
                accent: resolvedAccent,
                rule: resolvedRule,
                strong: resolve("emphasis", "strong", fallback: resolvedTitle),
                headingMark: resolve("headings", "heading-mark", fallback: resolvedAccent.blended(percent: 22, with: resolvedPaper)),
                strongMark: resolve("emphasis", "strong-mark", fallback: resolvedAccent.blended(percent: isDark ? 24 : 16, with: resolvedPaper)),
                quoteBackground: resolve("quote", "quote-bg", fallback: isDark ? fallbackQuoteDarkBg : fallbackQuoteLightBg),
                quoteText: resolve("quote", "quote", fallback: isDark ? fallbackQuoteDarkFg : fallbackQuoteLightFg),
                inlineBackground: resolve("inline", "inline-bg", fallback: isDark ? fallbackInlineDarkBg : fallbackInlineLightBg),
                inlineText: resolve("inline", "inline", fallback: resolvedInk),
                codeBackground: resolve("code", "code-bg", fallback: fallbackCodeBg),
                codeForeground: resolve("code", "code-fg", fallback: fallbackCodeFg),
                syntaxKeyword: resolve("syntax", "key", fallback: fallbackSyntaxKeyword),
                syntaxCall: resolve("syntax", "call", fallback: fallbackSyntaxCall),
                syntaxString: resolve("syntax", "string", fallback: fallbackSyntaxString),
                syntaxComment: resolve("syntax", "comment", fallback: fallbackSyntaxComment)
            )
        }

        let bodyFonts = (tokenGroups["typography"]?["body-font"] as? [String]) ?? ["PingFang SC", "system-ui", "sans-serif"]
        let headingFonts = (tokenGroups["headings"]?["heading-font"] as? [String]) ?? bodyFonts
        let fontSignature = (bodyFonts + headingFonts).joined(separator: " ").lowercased()
        let isSerif = fontSignature.contains("song") || fontSignature.contains("kai") || fontSignature.contains("serif")

        let builtInIndex = builtInOrder.firstIndex(of: id)
        let lightPalette = buildPalette(isDark: false)
        let darkPalette = buildPalette(isDark: true)

        return CodexReaderTheme(
            id: id,
            zhName: zh.trimmingCharacters(in: .whitespacesAndNewlines),
            enName: en.trimmingCharacters(in: .whitespacesAndNewlines),
            description: description,
            isBuiltIn: builtInIndex != nil,
            sortOrder: builtInIndex ?? 1000,
            bodyFontStack: bodyFonts,
            headingFontStack: headingFonts,
            isSerifBody: isSerif,
            coverArt: CodexReaderCoverArtSource.resolve(themeID: id, lightAccent: lightPalette.accent),
            light: lightPalette,
            dark: darkPalette
        )
    }

    static func resolveColor(
        _ raw: Any?,
        appearanceIsDark: Bool,
        palette: [String: (light: CodexReaderRGB, dark: CodexReaderRGB)],
        tokenLookup: (String, String) -> Any?,
        paper: CodexReaderRGB,
        visited: Set<String> = [],
        depth: Int = 0
    ) -> CodexReaderRGB? {
        guard depth < 8, let raw else { return nil }
        if let str = raw as? String {
            if let rgb = CodexReaderRGB.parse(hex: str) {
                return rgb
            }
            guard str.hasPrefix("{"), str.hasSuffix("}") else { return nil }
            let ref = String(str.dropFirst().dropLast())
            guard !visited.contains(ref) else { return nil }
            let parts = ref.split(separator: ".", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            if parts[0] == "palette", let entry = palette[parts[1]] {
                return appearanceIsDark ? entry.dark : entry.light
            }
            var nextVisited = visited
            nextVisited.insert(ref)
            return resolveColor(
                tokenLookup(parts[0], parts[1]),
                appearanceIsDark: appearanceIsDark,
                palette: palette,
                tokenLookup: tokenLookup,
                paper: paper,
                visited: nextVisited,
                depth: depth + 1
            )
        }
        if let dict = raw as? [String: Any] {
            if let lightHex = dict["light"] as? String,
               let darkHex = dict["dark"] as? String {
                return CodexReaderRGB.parse(hex: appearanceIsDark ? darkHex : lightHex)
            }
            if let mixRef = dict["mix"] as? String,
               let percent = dict["percent"] as? Int {
                let effectivePercent = appearanceIsDark ? (dict["darkPercent"] as? Int ?? percent) : percent
                guard let base = resolveColor(
                    mixRef,
                    appearanceIsDark: appearanceIsDark,
                    palette: palette,
                    tokenLookup: tokenLookup,
                    paper: paper,
                    visited: visited,
                    depth: depth + 1
                ) else {
                    return nil
                }
                let partner: CodexReaderRGB
                if let withRef = dict["with"] as? String,
                   let resolvedPartner = resolveColor(
                    withRef,
                    appearanceIsDark: appearanceIsDark,
                    palette: palette,
                    tokenLookup: tokenLookup,
                    paper: paper,
                    visited: visited,
                    depth: depth + 1
                   ) {
                    partner = resolvedPartner
                } else {
                    partner = paper
                }
                return base.blended(percent: effectivePercent, with: partner)
            }
        }
        return nil
    }

    static func sortThemes(_ themes: [CodexReaderTheme]) -> [CodexReaderTheme] {
        themes.sorted { lhs, rhs in
            if lhs.sortOrder != rhs.sortOrder {
                return lhs.sortOrder < rhs.sortOrder
            }
            return lhs.id < rhs.id
        }
    }
}
