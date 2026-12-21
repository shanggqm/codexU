import Foundation

extension UsageSourceDiscovery {
    static func claude(root: URL, page: ([UsageDiscoveredSource]) throws -> Void) throws -> UsageDiscoveryResult {
        guard SymlinkSafeFileSystem.statDirectory(atPath: root.path) != nil else {
            throw UsageIndexError.cacheInvalid
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        var complete = true
        var pending: [UsageDiscoveredSource] = []
        var count = 0, bytes = 0
        let walkedComplete = try SymlinkSafeFileSystem.walkRegularFiles(
            under: root,
            pathExtension: "jsonl",
            deadlineUptime: deadline
        ) { entry in
            let url = entry.logicalURL
            guard url.path.utf8.count <= 16384 else { complete = false; return true }
            let source = UsageDiscoveredSource(
                runtime: "claude-code",
                logicalID: url.path,
                locator: url.path,
                model: nil,
                project: "",
                updatedAt: Int64(entry.fileStat.st_mtimespec.tv_sec)
            )
            let size = try JSONEncoder().encode(source).count
            guard bytes + size <= 128 * 1024 * 1024 else { complete = false; return false }
            bytes += size; count += 1; pending.append(source)
            if pending.count == 256 { try page(pending); pending.removeAll(keepingCapacity: true) }
            return true
        }
        if !walkedComplete { complete = false }
        if !pending.isEmpty { try page(pending) }
        return UsageDiscoveryResult(sources: count, complete: complete, metadataBytes: bytes)
    }
}
