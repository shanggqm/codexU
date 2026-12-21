import AppKit
import Darwin
import Foundation

enum ExternalInstallableTool: Equatable {
    case antigravityCLI
    case codexReader(isUpgrade: Bool, currentVersion: String?)

    var commandString: String {
        switch self {
        case .antigravityCLI:
            return ExternalToolInstallService.agyCLIInstallCommand
        case .codexReader:
            return CodexReaderLocator.installCommand
        }
    }

    var slug: String {
        switch self {
        case .antigravityCLI:
            return "agy-cli"
        case .codexReader(let isUpgrade, _):
            return isUpgrade ? "codex-reader-upgrade" : "codex-reader-install"
        }
    }

    var sessionKey: String {
        switch self {
        case .antigravityCLI:
            return "agy-cli"
        case .codexReader(let isUpgrade, _):
            return isUpgrade
                ? "codex-reader-upgrade:\(CodexReaderLocator.recommendedVersion)"
                : "codex-reader-install"
        }
    }

    var recheckKind: ExternalToolRecheckKind {
        switch self {
        case .antigravityCLI:
            return .antigravityCLI
        case .codexReader:
            return .codexReader
        }
    }
}

enum ExternalToolRecheckKind: Hashable {
    case antigravityCLI
    case codexReader
}

struct ExternalToolAuthPromptRequest {
    let id = UUID()
    let tool: ExternalInstallableTool
    let language: WidgetLanguage
    let isAutomatic: Bool
    let defaults: UserDefaults
    let onCopiedCommand: (() -> Void)?
    let onLaunchedTerminal: (() -> Void)?
}

enum ExternalToolInstallPromptOutcome: Equatable {
    case presented
    case launchedTerminal
    case copiedCommand
    case dismissed
    case suppressed
    case failed(String)
}

/// Unified user-authorized macOS installer/upgrader for external CLI dependencies (`agy` CLI and
/// `@easyuseai/codex-md-reader`). Never installs silently without explicit user consent, presents
/// a Liquid Glass authorization window matching `AppUpdatePromptView`, and executes via a
/// self-deleting `0700` `.command` script in `Terminal.app` so user shell proxies, nvm/Homebrew
/// PATHs, sudo prompts, and interactive OAuth logins work transparently with zero Automation TCC prompts.
enum ExternalToolInstallService {
    static let agyCLIInstallCommand = "curl -fsSL https://antigravity.google/cli/install.sh | bash"

    /// Registered by `AppDelegate` on launch to display the Liquid Glass `ExternalToolAuthPromptView` window.
    static var liquidGlassPresenter: ((ExternalToolAuthPromptRequest) -> Void)?

    private static let suppressAgyKey = "codexU.suppressAgyCLIInstallPrompt"
    private static let suppressReaderKey = "codexU.suppressCodexReaderInstallPrompt"

    private static let stateLock = NSLock()
    private static var promptedKeysThisSession = Set<String>()
    private static var pendingRechecks = Set<ExternalToolRecheckKind>()
    private static var isPromptOpen = false

    static func isSuppressed(
        for tool: ExternalInstallableTool,
        defaults: UserDefaults = .standard
    ) -> Bool {
        switch tool {
        case .antigravityCLI:
            return defaults.bool(forKey: suppressAgyKey)
        case .codexReader(let isUpgrade, _):
            guard let stored = defaults.string(forKey: suppressReaderKey) else { return false }
            let expected = isUpgrade
                ? "upgrade:\(CodexReaderLocator.recommendedVersion)"
                : "install"
            return stored == expected
        }
    }

    static func setSuppressed(
        _ suppressed: Bool,
        for tool: ExternalInstallableTool,
        defaults: UserDefaults = .standard
    ) {
        switch tool {
        case .antigravityCLI:
            defaults.set(suppressed, forKey: suppressAgyKey)
        case .codexReader(let isUpgrade, _):
            if suppressed {
                let value = isUpgrade
                    ? "upgrade:\(CodexReaderLocator.recommendedVersion)"
                    : "install"
                defaults.set(value, forKey: suppressReaderKey)
            } else {
                defaults.removeObject(forKey: suppressReaderKey)
            }
        }
    }

    static func shouldShowAutomaticPrompt(
        for tool: ExternalInstallableTool,
        defaults: UserDefaults = .standard
    ) -> Bool {
        guard !isSuppressed(for: tool, defaults: defaults) else { return false }
        return stateLock.withLock {
            !promptedKeysThisSession.contains(tool.sessionKey) && !isPromptOpen
        }
    }

