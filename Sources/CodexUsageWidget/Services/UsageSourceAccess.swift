import Darwin
import Foundation
import SQLite3

@_silgen_name("codexu_decode_zstd")
private func decodeZstandard(_ input: Int32, _ output: Int32) -> Int32

enum DirectoryAccessState: Equatable {
    case accessible(resolvedURL: URL)
    case permissionDenied(targetPath: String)
    case danglingSymlink(targetPath: String)
    case missing
}

/// Symlink-aware read-only filesystem helpers for user session sources that may live on external
/// volumes (e.g. `~/.codex/sessions`, `~/.claude/projects`, `~/.gemini/antigravity` symlinked to
/// an SSD). Enforces regular-file `stat(2)`/`fstat(2)` checks and `(st_dev, st_ino)` directory
/// cycle guards so symlink loops and non-regular files (FIFOs/sockets/devices) are rejected.
enum SymlinkSafeFileSystem {
    struct FileIdentity: Hashable {
        let device: dev_t
        let inode: UInt64
    }

    struct RegularFileEntry {
        let logicalURL: URL
        let fileStat: stat
    }

    static func statRegularFile(atPath path: String) -> stat? {
        var info = stat()
        guard Darwin.fstatat(AT_FDCWD, path, &info, 0) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            return nil
        }
        return info
    }

    static func statDirectory(atPath path: String) -> stat? {
        var info = stat()
        guard Darwin.fstatat(AT_FDCWD, path, &info, 0) == 0, (info.st_mode & S_IFMT) == S_IFDIR else {
            return nil
        }
        return info
    }

    /// Non-blocking O(1) presence check that uses `lstat(2)` so a symlink pointing to an external
    /// volume is still recognized without triggering a removable-volume mount/TCC stall on the main thread.
    static func entryExistsOrIsSymlink(atPath path: String) -> Bool {
        var info = stat()
        if Darwin.lstat(path, &info) == 0 {
            return true
        }
        let err = errno
        return err == EPERM || err == EACCES
    }

    static func readSymlinkTarget(atPath path: String) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        let length = Darwin.readlink(path, &buffer, Int(PATH_MAX))
        guard length > 0 else { return nil }
        buffer[length] = 0
        return String(cString: buffer)
    }

    /// Resolves any symlink on `url` or its ancestor components (stopping at `stopAtAncestor`) to
    /// report the intended target path even when that target is unmounted or blocked by macOS TCC.
    static func intendedSymlinkTarget(for url: URL, stopAtAncestor: URL? = nil) -> String? {
        let stdURL = url.standardizedFileURL
        let stopPath = stopAtAncestor?.standardizedFileURL.path
        var current = stdURL
        var trailingComponents: [String] = []
        for _ in 0..<6 {
            let path = current.path
            var lst = stat()
            if Darwin.lstat(path, &lst) == 0, (lst.st_mode & S_IFMT) == S_IFLNK,
               let rawTarget = readSymlinkTarget(atPath: path) {
                var targetURL: URL
                if rawTarget.hasPrefix("/") {
                    targetURL = URL(fileURLWithPath: rawTarget)
                } else {
                    targetURL = current.deletingLastPathComponent().appendingPathComponent(rawTarget)
                }
                for component in trailingComponents.reversed() {
                    targetURL.appendPathComponent(component)
                }
                return targetURL.standardizedFileURL.path
            }
            if let stopPath, path == stopPath { break }
            let parent = current.deletingLastPathComponent()
            if parent.path == path || path == "/" { break }
            trailingComponents.append(current.lastPathComponent)
            current = parent
        }
        return nil
    }

    static func canonicalDirectoryURL(at url: URL) -> URL? {
        guard statDirectory(atPath: url.path) != nil else { return nil }
        let foundationResolved = url.resolvingSymlinksInPath().standardizedFileURL
        if statDirectory(atPath: foundationResolved.path) != nil {
            return foundationResolved
        }
        if let cPath = Darwin.realpath(url.path, nil) {
            defer { Darwin.free(cPath) }
            let resolved = URL(fileURLWithPath: String(cString: cPath), isDirectory: true).standardizedFileURL
            if statDirectory(atPath: resolved.path) != nil {
                return resolved
            }
        }
        return url.standardizedFileURL
    }

    static func resolvedDirectoryURL(at url: URL) -> URL? {
        canonicalDirectoryURL(at: url)
    }

    /// Inspects directory access with explicit differentiation between TCC/POSIX permission denial
    /// (`EPERM`/`EACCES`), broken/unmounted symlinks, and genuinely absent paths.
    /// Call with `verifyReadable: true` ONLY from a background queue so any macOS removable-volume
    /// consent prompt never blocks the UI thread.
    static func inspectDirectoryAccess(
        at url: URL,
        stopAtAncestor: URL? = nil,
        verifyReadable: Bool = true
    ) -> DirectoryAccessState {
        let symlinkTarget = intendedSymlinkTarget(for: url, stopAtAncestor: stopAtAncestor)
        var st = stat()
        if Darwin.fstatat(AT_FDCWD, url.path, &st, 0) != 0 {
            let err = errno
            if err == EPERM || err == EACCES {
                return .permissionDenied(targetPath: symlinkTarget ?? url.path)
            }
            if let symlinkTarget {
                return .danglingSymlink(targetPath: symlinkTarget)
            }
            return .missing
        }
        guard (st.st_mode & S_IFMT) == S_IFDIR else {
            if let symlinkTarget {
                return .danglingSymlink(targetPath: symlinkTarget)
            }
            return .missing
        }
        let resolved = canonicalDirectoryURL(at: url) ?? url.resolvingSymlinksInPath().standardizedFileURL
        guard verifyReadable else {
            return .accessible(resolvedURL: resolved)
        }
        guard let dir = Darwin.opendir(resolved.path) else {
            let err = errno
            if err == EPERM || err == EACCES {
                return .permissionDenied(targetPath: symlinkTarget ?? resolved.path)
            }
            if let symlinkTarget {
                return .danglingSymlink(targetPath: symlinkTarget)
            }
            return .missing
        }
        Darwin.closedir(dir)
        return .accessible(resolvedURL: resolved)
    }

    @discardableResult
    static func walkRegularFiles(
        under root: URL,
        pathExtension: String? = nil,
        exactFileName: String? = nil,
        maxDepth: Int = 16,
        maxEntries: Int? = nil,
        deadlineUptime: TimeInterval? = nil,
        visit: (RegularFileEntry) throws -> Bool
    ) throws -> Bool {
        guard let rootStat = statDirectory(atPath: root.path) else {
            return false
        }
        let fm = FileManager.default
        var visitedDirs = Set<FileIdentity>([FileIdentity(device: rootStat.st_dev, inode: rootStat.st_ino)])
        var stack: [(logicalDir: URL, physicalDir: URL, depth: Int)] = [
            (root.standardizedFileURL, root.resolvingSymlinksInPath().standardizedFileURL, 0)
        ]
        var complete = true
        var visitedCount = 0

        while let current = stack.popLast() {
            if let deadlineUptime, ProcessInfo.processInfo.systemUptime > deadlineUptime {
                complete = false
                break
            }
            let children: [URL]
            do {
                children = try fm.contentsOfDirectory(
                    at: current.physicalDir,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                )
            } catch {
                complete = false
                continue
            }

            let sortedChildren = children.sorted { $0.lastPathComponent < $1.lastPathComponent }
            var subdirs: [(logicalDir: URL, physicalDir: URL, depth: Int)] = []
            for physicalChild in sortedChildren {
                if let deadlineUptime, ProcessInfo.processInfo.systemUptime > deadlineUptime {
                    complete = false
                    return complete
                }
                visitedCount += 1
                if let maxEntries, visitedCount > maxEntries {
                    return complete
                }

                let name = physicalChild.lastPathComponent
                let logicalChild = current.logicalDir.appendingPathComponent(name)
                var st = stat()
                guard Darwin.fstatat(AT_FDCWD, physicalChild.path, &st, 0) == 0 else {
                    continue
                }
                let fileType = st.st_mode & S_IFMT
                if fileType == S_IFDIR {
                    guard current.depth < maxDepth else { continue }
                    let dirID = FileIdentity(device: st.st_dev, inode: st.st_ino)
                    guard visitedDirs.insert(dirID).inserted else { continue }
                    subdirs.append((
                        logicalDir: logicalChild,
                        physicalDir: physicalChild.resolvingSymlinksInPath().standardizedFileURL,
                        depth: current.depth + 1
                    ))
                } else if fileType == S_IFREG {
                    if let pathExtension, physicalChild.pathExtension.lowercased() != pathExtension.lowercased() {
                        continue
                    }
                    if let exactFileName, name != exactFileName {
                        continue
                    }
                    let keepGoing = try visit(RegularFileEntry(logicalURL: logicalChild, fileStat: st))
                    if !keepGoing {
                        complete = false
                        return complete
                    }
                }
            }
            for subdir in subdirs.reversed() {
                stack.append(subdir)
            }
        }
        return complete
    }
}

