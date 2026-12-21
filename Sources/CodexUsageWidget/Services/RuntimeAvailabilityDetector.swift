import Foundation

enum RuntimeAvailabilityDetector {
    /// Pure O(1) filesystem & executable existence check (no subprocess spawns, no network I/O).
    /// Local home directories are checked first to short-circuit before system/LaunchServices lookups.
    static func detect(
        homeDirectory: URL = RuntimeLoadContext.live().homeDirectory,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default,
        includeSystemInstallLocations: Bool? = nil,
        codexExecutableResolved: (() -> Bool)? = nil,
        antigravityExecutableResolved: (() -> Bool)? = nil
    ) -> [RuntimeScope] {
        let hasHomeOverride = !(environment["CODEXU_HOME_OVERRIDE"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty ?? true)
        let allowSystemPaths = includeSystemInstallLocations ?? !hasHomeOverride

        var detected: [RuntimeScope] = []
        if hasCodex(
            home: homeDirectory,
            fm: fileManager,
            allowSystemPaths: allowSystemPaths,
            executableCheck: codexExecutableResolved
        ) {
            detected.append(.codex)
        }
        if hasClaudeCode(
            home: homeDirectory,
            env: environment,
            fm: fileManager,
            allowSystemPaths: allowSystemPaths
        ) {
            detected.append(.claudeCode)
        }
        if hasAntigravity(
            home: homeDirectory,
            env: environment,
            fm: fileManager,
            allowSystemPaths: allowSystemPaths,
            executableCheck: antigravityExecutableResolved
        ) {
            detected.append(.antigravity)
        }

        let filters = environment["CODEXU_RUNTIME_FILTER"]?
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty } ?? []
        if !filters.isEmpty {
            detected = detected.filter { scope in
                filters.contains(scope.runtimeId) || filters.contains(scope.rawValue.lowercased())
            }
        }
        return detected
    }

    static func effectiveScopes(from detected: [RuntimeScope]) -> [RuntimeScope] {
        let ordered = RuntimeScope.allCases.filter { detected.contains($0) }
        return ordered.isEmpty ? [.codex] : ordered
    }

    private static func hasCodex(
        home: URL,
        fm: FileManager,
        allowSystemPaths: Bool,
        executableCheck: (() -> Bool)?
    ) -> Bool {
        let localPaths = [
            home.appendingPathComponent(".codex/state_5.sqlite").path,
            home.appendingPathComponent(".codex/sqlite/state_5.sqlite").path,
            home.appendingPathComponent(".codex/sessions").path,
            home.appendingPathComponent(".codex/auth.json").path,
            home.appendingPathComponent(".local/bin/codex").path,
            home.appendingPathComponent("Applications/Codex.app").path
        ]
        if localPaths.contains(where: { fm.fileExists(atPath: $0) || SymlinkSafeFileSystem.entryExistsOrIsSymlink(atPath: $0) }) {
            return true
        }
        if let executableCheck {
            return executableCheck()
        }
        guard allowSystemPaths else { return false }
        let fastSystemPaths = [
            "/Applications/Codex.app",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            "/usr/bin/codex"
        ]
        if fastSystemPaths.contains(where: { fm.fileExists(atPath: $0) }) {
            return true
        }
        return CodexExecutableLocator.resolve() != nil
    }

    private static func hasClaudeCode(
        home: URL,
        env: [String: String],
        fm: FileManager,
        allowSystemPaths: Bool
    ) -> Bool {
        let localPaths = [
            home.appendingPathComponent(".claude/projects").path,
            home.appendingPathComponent(".claude/stats-cache.json").path,
            home.appendingPathComponent(".claude/statusline-snapshot.json").path,
            home.appendingPathComponent(".claude.json").path
        ]
        if localPaths.contains(where: { fm.fileExists(atPath: $0) || SymlinkSafeFileSystem.entryExistsOrIsSymlink(atPath: $0) }) {
            return true
        }

        let localCLICandidates = [
            home.appendingPathComponent(".local/bin/claude").path,
            home.appendingPathComponent(".claude/local/claude").path
        ]
        if localCLICandidates.contains(where: { fm.isExecutableFile(atPath: $0) }) {
            return true
        }

        guard allowSystemPaths else { return false }
        var systemCLI: [String] = []
        if let pathEnv = env["PATH"] {
            for dir in pathEnv.split(separator: ":") where !dir.isEmpty {
                systemCLI.append(URL(fileURLWithPath: String(dir)).appendingPathComponent("claude").path)
            }
        }
        systemCLI.append(contentsOf: [
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude"
        ])
        return systemCLI.contains(where: { fm.isExecutableFile(atPath: $0) })
    }

    private static func hasAntigravity(
        home: URL,
        env: [String: String],
        fm: FileManager,
        allowSystemPaths: Bool,
        executableCheck: (() -> Bool)?
    ) -> Bool {
        if AntigravitySourceRoots.hasAnyConfiguredRootEntry(home: home)
            || !AntigravitySourceRoots.existingRoots(home: home).isEmpty {
            return true
        }
        let localAppPaths = [
            home.appendingPathComponent("Applications/Antigravity.app").path,
            home.appendingPathComponent("Library/Application Support/Antigravity").path
        ]
        if localAppPaths.contains(where: { fm.fileExists(atPath: $0) }) {
            return true
        }
        let localCLICandidates = [
            home.appendingPathComponent(".gemini/bin/agy").path,
            home.appendingPathComponent(".local/bin/agy").path
        ]
        if localCLICandidates.contains(where: { fm.isExecutableFile(atPath: $0) }) {
            return true
        }
        if let override = env["CODEXU_AGY_PATH_OVERRIDE"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty,
           fm.isExecutableFile(atPath: override) {
            return true
        }
        if let executableCheck {
            return executableCheck()
        }
        guard allowSystemPaths else { return false }
        if fm.fileExists(atPath: "/Applications/Antigravity.app") {
            return true
        }
        return AntigravityExecutableLocator.resolve(homeDirectory: home) != nil
    }
}
