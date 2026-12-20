import Darwin
import Foundation

enum AntigravityQuotaReadResult: Equatable {
    case available(primary: QuotaGroupSnapshot, allGroups: [QuotaGroupSnapshot], cli: AntigravityCLIInfo)
    case stale(primary: QuotaGroupSnapshot, allGroups: [QuotaGroupSnapshot], capturedAt: Date, cli: AntigravityCLIInfo)
    case noBucketsOnPlan(cli: AntigravityCLIInfo)
    case cliMissing
    case failed(cli: AntigravityCLIInfo, reason: String)
}

final class AntigravityQuotaReader {
    static let maximumOutputBytes = 512 * 1_024
    static let defaultTimeoutSeconds: TimeInterval = 15.0

    private struct InMemoryQuotaCache {
        let cliPath: String
        let primary: QuotaGroupSnapshot
        let allGroups: [QuotaGroupSnapshot]
        let capturedAt: Date
    }

    private static let cacheLock = NSLock()
    private static var lastSuccessfulQuota: InMemoryQuotaCache?

    static func resetSessionCache() {
        cacheLock.lock()
        lastSuccessfulQuota = nil
        cacheLock.unlock()
    }

    func read(
        context: RuntimeLoadContext,
        timeout: TimeInterval = defaultTimeoutSeconds,
        allowSessionStaleFallback: Bool = true
    ) -> AntigravityQuotaReadResult {
        guard let cli = AntigravityExecutableLocator.resolve(homeDirectory: context.homeDirectory) else {
            Self.clearSessionCache()
            return .cliMissing
        }

        let exec = runBounded(
            executable: cli.executableURL,
            arguments: ["usage", "--json"],
            timeout: timeout
        )
        if exec.timedOut {
            if allowSessionStaleFallback, let cached = Self.cachedQuota(matching: cli.executableURL.path) {
                return .stale(
                    primary: cached.primary,
                    allGroups: cached.allGroups,
                    capturedAt: cached.capturedAt,
                    cli: cli
                )
            }
            return .failed(cli: cli, reason: "agy usage 超时")
        }
        guard let data = exec.data else {
            Self.clearSessionCache()
            return .failed(cli: cli, reason: "agy usage 执行失败")
        }

        let parsed = Self.parseUsageJSON(data, cli: cli)
        switch parsed {
        case let .available(primary, allGroups, _):
            Self.storeSessionCache(InMemoryQuotaCache(
                cliPath: cli.executableURL.path,
                primary: primary,
                allGroups: allGroups,
                capturedAt: context.now
            ))
        case .noBucketsOnPlan, .cliMissing, .failed:
            Self.clearSessionCache()
        case .stale:
            break
        }
        return parsed
    }

    private static func storeSessionCache(_ entry: InMemoryQuotaCache) {
        cacheLock.lock()
        lastSuccessfulQuota = entry
        cacheLock.unlock()
    }

    private static func clearSessionCache() {
        cacheLock.lock()
        lastSuccessfulQuota = nil
        cacheLock.unlock()
    }