enum RuntimeSourceAccessInspector {
    /// Background-safe probe for local session directories across all runtimes.
    /// Running `opendir(3)` from the main app's background queue ensures macOS TCC prompts
    /// for removable volumes (`NSRemovableVolumesUsageDescription`) cleanly on first access
    /// and surfaces explicit permission/mount failures instead of silently showing empty data.
    static func inspectAll(home: URL) -> [RuntimeScope: DirectoryAccessState] {
        [
            .codex: inspectCodex(home: home),
            .claudeCode: inspectClaude(home: home),
            .antigravity: AntigravitySourceRoots.inspectPrimaryAccess(home: home)
        ]
    }

    static func inspectCodex(home: URL) -> DirectoryAccessState {
        let sessions = home.appendingPathComponent(".codex/sessions", isDirectory: true)
        let sessionsState = SymlinkSafeFileSystem.inspectDirectoryAccess(
            at: sessions, stopAtAncestor: home, verifyReadable: true
        )
        switch sessionsState {
        case .accessible, .permissionDenied, .danglingSymlink:
            return sessionsState
        case .missing:
            return SymlinkSafeFileSystem.inspectDirectoryAccess(
                at: home.appendingPathComponent(".codex", isDirectory: true),
                stopAtAncestor: home,
                verifyReadable: true
            )
        }
    }

