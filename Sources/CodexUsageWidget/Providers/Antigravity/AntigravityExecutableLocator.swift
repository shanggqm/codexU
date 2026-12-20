import Darwin
import Foundation

struct AntigravityCLIInfo: Equatable {
    let executableURL: URL
    let version: String?

    func shortDisplayPath(homeDirectory: URL) -> String {
        let home = homeDirectory.standardizedFileURL.path
        let path = executableURL.standardizedFileURL.path
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    func formattedSettingsSummary(homeDirectory: URL) -> String {
        let shortPath = shortDisplayPath(homeDirectory: homeDirectory)
        if let version, !version.isEmpty {
            return "agy \(version) · \(shortPath)"
        }
        return "agy · \(shortPath)"
    }
}

enum AntigravityExecutableLocator {
    private static let maximumVersionFileBytes: Int64 = 4_096

    static func resolve(homeDirectory: URL) -> AntigravityCLIInfo? {
        let env = ProcessInfo.processInfo.environment
        var candidates: [URL] = []

        if let override = env["CODEXU_AGY_PATH_OVERRIDE"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            candidates.append(URL(fileURLWithPath: override))
        }
        candidates.append(homeDirectory.appendingPathComponent(".gemini/bin/agy"))
        if let pathEnv = env["PATH"] {
            for dir in pathEnv.split(separator: ":") where !dir.isEmpty {
                candidates.append(URL(fileURLWithPath: String(dir)).appendingPathComponent("agy"))
            }
        }
        candidates.append(contentsOf: [
            URL(fileURLWithPath: "/opt/homebrew/bin/agy"),
            URL(fileURLWithPath: "/usr/local/bin/agy"),
            homeDirectory.appendingPathComponent(".local/bin/agy")
        ])

        let fm = FileManager.default
        guard let matched = candidates.first(where: { url in
            let resolved = url.resolvingSymlinksInPath()
            let values = try? resolved.resourceValues(forKeys: [.isRegularFileKey])
            return values?.isRegularFile == true && fm.isExecutableFile(atPath: url.path)
        }) else {
            return nil
        }

        return AntigravityCLIInfo(
            executableURL: matched,
            version: readSidecarVersion(beside: matched)
        )
    }

    private static func readSidecarVersion(beside executable: URL) -> String? {
        let versionURL = executable.deletingLastPathComponent().appendingPathComponent("agy.version.json")
        let fd = Darwin.open(versionURL.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }

        var info = stat()
        guard fstat(fd, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size > 0,
              info.st_size <= maximumVersionFileBytes else {
            return nil
        }
        var buffer = [UInt8](repeating: 0, count: Int(info.st_size))
        let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress!, $0.count) }
        guard count > 0,
              let json = try? JSONSerialization.jsonObject(with: Data(buffer.prefix(count))) as? [String: Any] else {
            return nil
        }
        let rawVersion = (json["version"] as? String)
            ?? (json["cli_version"] as? String)
            ?? (json["cliVersion"] as? String)
        let trimmed = rawVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed?.isEmpty == false) ? trimmed : nil
    }
}