    static func markPromptClosed() {
        stateLock.withLock {
            isPromptOpen = false
        }
    }

    static func markAutomaticPromptShown(for tool: ExternalInstallableTool) {
        stateLock.withLock {
            _ = promptedKeysThisSession.insert(tool.sessionKey)
        }
    }

    static func markPendingRecheck(_ kind: ExternalToolRecheckKind) {
        stateLock.withLock {
            _ = pendingRechecks.insert(kind)
        }
    }

    static func consumePendingRecheck(_ kind: ExternalToolRecheckKind) -> Bool {
        stateLock.withLock {
            pendingRechecks.remove(kind) != nil
        }
    }

    static func resetSessionStateForTests() {
        stateLock.withLock {
            promptedKeysThisSession.removeAll()
            pendingRechecks.removeAll()
            isPromptOpen = false
        }
    }

    static func launchAuthorizedInTerminal(tool: ExternalInstallableTool) throws {
        try launchInTerminal(tool: tool)
        markPendingRecheck(tool.recheckKind)
    }

    /// Shows an automatic first-entry prompt (at most once per session, respecting "Don't ask again").
    @discardableResult
    static func promptIfNeeded(
        tool: ExternalInstallableTool,
        language: WidgetLanguage,
        defaults: UserDefaults = .standard,
        onCopiedCommand: (() -> Void)? = nil,
        onLaunchedTerminal: (() -> Void)? = nil
    ) -> ExternalToolInstallPromptOutcome {
        guard shouldShowAutomaticPrompt(for: tool, defaults: defaults) else {
            return .suppressed
        }
        markAutomaticPromptShown(for: tool)
        return presentAuthorizationPrompt(
            tool: tool,
            language: language,
            isAutomatic: true,
            defaults: defaults,
            onCopiedCommand: onCopiedCommand,
            onLaunchedTerminal: onLaunchedTerminal
        )
    }

    /// Shows an explicit user-triggered authorization dialog (ignores session/suppression flags).
    @discardableResult
    static func promptExplicit(
        tool: ExternalInstallableTool,
        language: WidgetLanguage,
        defaults: UserDefaults = .standard,
        onCopiedCommand: (() -> Void)? = nil,
        onLaunchedTerminal: (() -> Void)? = nil
    ) -> ExternalToolInstallPromptOutcome {
        presentAuthorizationPrompt(
            tool: tool,
            language: language,
            isAutomatic: false,
            defaults: defaults,
            onCopiedCommand: onCopiedCommand,
            onLaunchedTerminal: onLaunchedTerminal
        )
    }

    private static func presentAuthorizationPrompt(
        tool: ExternalInstallableTool,
        language: WidgetLanguage,
        isAutomatic: Bool,
        defaults: UserDefaults,
        onCopiedCommand: (() -> Void)?,
        onLaunchedTerminal: (() -> Void)?
    ) -> ExternalToolInstallPromptOutcome {
        dispatchPrecondition(condition: .onQueue(.main))
        let canStart = stateLock.withLock { () -> Bool in
            guard !isPromptOpen else { return false }
            isPromptOpen = true
            return true
        }
        guard canStart else { return .suppressed }

        let request = ExternalToolAuthPromptRequest(
            tool: tool,
            language: language,
            isAutomatic: isAutomatic,
            defaults: defaults,
            onCopiedCommand: onCopiedCommand,
            onLaunchedTerminal: onLaunchedTerminal
        )

        if let liquidGlassPresenter {
            liquidGlassPresenter(request)
            return .presented
        }

        // Headless fallback if invoked before AppDelegate finishes registering the Liquid Glass window.
        stateLock.withLock { isPromptOpen = false }
        copyToPasteboard(tool.commandString)
        onCopiedCommand?()
        return .copiedCommand
    }

    static func copyToPasteboard(_ command: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(command, forType: .string)
    }