    static func inspectClaude(home: URL) -> DirectoryAccessState {
        let projects = home.appendingPathComponent(".claude/projects", isDirectory: true)
        let projectsState = SymlinkSafeFileSystem.inspectDirectoryAccess(
            at: projects, stopAtAncestor: home, verifyReadable: true
        )
        switch projectsState {
        case .accessible, .permissionDenied, .danglingSymlink:
            return projectsState
        case .missing:
            return SymlinkSafeFileSystem.inspectDirectoryAccess(
                at: home.appendingPathComponent(".claude", isDirectory: true),
                stopAtAncestor: home,
                verifyReadable: true
            )
        }
    }
}

/// Read-only, privacy-safe source & symlink diagnostic command (`codexU --diagnose-sources`).
/// Reports only paths, symlink targets, access states, and aggregate counts — never prompts or bodies.
enum SourceDiagnosticsCommand {
    static func run() -> Int32 {
        let context = RuntimeLoadContext.live()
        let home = context.homeDirectory
        let fm = FileManager.default
        let accessAll = RuntimeSourceAccessInspector.inspectAll(home: home)
        let detected = RuntimeAvailabilityDetector.detect(homeDirectory: home)
        let agyCLI = AntigravityExecutableLocator.resolve(homeDirectory: home)

        func accessDict(_ state: DirectoryAccessState) -> [String: Any] {
            switch state {
            case .accessible(let resolved):
                return ["state": "accessible", "resolvedPath": resolved.path]
            case .permissionDenied(let target):
                return ["state": "permissionDenied", "targetPath": target]
            case .danglingSymlink(let target):
                return ["state": "danglingSymlink", "targetPath": target]
            case .missing:
                return ["state": "missing"]
            }
        }

        var agyCandidates: [[String: Any]] = []
        for rel in AntigravitySourceRoots.relativePaths {
            let candidate = home.appendingPathComponent(rel, isDirectory: true)
            let state = SymlinkSafeFileSystem.inspectDirectoryAccess(
                at: candidate, stopAtAncestor: home, verifyReadable: true
            )
            var entry: [String: Any] = [
                "relativePath": rel,
                "lstatEntry": SymlinkSafeFileSystem.entryExistsOrIsSymlink(atPath: candidate.path),
                "access": accessDict(state)
            ]
            if let symlinkTarget = SymlinkSafeFileSystem.intendedSymlinkTarget(for: candidate, stopAtAncestor: home) {
                entry["intendedSymlinkTarget"] = symlinkTarget
            }
            if case .accessible(let resolvedRoot) = state {
                let brainURL = resolvedRoot.appendingPathComponent("brain", isDirectory: true)
                let brainState = SymlinkSafeFileSystem.inspectDirectoryAccess(
                    at: brainURL, stopAtAncestor: resolvedRoot, verifyReadable: true
                )
                entry["brainAccess"] = accessDict(brainState)
                if case .accessible(let resolvedBrain) = brainState,
                   let convDirs = try? fm.contentsOfDirectory(
                       at: resolvedBrain,
                       includingPropertiesForKeys: nil,
                       options: [.skipsHiddenFiles]
                   ) {
                    var readableDirs = 0
                    var compactCount = 0
                    var fullOnlyCount = 0
                    for convDir in convDirs {
                        guard let resolvedConv = SymlinkSafeFileSystem.resolvedDirectoryURL(at: convDir) else { continue }
                        readableDirs += 1
                        let logs = resolvedConv
                            .appendingPathComponent(".system_generated", isDirectory: true)
                            .appendingPathComponent("logs", isDirectory: true)
                        let compact = logs.appendingPathComponent("transcript.jsonl")
                        if let st = SymlinkSafeFileSystem.statRegularFile(atPath: compact.path), st.st_size > 0 {
                            compactCount += 1
                        } else {
                            let full = logs.appendingPathComponent("transcript_full.jsonl")
                            if let st = SymlinkSafeFileSystem.statRegularFile(atPath: full.path), st.st_size > 0 {
                                fullOnlyCount += 1
                            }
                        }
                    }
                    entry["brainEntryCount"] = convDirs.count
                    entry["brainReadableDirCount"] = readableDirs
                    entry["compactTranscriptCount"] = compactCount
                    entry["fullOnlyTranscriptCount"] = fullOnlyCount
                }

                let summaryDB = resolvedRoot.appendingPathComponent("conversation_summaries.db").resolvingSymlinksInPath()
                let hasSummaryDB = SymlinkSafeFileSystem.statRegularFile(atPath: summaryDB.path) != nil
                entry["summaryDBExists"] = hasSummaryDB
                if hasSummaryDB {
                    entry["summaryDBRowCount"] = countSQLiteRows(
                        atPath: summaryDB.path,
                        sql: "SELECT COUNT(*) FROM conversation_summaries"
                    ) ?? -1
                }
            }
            agyCandidates.append(entry)
        }

        let warehouseDB = WarehouseStore.warehouseDirectory(context: context)
            .appendingPathComponent(WarehouseStore.databaseFileName)
        let cursorSummary = readWarehouseCursorCounts(atPath: warehouseDB.path)
        let hasRemovableVolumesDesc = Bundle.main.object(forInfoDictionaryKey: "NSRemovableVolumesUsageDescription") != nil

        let payload: [String: Any] = [
            "homeDirectory": home.path,
            "bundleIdentifier": Bundle.main.bundleIdentifier ?? "",
            "hasRemovableVolumesUsageDescription": hasRemovableVolumesDesc,
            "detectedRuntimes": detected.map(\.runtimeId),
            "runtimeAccess": [
                "codex": accessDict(accessAll[.codex] ?? .missing),
                "claude-code": accessDict(accessAll[.claudeCode] ?? .missing),
                "antigravity": accessDict(accessAll[.antigravity] ?? .missing)
            ],
            "antigravity": [
                "cliPath": agyCLI?.executableURL.path ?? NSNull(),
                "systemAppExists": fm.fileExists(atPath: "/Applications/Antigravity.app"),
                "userAppExists": fm.fileExists(atPath: home.appendingPathComponent("Applications/Antigravity.app").path),
                "appSupportExists": fm.fileExists(atPath: home.appendingPathComponent("Library/Application Support/Antigravity").path),
                "candidates": agyCandidates
            ],
            "warehouse": [
                "databaseExists": fm.fileExists(atPath: warehouseDB.path),
                "cursorCounts": cursorSummary
            ]
        ]

        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: data, encoding: .utf8) {
            print(text)
            return 0
        }
        return 1
    }

    private static func countSQLiteRows(atPath path: String, sql: String) -> Int64? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 100)
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return sqlite3_column_int64(stmt, 0)
    }

    private static func readWarehouseCursorCounts(atPath path: String) -> [String: Int64] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db else {
            if let db { sqlite3_close(db) }
            return [:]
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 100)
        var stmt: OpaquePointer?
        let sql = "SELECT runtime, status, COUNT(*) FROM source_cursor GROUP BY runtime, status"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [:] }
        defer { sqlite3_finalize(stmt) }
        var counts: [String: Int64] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let rPtr = sqlite3_column_text(stmt, 0),
                  let sPtr = sqlite3_column_text(stmt, 1) else { continue }
            let key = "\(String(cString: rPtr)):\(String(cString: sPtr))"
            counts[key] = sqlite3_column_int64(stmt, 2)
        }
        return counts
    }
}

