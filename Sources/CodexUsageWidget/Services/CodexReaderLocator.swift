import AppKit
import Darwin
import Foundation

struct CodexReaderReceipt: Equatable, Sendable {
    let name: String
    let version: String
    let format: Int
}

struct CodexReaderThemeCatalogLoadResult: Equatable, Sendable {
    let themes: [CodexReaderTheme]
    let skippedInvalidCount: Int
}

struct CodexReaderLocator {
    static let codexBundleIdentifier = CodexReaderClient.codex.bundleIdentifier
    static let antigravityBundleIdentifier = CodexReaderClient.antigravity.bundleIdentifier
    static let minimumAntigravityReaderVersion = "0.3.0"
    static let minimumWebEditorVersion = "0.3.0"
    static let recommendedVersion = "0.3.1"
    static let installCommand = "npm install -g @easyuseai/codex-md-reader@latest"

    let homeDirectory: URL
    let systemApplicationsDirectory: URL
    let environment: [String: String]
    let fileManager: FileManager
    private let workspaceAppLookup: (CodexReaderClient) -> URL?
    private let shellLookup: () -> URL?

    init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemApplicationsDirectory: URL = URL(fileURLWithPath: "/Applications", isDirectory: true),
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default,
        workspaceAppLookup: ((CodexReaderClient) -> URL?)? = nil,
        shellLookup: (() -> URL?)? = nil
    ) {
        self.homeDirectory = homeDirectory
        self.systemApplicationsDirectory = systemApplicationsDirectory
        self.environment = environment
        self.fileManager = fileManager
        self.workspaceAppLookup = workspaceAppLookup ?? { client in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: client.bundleIdentifier)
        }
        self.shellLookup = shellLookup ?? {
            Self.defaultShellCLILookup(homeDirectory: homeDirectory)
        }
    }

    var readerRootURL: URL {
        homeDirectory.appendingPathComponent("Applications/Codex Reader", isDirectory: true)
    }

    var runtimeDirectoryURL: URL {
        readerRootURL.appendingPathComponent(".reader", isDirectory: true)
    }

    var readerLogURL: URL {
        logURL(for: .codex)
    }

    func logURL(for client: CodexReaderClient) -> URL {
        runtimeDirectoryURL.appendingPathComponent(client.logFileName)
    }

    func locateDesktopApp(for client: CodexReaderClient = .codex) -> CodexDesktopAppInfo? {
        var candidates: [URL] = []
        if let envPath = environment[client.envAppPathKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envPath.isEmpty {
            candidates.append(URL(fileURLWithPath: envPath))
        }
        let savedAppPathURL = runtimeDirectoryURL.appendingPathComponent(client.savedPathFileName)
        if let saved = try? readRegularUTF8File(at: savedAppPathURL, maxBytes: 4096)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !saved.isEmpty {
            candidates.append(URL(fileURLWithPath: saved))
        }
        if let workspaceApp = workspaceAppLookup(client) {
            candidates.append(workspaceApp)
        }
        for appName in client.appFileNames {
            candidates.append(systemApplicationsDirectory.appendingPathComponent(appName))
        }
        for appName in client.appFileNames {
            candidates.append(homeDirectory.appendingPathComponent("Applications/\(appName)"))
        }

        var seen = Set<String>()
        for url in candidates {
            let key = url.standardizedFileURL.path
            guard seen.insert(key).inserted else { continue }
            guard let bundle = Bundle(url: url),
                  bundle.bundleIdentifier == client.bundleIdentifier,
                  let executableURL = bundle.executableURL,
                  fileManager.isExecutableFile(atPath: executableURL.path) else {
                continue
            }
            let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            return CodexDesktopAppInfo(
                bundleURL: url,
                executableURL: executableURL,
                displayName: displayName
            )
        }
        return nil
    }

    func locateAllDesktopApps() -> [CodexReaderClient: CodexDesktopAppInfo] {
        var result: [CodexReaderClient: CodexDesktopAppInfo] = [:]
        for client in CodexReaderClient.allCases {
            if let info = locateDesktopApp(for: client) {
                result[client] = info
            }
        }
        return result
    }

    func locateInstallation(
        desktopApp: CodexDesktopAppInfo?,
        allowShellFallback: Bool = true
    ) -> CodexReaderInstallation {
        let readerScript = readerRootURL.appendingPathComponent("reader")
        let receiptURL = readerRootURL.appendingPathComponent(".codex-reader.json")
        let cliInRuntime = runtimeDirectoryURL.appendingPathComponent("cli.mjs")

        if isExecutableRegularFile(readerScript),
           isRegularFile(cliInRuntime),
           let receipt = readReceipt(at: receiptURL) {
            let swatches = readerRootURL.appendingPathComponent("主题色谱.html")
            let runtimeSupportsAntigravity = directorySupportsAntigravity(
                runtimeDirectoryURL,
                version: receipt.version
            )
            let runtimeSupportsWebEditor = directorySupportsWebEditor(
                runtimeDirectoryURL,
                version: receipt.version
            )
            var newerCLI: URL?
            var newerNode: URL?
            var newerVersion: String?
            var newerSupportsAntigravity = false
            var newerSupportsWebEditor = false
            // Already initialized: only run fast static path scan for upgrades, never spawn a login shell.
            if let global = locateGlobalCLIAndNode(desktopApp: desktopApp, allowShellFallback: false),
               let globalVersion = global.version,
               Self.compareSemver(globalVersion, receipt.version) > 0 {
                newerCLI = global.cliURL
                newerNode = global.nodeURL
                newerVersion = globalVersion
                newerSupportsAntigravity = global.supportsAntigravity
                newerSupportsWebEditor = global.supportsWebEditor
            }
            return .initialized(
                readerScriptURL: readerScript,
                runtimeDirectoryURL: runtimeDirectoryURL,
                swatchesHTMLURL: isRegularFile(swatches) ? swatches : nil,
                version: receipt.version,
                supportsAntigravity: runtimeSupportsAntigravity,
                supportsWebEditor: runtimeSupportsWebEditor,
                newerGlobalCLIURL: newerCLI,
                newerGlobalNodeURL: newerNode,
                newerGlobalVersion: newerVersion,
                newerGlobalSupportsAntigravity: newerSupportsAntigravity,
                newerGlobalSupportsWebEditor: newerSupportsWebEditor
            )
        }

        if let global = locateGlobalCLIAndNode(desktopApp: desktopApp, allowShellFallback: allowShellFallback) {
            return .globalCLIOnly(
                cliURL: global.cliURL,
                nodeURL: global.nodeURL,
                packageDirectoryURL: global.packageDirectoryURL,
                version: global.version,
                supportsAntigravity: global.supportsAntigravity,
                supportsWebEditor: global.supportsWebEditor
            )
        }

        return .unavailable
    }

    func readRawActiveThemeID(installation: CodexReaderInstallation) -> String? {
        guard case let .initialized(_, runtimeDir, _, _, _, _, _, _, _, _, _) = installation else {
            return nil
        }
        let cssURL = runtimeDir.appendingPathComponent("reader.css")
        guard let head = try? readRegularFilePrefixUTF8(at: cssURL, maxBytes: 512) else {
            return nil
        }
        let firstLine = head.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)
        return CodexReaderThemeResolver.parseActiveThemeIDOptional(fromReaderCSSFirstLine: firstLine)
    }

    func readActiveThemeID(
        installation: CodexReaderInstallation,
        availableThemes: [CodexReaderTheme] = []
    ) -> String {
        CodexReaderThemeResolver.resolveActiveThemeID(
            parsedHeaderID: readRawActiveThemeID(installation: installation),
            availableThemes: availableThemes
        )
    }

    func hasThemeFile(id: String, in installation: CodexReaderInstallation) -> Bool {
        guard CodexReaderThemeResolver.isValidThemeID(id),
              let baseDir = installation.assetsBaseDirectoryURL else {
            return false
        }
        let themeURL = baseDir
            .appendingPathComponent("themes", isDirectory: true)
            .appendingPathComponent("\(id).json")
        return isRegularFile(themeURL)
    }

    func isAntigravityAwaitingLogin() -> Bool {
        let logFile = logURL(for: .antigravity)
        guard let text = try? readRegularFileTailUTF8(at: logFile, maxBytes: 8 * 1024),
              !text.isEmpty,
              let waitRange = text.range(of: "等待登录", options: .backwards) else {
            return false
        }
        if let loadedRange = text.range(of: "已加载 reader.css", options: .backwards),
           loadedRange.lowerBound > waitRange.lowerBound {
            return false
        }
        return true
    }

    func loadThemeCatalog(installation: CodexReaderInstallation) -> CodexReaderThemeCatalogLoadResult {
        guard let baseDir = installation.assetsBaseDirectoryURL else {
            return CodexReaderThemeCatalogLoadResult(themes: [], skippedInvalidCount: 0)
        }
        let themesDir = baseDir.appendingPathComponent("themes", isDirectory: true)
        guard let entries = try? fileManager.contentsOfDirectory(
            at: themesDir,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return CodexReaderThemeCatalogLoadResult(themes: [], skippedInvalidCount: 0)
        }

        let jsonFiles = entries
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .prefix(CodexReaderThemeResolver.maximumThemeCount)

        var parsed: [CodexReaderTheme] = []
        var skipped = 0
        for fileURL in jsonFiles {
            let expectedID = fileURL.deletingPathExtension().lastPathComponent
            guard let data = try? readRegularFileData(at: fileURL, maxBytes: CodexReaderThemeResolver.maximumThemeFileBytes),
                  let theme = CodexReaderThemeResolver.parseTheme(jsonData: data, expectedID: expectedID) else {
                skipped += 1
                continue
            }
            parsed.append(theme)
        }

        return CodexReaderThemeCatalogLoadResult(
            themes: CodexReaderThemeResolver.sortThemes(parsed),
            skippedInvalidCount: skipped
        )
    }

    func locateNodeExecutable(desktopApp: CodexDesktopAppInfo?, preferredBinDir: URL?) -> URL? {
        var candidates: [URL] = []
        if let app = desktopApp {
            candidates.append(app.bundleURL.appendingPathComponent("Contents/Resources/node"))
        }
        let savedNodePath = runtimeDirectoryURL.appendingPathComponent("node-path")
        if let saved = try? readRegularUTF8File(at: savedNodePath, maxBytes: 4096)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !saved.isEmpty {
            candidates.append(URL(fileURLWithPath: saved))
        }
        if let preferredBinDir {
            candidates.append(preferredBinDir.appendingPathComponent("node"))
        }
        if let pathEnv = environment["PATH"] {
            for dir in pathEnv.split(separator: ":").map(String.init) where !dir.isEmpty {
                candidates.append(URL(fileURLWithPath: dir).appendingPathComponent("node"))
            }
        }
        candidates.append(contentsOf: [
            URL(fileURLWithPath: "/opt/homebrew/bin/node"),
            URL(fileURLWithPath: "/usr/local/bin/node")
        ])

        var seen = Set<String>()
        for url in candidates {
            let path = url.standardizedFileURL.path
            guard seen.insert(path).inserted else { continue }
            if fileManager.isExecutableFile(atPath: path) {
                return url
            }
        }
        return nil
    }

    func readRegularUTF8File(at url: URL, maxBytes: Int) throws -> String? {
        guard let data = try readRegularFileData(at: url, maxBytes: maxBytes) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// Reads up to `maxBytes` from the beginning of a regular file without rejecting files whose
    /// total size exceeds `maxBytes` (bounded by `maximumFileBytes`).
    func readRegularFilePrefixUTF8(
        at url: URL,
        maxBytes: Int,
        maximumFileBytes: Int64 = 2 * 1024 * 1024
    ) throws -> String? {
        guard maxBytes > 0 else { return nil }
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            if errno == ENOENT || errno == ELOOP || errno == ENOTDIR {
                return nil
            }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { Darwin.close(fd) }

        var st = stat()
        guard Darwin.fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size >= 0,
              st.st_size <= maximumFileBytes else {
            return nil
        }

        let targetBytes = min(Int(st.st_size), maxBytes)
        guard targetBytes > 0 else { return "" }
        let data = try readBoundedFD(fd, targetBytes: targetBytes)
        return String(decoding: data, as: UTF8.self)
    }

    /// Reads up to `maxBytes` from the tail of a regular file (bounded by `maximumFileBytes`).
    func readRegularFileTailUTF8(
        at url: URL,
        maxBytes: Int,
        maximumFileBytes: Int64 = 4 * 1024 * 1024
    ) throws -> String? {
        guard maxBytes > 0 else { return nil }
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            if errno == ENOENT || errno == ELOOP || errno == ENOTDIR {
                return nil
            }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { Darwin.close(fd) }

        var st = stat()
        guard Darwin.fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size >= 0,
              st.st_size <= maximumFileBytes else {
            return nil
        }

        if st.st_size > Int64(maxBytes) {
            let offset = st.st_size - Int64(maxBytes)
            guard Darwin.lseek(fd, offset, SEEK_SET) == offset else {
                return nil
            }
        }
        let targetBytes = min(Int(st.st_size), maxBytes)
        guard targetBytes > 0 else { return "" }
        let data = try readBoundedFD(fd, targetBytes: targetBytes)
        return String(decoding: data, as: UTF8.self)
    }

    private func readBoundedFD(_ fd: Int32, targetBytes: Int) throws -> Data {
        var data = Data()
        data.reserveCapacity(targetBytes)
        let chunkSize = min(max(targetBytes, 1), 16 * 1024)
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        while data.count < targetBytes {
            let remaining = targetBytes - data.count
            let count = buffer.withUnsafeMutableBytes { ptr in
                Darwin.read(fd, ptr.baseAddress, min(ptr.count, remaining))
            }
            if count > 0 {
                data.append(buffer, count: count)
                continue
            }
            if count == 0 {
                break
            }
            if errno == EINTR {
                continue
            }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return data
    }

    func readRegularFileData(at url: URL, maxBytes: Int) throws -> Data? {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            if errno == ENOENT || errno == ELOOP || errno == ENOTDIR {
                return nil
            }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { Darwin.close(fd) }

        var st = stat()
        guard Darwin.fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size >= 0,
              st.st_size <= Int64(maxBytes) else {
            return nil
        }

        return try readBoundedFD(fd, targetBytes: Int(st.st_size))
    }

    private struct GlobalCLIDiscovery {
        let cliURL: URL
        let nodeURL: URL
        let packageDirectoryURL: URL
        let version: String?
        let supportsAntigravity: Bool
        let supportsWebEditor: Bool
    }

    private func directorySupportsAntigravity(_ directory: URL, version: String?) -> Bool {
        if isRegularFile(directory.appendingPathComponent("antigravity.mjs")) {
            return true
        }
        if let version, Self.compareSemver(version, Self.minimumAntigravityReaderVersion) >= 0 {
            return true
        }
        return false
    }

    private func directorySupportsWebEditor(_ directory: URL, version: String?) -> Bool {
        if isRegularFile(directory.appendingPathComponent("editor-server.mjs")) {
            return true
        }
        if let version, Self.compareSemver(version, Self.minimumWebEditorVersion) >= 0 {
            return true
        }
        return false
    }

    private func locateGlobalCLIAndNode(
        desktopApp: CodexDesktopAppInfo?,
        allowShellFallback: Bool
    ) -> GlobalCLIDiscovery? {
        guard let cliEntry = locateGlobalCLIExecutable(allowShellFallback: allowShellFallback) else {
            return nil
        }
        let resolvedCLI = cliEntry.resolvingSymlinksInPath()
        guard isRegularFile(resolvedCLI) else {
            return nil
        }
        let packageDir = resolvedCLI.deletingLastPathComponent()
        guard isRegularFile(packageDir.appendingPathComponent("package.json")),
              let nodeURL = locateNodeExecutable(
                desktopApp: desktopApp,
                preferredBinDir: cliEntry.deletingLastPathComponent()
              ) else {
            return nil
        }
        let version = readPackageVersion(in: packageDir)
        let supportsAntigravity = directorySupportsAntigravity(packageDir, version: version)
        let supportsWebEditor = directorySupportsWebEditor(packageDir, version: version)
        return GlobalCLIDiscovery(
            cliURL: resolvedCLI,
            nodeURL: nodeURL,
            packageDirectoryURL: packageDir,
            version: version,
            supportsAntigravity: supportsAntigravity,
            supportsWebEditor: supportsWebEditor
        )
    }

    private func locateGlobalCLIExecutable(allowShellFallback: Bool) -> URL? {
        var dirs: [URL] = []
        if let pathEnv = environment["PATH"] {
            for component in pathEnv.split(separator: ":").map(String.init) where !component.isEmpty {
                dirs.append(URL(fileURLWithPath: component, isDirectory: true))
            }
        }
        dirs.append(contentsOf: [
            URL(fileURLWithPath: "/opt/homebrew/bin", isDirectory: true),
            URL(fileURLWithPath: "/usr/local/bin", isDirectory: true),
            homeDirectory.appendingPathComponent(".volta/bin", isDirectory: true),
            homeDirectory.appendingPathComponent(".asdf/shims", isDirectory: true),
            homeDirectory.appendingPathComponent(".local/share/mise/shims", isDirectory: true),
            homeDirectory.appendingPathComponent(".fnm/current/bin", isDirectory: true)
        ])

        let nvmRoot = homeDirectory.appendingPathComponent(".nvm/versions/node", isDirectory: true).resolvingSymlinksInPath()
        if let versions = try? fileManager.contentsOfDirectory(at: nvmRoot, includingPropertiesForKeys: nil) {
            let sorted = versions.sorted { Self.compareSemver($0.lastPathComponent, $1.lastPathComponent) > 0 }
            dirs.append(contentsOf: sorted.map { $0.appendingPathComponent("bin", isDirectory: true) })
        }

        var seen = Set<String>()
        for dir in dirs {
            let dirPath = dir.standardizedFileURL.path
            guard seen.insert(dirPath).inserted else { continue }
            for name in ["cmr", "codex-md-reader"] {
                let candidate = dir.appendingPathComponent(name)
                if fileManager.isExecutableFile(atPath: candidate.path) {
                    return candidate
                }
            }
        }

        if allowShellFallback, let fromShell = shellLookup(), fileManager.isExecutableFile(atPath: fromShell.path) {
            return fromShell
        }
        return nil
    }

    private func readReceipt(at url: URL) -> CodexReaderReceipt? {
        guard let data = try? readRegularFileData(at: url, maxBytes: 256 * 1024),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = json["name"] as? String,
              ["@easyuseai/codex-md-reader", "codex-md-reader"].contains(name),
              let version = json["version"] as? String,
              let format = json["format"] as? Int, format == 1,
              json["files"] is [String: Any] else {
            return nil
        }
        return CodexReaderReceipt(name: name, version: version, format: format)
    }

    private func readPackageVersion(in packageDir: URL) -> String? {
        let pkgURL = packageDir.appendingPathComponent("package.json")
        guard let data = try? readRegularFileData(at: pkgURL, maxBytes: 64 * 1024),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = json["name"] as? String,
              ["@easyuseai/codex-md-reader", "codex-md-reader"].contains(name),
              let version = json["version"] as? String else {
            return nil
        }
        return version
    }

    private func isRegularFile(_ url: URL) -> Bool {
        var st = stat()
        return Darwin.lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG
    }

    private func isExecutableRegularFile(_ url: URL) -> Bool {
        isRegularFile(url) && fileManager.isExecutableFile(atPath: url.path)
    }

    static func compareSemver(_ lhs: String, _ rhs: String) -> Int {
        func parts(_ value: String) -> [Int] {
            let trimmed = value.hasPrefix("v") || value.hasPrefix("V") ? String(value.dropFirst()) : value
            let core = trimmed.split(separator: "-", maxSplits: 1).first.map(String.init) ?? trimmed
            return core.split(separator: ".").map { Int($0) ?? 0 }
        }
        let a = parts(lhs)
        let b = parts(rhs)
        let count = max(a.count, b.count)
        for index in 0..<count {
            let av = index < a.count ? a[index] : 0
            let bv = index < b.count ? b[index] : 0
            if av != bv {
                return av < bv ? -1 : 1
            }
        }
        return 0
    }

    private static func defaultShellCLILookup(homeDirectory: URL) -> URL? {
        guard let result = try? BoundedPOSIXCommandRunner.run(
            executableURL: URL(fileURLWithPath: "/bin/zsh"),
            arguments: ["-lc", "command -v cmr || command -v codex-md-reader"],
            environment: ["HOME": homeDirectory.path, "USER": NSUserName(), "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"],
            workingDirectory: homeDirectory,
            timeoutSeconds: 2.0
        ), !result.timedOut, result.terminationStatus == 0 else {
            return nil
        }
        let firstLine = result.output
            .split(separator: "\n", maxSplits: 1)
            .first
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let firstLine, firstLine.hasPrefix("/") else {
            return nil
        }
        return URL(fileURLWithPath: firstLine)
    }
}