    static func renderTerminalScript(for tool: ExternalInstallableTool) -> String {
        switch tool {
        case .antigravityCLI:
            return """
            #!/bin/zsh
            trap 'rm -f "$0"' EXIT
            [ -f "$HOME/.zprofile" ] && source "$HOME/.zprofile" 2>/dev/null || true
            [ -f "$HOME/.zshrc" ] && source "$HOME/.zshrc" 2>/dev/null || true
            export PATH="$HOME/.gemini/bin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

            echo ""
            echo "==> codexU: Installing Google Antigravity CLI (agy)"
            echo "    \(agyCLIInstallCommand)"
            echo ""
            \(agyCLIInstallCommand)
            install_rc=$?
            if [ $install_rc -ne 0 ]; then
              echo ""
              echo "[!] agy CLI 安装失败（退出码 $install_rc）。请检查网络或代理设置后重试。"
              exit $install_rc
            fi

            AGY_BIN=""
            for candidate in "$HOME/.gemini/bin/agy" "$HOME/.local/bin/agy" "/opt/homebrew/bin/agy" "/usr/local/bin/agy" "$(command -v agy 2>/dev/null)"; do
              if [ -n "$candidate" ] && [ -x "$candidate" ]; then
                AGY_BIN="$candidate"
                break
              fi
            done

            echo ""
            if [ -n "$AGY_BIN" ]; then
              echo "==> 安装成功：$AGY_BIN"
              echo "==> 正在启动 agy 完成 Google 账号登录（登录后切回 codexU 即可自动读取 5h / 7d 配额）..."
              echo ""
              "$AGY_BIN"
            else
              echo "==> 安装脚本已执行完成。请运行一次 agy 完成登录，然后切回 codexU 刷新。"
            fi
            """

        case let .codexReader(isUpgrade, _):
            let verb = isUpgrade ? "Upgrading" : "Installing"
            return """
            #!/bin/zsh
            trap 'rm -f "$0"' EXIT
            [ -f "$HOME/.zprofile" ] && source "$HOME/.zprofile" 2>/dev/null || true
            [ -f "$HOME/.zshrc" ] && source "$HOME/.zshrc" 2>/dev/null || true
            export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.volta/bin:$HOME/.fnm/current/bin:$HOME/.asdf/shims:$HOME/.local/share/mise/shims:$PATH"
            if [ -s "$HOME/.nvm/nvm.sh" ]; then
              source "$HOME/.nvm/nvm.sh" 2>/dev/null || true
            fi

            echo ""
            echo "==> codexU: \(verb) @easyuseai/codex-md-reader"
            echo "    \(CodexReaderLocator.installCommand)"
            echo ""
            if ! command -v npm >/dev/null 2>&1; then
              echo "[!] 未检测到 npm（Node.js）。请先安装 Node.js（例如 brew install node 或访问 https://nodejs.org），然后运行："
              echo "    \(CodexReaderLocator.installCommand)"
              exit 1
            fi

            \(CodexReaderLocator.installCommand)
            install_rc=$?
            if [ $install_rc -ne 0 ]; then
              echo ""
              echo "[!] npm 全局安装失败（退出码 $install_rc）。如遇目录权限错误，可使用 sudo 或 nvm/Homebrew Node 重试。"
              exit $install_rc
            fi

            echo ""
            if command -v cmr >/dev/null 2>&1; then
              echo "==> 安装完成，当前版本："
              cmr --version 2>/dev/null || true
            else
              echo "==> 安装完成！"
            fi
            echo "==> 切回 codexU 后会自动识别最新版本（启动阅读模式时将自动同步更新本地 Reader 运行时）。"
            """
        }
    }

    static func writeTemporaryCommandScript(
        for tool: ExternalInstallableTool,
        directory: URL = FileManager.default.temporaryDirectory
    ) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileName = "codexU-\(tool.slug)-\(UUID().uuidString.prefix(8)).command"
        let scriptURL = directory.appendingPathComponent(fileName)
        let content = renderTerminalScript(for: tool)
        let bytes = Array(content.utf8)

        let fd = Darwin.open(scriptURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o700)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        defer { Darwin.close(fd) }

        var written = 0
        while written < bytes.count {
            let count = bytes.withUnsafeBytes { buf in
                Darwin.write(fd, buf.baseAddress!.advanced(by: written), bytes.count - written)
            }
            if count < 0 {
                if errno == EINTR { continue }
                _ = Darwin.unlink(scriptURL.path)
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            written += count
        }
        guard Darwin.fchmod(fd, 0o700) == 0 else {
            _ = Darwin.unlink(scriptURL.path)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        return scriptURL
    }

    private static func launchInTerminal(tool: ExternalInstallableTool) throws {
        let scriptURL = try writeTemporaryCommandScript(for: tool)
        let terminalURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
            ?? URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open([scriptURL], withApplicationAt: terminalURL, configuration: config) { _, error in
            if error != nil {
                try? FileManager.default.removeItem(at: scriptURL)
            }
        }
    }
}