/// Used only inside a serial isolated parser process. One anonymous decoded file per reader;
/// no decoded transcript path, body, or decompressor state is persisted in the index.
enum UsageSourceAccess {
    static let readerVersion = 6
    private struct Decoded {
        let url: URL
        let original: URL
        let descriptor: Int32
        let signature: String
        let identity: String
        let modifiedSeconds: Int64
        let modifiedNanoseconds: Int64
    }
    private static var decoded: Decoded?

    static func resolvedURL(_ url: URL) -> URL {
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let compressed = url.appendingPathExtension("zst")
        return FileManager.default.fileExists(atPath: compressed.path) ? compressed : url
    }

    static func fileSignature(_ url: URL) -> String? {
        guard let info = SymlinkSafeFileSystem.statRegularFile(atPath: url.path) else { return nil }
        return signature(info)
    }

    private static func signature(_ info: stat) -> String {
        "\(info.st_dev):\(info.st_ino):\(info.st_size):\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec):\(info.st_ctimespec.tv_sec):\(info.st_ctimespec.tv_nsec):\(info.st_mode)"
    }

    static func open(_ url: URL) -> Int32 {
        if let decoded, decoded.url == url { return dup(decoded.descriptor) }
        return Darwin.open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
    }

    static func identity(_ url: URL) -> (String, Int64, Int64)? {
        guard let decoded, decoded.url == url else { return nil }
        return (decoded.identity, decoded.modifiedSeconds, decoded.modifiedNanoseconds)
    }