    private static func cachedQuota(matching path: String) -> InMemoryQuotaCache? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard let cached = lastSuccessfulQuota, cached.cliPath == path else { return nil }
        return cached
    }

    /// Runs `agy usage --json` in an isolated process group via `posix_spawn` + POSIX pipe.
    /// Guarantees bounded output (`maximumOutputBytes`), `/dev/null` stdin/stderr, and full
    /// process-group termination + `waitpid` reaping on timeout.
    private func runBounded(
        executable: URL,
        arguments: [String],
        timeout: TimeInterval
    ) -> (data: Data?, timedOut: Bool) {
        var fds: [Int32] = [-1, -1]
        guard Darwin.pipe(&fds) == 0 else { return (nil, false) }
        let readFD = fds[0]
        let writeFD = fds[1]
        defer { Darwin.close(readFD) }

        let devNull = Darwin.open("/dev/null", O_RDWR | O_CLOEXEC)
        guard devNull >= 0 else {
            Darwin.close(writeFD)
            return (nil, false)
        }
        defer { Darwin.close(devNull) }

        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else {
            Darwin.close(writeFD)
            return (nil, false)
        }
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addclose(&actions, readFD)
        posix_spawn_file_actions_adddup2(&actions, devNull, STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, writeFD, STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, devNull, STDERR_FILENO)
        posix_spawn_file_actions_addclose(&actions, writeFD)
        let workingDirectory = Self.isolatedWorkingDirectoryPath()
        _ = workingDirectory.withCString { posix_spawn_file_actions_addchdir_np(&actions, $0) }

        var attr: posix_spawnattr_t?
        guard posix_spawnattr_init(&attr) == 0 else {
            Darwin.close(writeFD)
            return (nil, false)
        }
        defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attr, 0)

        let argvStrings = [executable.path] + arguments
        var cArgs: [UnsafeMutablePointer<CChar>?] = argvStrings.map { strdup($0) } + [nil]
        defer {
            for ptr in cArgs where ptr != nil { free(ptr) }
        }

        let envStrings = ProcessInfo.processInfo.environment.map { "\($0.key)=\($0.value)" }
        var cEnv: [UnsafeMutablePointer<CChar>?] = envStrings.map { strdup($0) } + [nil]
        defer {
            for ptr in cEnv where ptr != nil { free(ptr) }
        }

        var pid: pid_t = 0
        let spawnRC = posix_spawn(&pid, executable.path, &actions, &attr, &cArgs, &cEnv)
        Darwin.close(writeFD)
        guard spawnRC == 0, pid > 0 else { return (nil, false) }

        var reaped = false
        var exitStatus: Int32 = 0
        func reapBounded(waitMs: Int) -> Bool {
            if reaped { return true }
            let end = ProcessInfo.processInfo.systemUptime + Double(waitMs) / 1000.0
            while true {
                let r = Darwin.waitpid(pid, &exitStatus, WNOHANG)
                if r == pid {
                    reaped = true
                    return true
                }
                if r < 0 && errno != EINTR {
                    reaped = true
                    return true
                }
                if ProcessInfo.processInfo.systemUptime >= end { return false }
                usleep(5_000)
            }
        }

        defer {
            if !reaped {
                _ = Darwin.kill(-pid, SIGTERM)
                if !reapBounded(waitMs: 50) {
                    _ = Darwin.kill(-pid, SIGKILL)
                    _ = reapBounded(waitMs: 200)
                }
            }
        }

        let flags = fcntl(readFD, F_GETFL)
        guard flags >= 0, fcntl(readFD, F_SETFL, flags | O_NONBLOCK) == 0 else {
            return (nil, false)
        }

        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 16 * 1_024)
        var reachedEOF = false

        while ProcessInfo.processInfo.systemUptime < deadline {
            let n = chunk.withUnsafeMutableBytes { Darwin.read(readFD, $0.baseAddress!, $0.count) }
            if n > 0 {
                guard n <= Self.maximumOutputBytes - data.count else { return (nil, false) }
                data.append(contentsOf: chunk.prefix(n))
                continue
            }
            if n == 0 {
                reachedEOF = true
                break
            }
            if errno == EINTR { continue }
            guard errno == EAGAIN || errno == EWOULDBLOCK else { return (nil, false) }
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { return (nil, true) }
            var pfd = pollfd(fd: readFD, events: Int16(POLLIN | POLLHUP | POLLERR), revents: 0)
            let ms = Int32(max(1, min(50, remaining * 1_000)))
            let rc = Darwin.poll(&pfd, 1, ms)
            if rc < 0, errno != EINTR { return (nil, false) }
            if (pfd.revents & Int16(POLLNVAL)) != 0 { return (nil, false) }
        }

        guard reachedEOF else { return (nil, true) }
        guard reapBounded(waitMs: 200),
              (exitStatus & 0x7f) == 0,
              ((exitStatus >> 8) & 0xff) == 0 else {
            return (nil, false)
        }
        return (data, false)
    }

    static func parseUsageJSON(_ data: Data, cli: AntigravityCLIInfo) -> AntigravityQuotaReadResult {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["status"] as? String)?.uppercased() == "SUCCESS",
              let command = root["command"] as? [String: Any],
              let payload = command["data"] as? [String: Any] else {
            return .failed(cli: cli, reason: "agy usage 返回格式异常")
        }

        let rawGroups = payload["groups"] as? [[String: Any]] ?? []
        var parsed: [(id: String, name: String, fiveH: RateWindow?, sevenD: RateWindow?, summary: String?, isGeminiHint: Bool)] = []
        var usedIDs = Set<String>()

        for (index, group) in rawGroups.enumerated() {
            let name = (group["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Group \(index + 1)"
            let modelSummary = extractModelSummary(from: group["description"] as? String)
            let buckets = group["buckets"] as? [[String: Any]] ?? []

            var fiveH: RateWindow?
            var sevenD: RateWindow?
            var firstIDPrefix: String?
            var hasGeminiBucket = name.localizedCaseInsensitiveContains("gemini")

            for bucket in buckets {
                guard let window = (bucket["window"] as? String)?.lowercased(),
                      let frac = numericDouble(bucket["remaining_fraction"]),
                      frac.isFinite else { continue }
                let clampedRemaining = max(0.0, min(1.0, frac))
                let usedPercent = (1.0 - clampedRemaining) * 100.0
                let resetDate = (bucket["reset_time"] as? String).flatMap(AntigravityDateParser.parse)
                let bid = (bucket["id"] as? String)?.lowercased() ?? ""
                if firstIDPrefix == nil, let prefix = bid.split(separator: "-").first, !prefix.isEmpty {
                    firstIDPrefix = String(prefix)
                }
                if bid.hasPrefix("gemini-") { hasGeminiBucket = true }

                switch window {
                case "5h":
                    fiveH = RateWindow(usedPercent: usedPercent, windowDurationMins: 300, resetsAt: resetDate)
                case "weekly":
                    sevenD = RateWindow(usedPercent: usedPercent, windowDurationMins: 10_080, resetsAt: resetDate)
                default:
                    continue
                }
            }

            guard fiveH != nil || sevenD != nil else { continue }
            var gid = firstIDPrefix ?? "group-\(index)"
            if !usedIDs.insert(gid).inserted {
                gid = "\(gid)-\(index)"
                usedIDs.insert(gid)
            }
            parsed.append((gid, name, fiveH, sevenD, modelSummary, hasGeminiBucket))
        }

        guard !parsed.isEmpty else {
            return .noBucketsOnPlan(cli: cli)
        }

        let primaryIdx = parsed.firstIndex(where: { $0.isGeminiHint }) ?? 0
        let snapshots: [QuotaGroupSnapshot] = parsed.enumerated().map { idx, item in
            QuotaGroupSnapshot(
                id: item.id,
                name: item.name,
                isPrimary: idx == primaryIdx,
                fiveHourQuota: item.fiveH,
                sevenDayQuota: item.sevenD,
                modelSummary: item.summary
            )
        }
        return .available(primary: snapshots[primaryIdx], allGroups: snapshots, cli: cli)
    }

    private static func extractModelSummary(from description: String?) -> String? {
        guard let description else { return nil }
        let prefix = "Models within this group:"
        let raw = description.range(of: prefix, options: .caseInsensitive)
            .map { String(description[$0.upperBound...]) } ?? description
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return HomeSnapshotStore.clipText(trimmed, bytes: 160)
    }

    private static func numericDouble(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }

    static func isolatedWorkingDirectoryPath() -> String {
        for candidate in ["/private/var/empty", "/var/empty"] {
            var info = stat()
            if lstat(candidate, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR {
                return candidate
            }
        }
        return FileManager.default.temporaryDirectory.path
    }
}
