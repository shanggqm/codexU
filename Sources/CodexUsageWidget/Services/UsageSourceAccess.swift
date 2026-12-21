import Darwin
import Foundation

@_silgen_name("codexu_decode_zstd")
private func decodeZstandard(_ input: Int32, _ output: Int32) -> Int32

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

    static func resolvedDirectoryURL(at url: URL) -> URL? {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        guard statDirectory(atPath: resolved.path) != nil else { return nil }
        return resolved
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

/// Used only inside a serial isolated parser process. One anonymous decoded file per reader;
/// no decoded transcript path, body, or decompressor state is persisted in the index.
enum UsageSourceAccess {
    static let readerVersion = 5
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