    static func isCompressedDecoded(_ url: URL) -> Bool {
        decoded?.url == url
    }

    static func verify(_ url: URL) throws {
        guard let decoded, decoded.url == url else { return }
        guard fileSignature(decoded.original) == decoded.signature else { throw UsageIndexError.sourceChanged }
    }

    static func prepare(_ original: URL) throws -> URL {
        let url = resolvedURL(original)
        let input = Darwin.open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard input >= 0 else {
            throw errno == ENOENT ? UsageIndexError.sourceMissing : UsageIndexError.sourceUnreadable
        }
        defer { Darwin.close(input) }
        var info = stat()
        guard fstat(input, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw UsageIndexError.sourceUnreadable }
        let key = signature(info)
        var head = [UInt8](repeating: 0, count: 256)
        let count = Darwin.read(input, &head, head.count)
        guard count >= 0 else { throw UsageIndexError.sourceUnreadable }
        let magic = head.prefix(4)
        let zstd = magic.elementsEqual([0x28,0xb5,0x2f,0xfd])
            || (count >= 4 && head[0] & 0xf0 == 0x50 && head[1...3].elementsEqual([0x2a,0x4d,0x18]))
        if !zstd {
            // Unknown binary formats are never sent through a text parser and counted as zero.
            if url.pathExtension == "zst" { throw UsageIndexError.sourceFormatUnsupported }
            if let first = head.prefix(count).first(where: { ![9,10,13,32].contains($0) }), first != 123 {
                throw UsageIndexError.sourceFormatUnsupported
            }
            return url
        }
        if let decoded, decoded.original == url, decoded.signature == key { return decoded.url }
        if let decoded { Darwin.close(decoded.descriptor); self.decoded = nil }
        // Unlink before decoding: timeout, crash, SIGKILL and normal exit all release the body.
        var template = Array((FileManager.default.temporaryDirectory.path + "/codexu-decode-XXXXXX").utf8CString)
        let output = mkstemp(&template)
        guard output >= 0 else { throw UsageIndexError.diskFull }
        unlink(template)
        guard fchmod(output, 0o600) == 0 else { Darwin.close(output); throw UsageIndexError.sourceUnreadable }
        var keep = false
        defer { if !keep { Darwin.close(output) } }
        guard lseek(input, 0, SEEK_SET) == 0 else { throw UsageIndexError.sourceUnreadable }
        switch decodeZstandard(input, output) {
        case 0: break
        case 1: throw UsageIndexError.sourceFormatUnsupported
        case 2: throw UsageIndexError.resourceLimited
        default: throw UsageIndexError.diskFull
        }
        guard fileSignature(url) == key else { throw UsageIndexError.sourceChanged }
        // A complete compressed frame is immutable EOF, unlike an actively appended JSONL tail.
        let size = lseek(output, 0, SEEK_END)
        if size > 0 {
            var last: UInt8 = 0
            guard pread(output, &last, 1, size-1) == 1 else { throw UsageIndexError.sourceUnreadable }
            if last != 10 {
                var newline: UInt8 = 10
                guard Darwin.write(output, &newline, 1) == 1 else { throw UsageIndexError.diskFull }
            }
        }
        let alias = URL(fileURLWithPath: "/codexu-anonymous-decoded/" + UUID().uuidString)
        decoded = Decoded(url: alias, original: url, descriptor: output, signature: key,
            identity: "zstd:\(info.st_dev):\(info.st_ino):\(info.st_birthtimespec.tv_sec):\(info.st_birthtimespec.tv_nsec)",
            modifiedSeconds: Int64(info.st_mtimespec.tv_sec), modifiedNanoseconds: Int64(info.st_mtimespec.tv_nsec))
        keep = true
        return alias
    }
}
