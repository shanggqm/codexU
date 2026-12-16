import Darwin
import Foundation

@_silgen_name("codexu_decode_zstd")
private func decodeZstandard(_ input: Int32, _ output: Int32) -> Int32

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
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return signature(info)
    }

    private static func signature(_ info: stat) -> String {
        "\(info.st_dev):\(info.st_ino):\(info.st_size):\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec):\(info.st_ctimespec.tv_sec):\(info.st_ctimespec.tv_nsec):\(info.st_mode)"
    }

    static func open(_ url: URL) -> Int32 {
        if let decoded, decoded.url == url { return dup(decoded.descriptor) }
        return Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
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
        let input = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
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
