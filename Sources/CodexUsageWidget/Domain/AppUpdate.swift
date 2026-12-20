import Foundation

enum AppArchitecture: String, Codable, Equatable {
    case arm64
    case x86_64
    case unknown

    static var current: AppArchitecture {
        #if arch(arm64)
        return .arm64
        #elseif arch(x86_64)
        return .x86_64
        #else
        return .unknown
        #endif
    }

    init(assetName: String) {
        let normalized = assetName.lowercased()
        if normalized.contains("arm64") || normalized.contains("apple-silicon") || normalized.contains("aarch64") {
            self = .arm64
        } else if normalized.contains("x86_64") || normalized.contains("intel") || normalized.contains("amd64") {
            self = .x86_64
        } else {
            self = .unknown
        }
    }
}

enum AppUpdateStatus: String, Codable, Equatable {
    case idle
    case disabled
    case checking
    case upToDate
    case updateAvailable
    case failed
}

struct AppVersion: Codable, Equatable, Comparable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int
    let prereleaseLabel: String?
    let prereleaseNumber: Int?

    init?(_ rawValue: String) {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let withoutPrefix: String
        if trimmed.lowercased().hasPrefix("v") {
            withoutPrefix = String(trimmed.dropFirst())
        } else {
            withoutPrefix = trimmed
        }

        let parts = withoutPrefix.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numberParts = parts[0].split(separator: ".")
        guard numberParts.count == 3,
              let major = Int(numberParts[0]),
              let minor = Int(numberParts[1]),
              let patch = Int(numberParts[2])
        else { return nil }

        self.major = major
        self.minor = minor
        self.patch = patch

        guard parts.count > 1 else {
            prereleaseLabel = nil
            prereleaseNumber = nil
            return
        }

        let prerelease = parts[1]
            .lowercased()
            .replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: "_", with: "")
        let label = prerelease.prefix { $0.isLetter }
        let number = prerelease.dropFirst(label.count)
        prereleaseLabel = label.isEmpty ? String(prerelease) : String(label)
        prereleaseNumber = number.isEmpty ? nil : Int(number)
    }

    var description: String {
        let base = "\(major).\(minor).\(patch)"
        guard let prereleaseLabel else { return base }
        if let prereleaseNumber {
            return "\(base)-\(prereleaseLabel)\(String(format: "%02d", prereleaseNumber))"
        }
        return "\(base)-\(prereleaseLabel)"
    }

    var isPrerelease: Bool {
        prereleaseLabel != nil
    }

    static func current(bundle: Bundle = .main) -> String {
        bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        switch (lhs.prereleaseLabel, rhs.prereleaseLabel) {
        case (nil, nil):
            return false
        case (nil, _?):
            return false
        case (_?, nil):
            return true
        case let (lhsLabel?, rhsLabel?):
            let lhsRank = prereleaseRank(lhsLabel)
            let rhsRank = prereleaseRank(rhsLabel)
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            if lhsLabel != rhsLabel { return lhsLabel < rhsLabel }
            return (lhs.prereleaseNumber ?? 0) < (rhs.prereleaseNumber ?? 0)
        }
    }

    private static func prereleaseRank(_ label: String) -> Int {
        switch label {
        case "alpha", "a":
            return 0
        case "beta", "b":
            return 1
        case "rc":
            return 2
        default:
            return -1
        }
    }
}

struct GitHubReleaseAsset: Codable, Equatable, Identifiable {
    let name: String
    let browserDownloadURL: URL
    let size: Int64
    let contentType: String?

    var id: String { browserDownloadURL.absoluteString }
    var architecture: AppArchitecture { AppArchitecture(assetName: name) }
    var isDMG: Bool { name.lowercased().hasSuffix(".dmg") }

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size
        case contentType = "content_type"
    }
}

struct GitHubReleaseInfo: Codable, Equatable, Identifiable {
    let tagName: String
    let name: String
    let htmlURL: URL
    let publishedAt: Date?
    let prerelease: Bool
    let draft: Bool
    let body: String
    let assets: [GitHubReleaseAsset]

    var id: String { tagName }
    var version: AppVersion? { AppVersion(tagName) }
    var versionLabel: String { version?.description ?? tagName }

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case htmlURL = "html_url"
        case publishedAt = "published_at"
        case prerelease
        case draft
        case body
        case assets
    }

    init(
        tagName: String,
        name: String,
        htmlURL: URL,
        publishedAt: Date?,
        prerelease: Bool,
        draft: Bool,
        body: String,
        assets: [GitHubReleaseAsset]
    ) {
        self.tagName = tagName
        self.name = name
        self.htmlURL = htmlURL
        self.publishedAt = publishedAt
        self.prerelease = prerelease
        self.draft = draft
        self.body = body
        self.assets = assets
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tagName = try container.decode(String.self, forKey: .tagName)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? tagName
        htmlURL = try container.decode(URL.self, forKey: .htmlURL)
        publishedAt = try container.decodeIfPresent(Date.self, forKey: .publishedAt)
        prerelease = try container.decodeIfPresent(Bool.self, forKey: .prerelease) ?? false
        draft = try container.decodeIfPresent(Bool.self, forKey: .draft) ?? false
        body = try container.decodeIfPresent(String.self, forKey: .body) ?? ""
        assets = try container.decodeIfPresent([GitHubReleaseAsset].self, forKey: .assets) ?? []
    }

    func preferredAsset(for architecture: AppArchitecture) -> GitHubReleaseAsset? {
        let dmgAssets = assets.filter(\.isDMG)
        guard !dmgAssets.isEmpty else { return nil }

        if architecture == .unknown {
            return dmgAssets.first
        }

        let matching = dmgAssets.filter { $0.architecture == architecture }
        guard !matching.isEmpty else { return nil }

        let expectedVersion = version?.description.lowercased()
        return matching.first { asset in
            let normalized = asset.name.lowercased()
            return normalized.contains("codexu")
                && expectedVersion.map { normalized.contains($0) } ?? true
        } ?? matching.first
    }
}

struct AppUpdateResult: Codable, Equatable {
    let status: AppUpdateStatus
    let checkedAt: Date
    let currentVersion: String
    let latestRelease: GitHubReleaseInfo?
    let preferredAsset: GitHubReleaseAsset?
    let errorMessage: String?

    static func idle(currentVersion: String = AppVersion.current()) -> AppUpdateResult {
        AppUpdateResult(
            status: .idle,
            checkedAt: Date(),
            currentVersion: currentVersion,
            latestRelease: nil,
            preferredAsset: nil,
            errorMessage: nil
        )
    }

    func refreshed(at date: Date) -> AppUpdateResult {
        AppUpdateResult(
            status: status,
            checkedAt: date,
            currentVersion: currentVersion,
            latestRelease: latestRelease,
            preferredAsset: preferredAsset,
            errorMessage: errorMessage
        )
    }

    var latestVersionLabel: String? {
        latestRelease?.versionLabel
    }

    var releaseURL: URL? {
        latestRelease?.htmlURL
    }

    var preferredOpenURL: URL? {
        preferredAsset?.browserDownloadURL ?? latestRelease?.htmlURL
    }
}

struct AppUpdateCache: Codable, Equatable {
    let schemaVersion: Int
    let checkedAt: Date
    let etag: String?
    let result: AppUpdateResult
}

enum AppUpdatePromptPolicy {
    static let snoozeDuration: TimeInterval = 24 * 60 * 60

    static func shouldAutoPrompt(
        result: AppUpdateResult,
        skippedVersion: String?,
        lastPromptedVersion: String?,
        snoozedUntil: Date?,
        now: Date = Date()
    ) -> Bool {
        guard result.status == .updateAvailable,
              let version = result.latestVersionLabel,
              !version.isEmpty
        else {
            return false
        }
        if skippedVersion == version {
            return false
        }
        if lastPromptedVersion != version {
            return true
        }
        guard let snoozedUntil else {
            return false
        }
        return now >= snoozedUntil
    }
}

struct AppUpdateReleaseNotesItem: Equatable, Identifiable {
    enum Kind: Equatable {
        case heading
        case bullet
        case paragraph
    }

    let id: Int
    let kind: Kind
    let text: String
}

enum AppUpdateReleaseNotesFormatter {
    static let maximumItems = 24
    static let maximumLineCharacters = 220

    static func items(from rawBody: String) -> [AppUpdateReleaseNotesItem] {
        let normalized = rawBody
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var results: [AppUpdateReleaseNotesItem] = []
        var inCodeBlock = false
        var skippingTechnicalSection = false

        for rawLine in normalized.components(separatedBy: "\n") {
            if results.count >= maximumItems {
                break
            }
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("```") {
                inCodeBlock.toggle()
                continue
            }
            if inCodeBlock || trimmed.isEmpty {
                continue
            }
            if trimmed.hasPrefix("<!--") || trimmed == "---" || trimmed == "***" || trimmed == "___" {
                continue
            }
            // Skip raw markdown tables (typically checksum / asset SHA-256 tables).
            if trimmed.hasPrefix("|") && trimmed.hasSuffix("|") {
                continue
            }

            if trimmed.hasPrefix("#") {
                let heading = cleanInlineMarkdown(
                    trimmed.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                )
                guard !heading.isEmpty else { continue }
                let lower = heading.lowercased()
                if lower.contains("checksum") || lower.contains("sha256") || lower.contains("sha-256") || lower.contains("校验") {
                    skippingTechnicalSection = true
                    continue
                }
                skippingTechnicalSection = false
                results.append(AppUpdateReleaseNotesItem(
                    id: results.count,
                    kind: .heading,
                    text: clip(heading)
                ))
                continue
            }

            if skippingTechnicalSection {
                continue
            }

            if let bulletBody = extractBullet(from: trimmed) {
                let cleaned = cleanInlineMarkdown(bulletBody)
                guard !cleaned.isEmpty, !looksLikeChecksumLine(cleaned) else { continue }
                results.append(AppUpdateReleaseNotesItem(
                    id: results.count,
                    kind: .bullet,
                    text: clip(cleaned)
                ))
                continue
            }

            let cleaned = cleanInlineMarkdown(trimmed)
            guard !cleaned.isEmpty, !looksLikeChecksumLine(cleaned) else { continue }
            results.append(AppUpdateReleaseNotesItem(
                id: results.count,
                kind: .paragraph,
                text: clip(cleaned)
            ))
        }
        return results
    }

    private static func extractBullet(from line: String) -> String? {
        for prefix in ["- ", "* ", "• ", "+ "] {
            if line.hasPrefix(prefix) {
                return String(line.dropFirst(prefix.count))
            }
        }
        // Match ordered lists like "1. Item"
        let digits = line.prefix(while: \.isNumber)
        if !digits.isEmpty, digits.count <= 2 {
            let rest = line.dropFirst(digits.count)
            if rest.hasPrefix(". ") {
                return String(rest.dropFirst(2))
            }
        }
        return nil
    }

    private static func cleanInlineMarkdown(_ input: String) -> String {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip leading blockquote marker
        while text.hasPrefix(">") {
            text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        // Replace markdown links [label](url) with label
        if let regex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^)]+\)"#) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "$1")
        }
        text = text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text
    }

    private static func looksLikeChecksumLine(_ text: String) -> Bool {
        let lower = text.lowercased()
        if lower.contains(".sha256") { return true }
        // 64-char hex SHA-256 hash prefix
        let firstToken = lower.split(separator: " ").first.map(String.init) ?? ""
        return firstToken.count == 64 && firstToken.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    private static func clip(_ text: String) -> String {
        guard text.count > maximumLineCharacters else { return text }
        let idx = text.index(text.startIndex, offsetBy: maximumLineCharacters - 1)
        return String(text[..<idx]) + "…"
    }
}

enum AppUpdateSelfTest {
    static func run() -> Bool {
        var failures: [String] = []

        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            if !condition() {
                failures.append(message)
            }
        }

        guard let beta01 = AppVersion("v1.0.0-beta01"),
              let beta02 = AppVersion("1.0.0-beta02"),
              let stable = AppVersion("1.0.0"),
              let nextPatch = AppVersion("1.0.1")
        else {
            print("update self-test failed: version parsing returned nil")
            return false
        }

        expect(beta01 < beta02, "beta01 should be lower than beta02")
        expect(beta02 < stable, "stable should be higher than beta")
        expect(stable < nextPatch, "next patch should be higher than current stable")
        expect(AppArchitecture(assetName: "codexU-1.0.0-mac-arm64.dmg") == .arm64, "arm64 asset detection")
        expect(AppArchitecture(assetName: "codexU-1.0.0-mac-x86_64.dmg") == .x86_64, "x86_64 asset detection")

        let fixture = """
        [
          {
            "tag_name": "v1.0.0-beta03",
            "name": "codexU v1.0.0-beta03",
            "html_url": "https://github.com/shanggqm/codexU/releases/tag/v1.0.0-beta03",
            "published_at": "2026-07-09T12:00:00Z",
            "prerelease": true,
            "draft": false,
            "body": "Beta update",
            "assets": [
              {
                "name": "codexU-1.0.0-beta03-mac-arm64.dmg",
                "browser_download_url": "https://github.com/shanggqm/codexU/releases/download/v1.0.0-beta03/codexU-1.0.0-beta03-mac-arm64.dmg",
                "size": 1234,
                "content_type": "application/octet-stream"
              }
            ]
          }
        ]
        """.data(using: .utf8)!

        do {
            let releases = try AppUpdateJSON.decoder.decode([GitHubReleaseInfo].self, from: fixture)
            let result = GitHubReleaseUpdateChecker.evaluate(
                releases: releases,
                currentVersion: "1.0.0-beta02",
                includePrereleases: true,
                checkedAt: Date(timeIntervalSince1970: 0),
                architecture: .arm64
            )
            expect(result.status == .updateAvailable, "fixture should produce updateAvailable")
            expect(result.latestVersionLabel == "1.0.0-beta03", "latest version label should normalize beta03")
            expect(result.preferredAsset?.architecture == .arm64, "preferred asset should match architecture")

            let revalidated = GitHubReleaseUpdateChecker.revalidateCachedResult(
                result,
                currentVersion: "1.0.0-beta03",
                includePrereleases: true,
                checkedAt: Date(timeIntervalSince1970: 1),
                architecture: .arm64
            )
            expect(revalidated.status == .upToDate, "cached beta03 release should be up to date after installing beta03")
            expect(revalidated.currentVersion == "1.0.0-beta03", "revalidated cache should use the running app version")
            expect(revalidated.preferredAsset == nil, "up-to-date cache result should not keep a download asset")

            // Prompt frequency & snooze policy tests
            let t0 = Date(timeIntervalSince1970: 1_800_000_000)
            expect(
                AppUpdatePromptPolicy.shouldAutoPrompt(
                    result: result,
                    skippedVersion: nil,
                    lastPromptedVersion: nil,
                    snoozedUntil: nil,
                    now: t0
                ),
                "first detection of a new version should be eligible for auto-prompt"
            )
            expect(
                !AppUpdatePromptPolicy.shouldAutoPrompt(
                    result: result,
                    skippedVersion: "1.0.0-beta03",
                    lastPromptedVersion: nil,
                    snoozedUntil: nil,
                    now: t0
                ),
                "skipped version must never auto-prompt"
            )
            expect(
                !AppUpdatePromptPolicy.shouldAutoPrompt(
                    result: result,
                    skippedVersion: nil,
                    lastPromptedVersion: "1.0.0-beta03",
                    snoozedUntil: t0.addingTimeInterval(3_600),
                    now: t0
                ),
                "snoozed version must not re-prompt before snooze expires"
            )
            expect(
                AppUpdatePromptPolicy.shouldAutoPrompt(
                    result: result,
                    skippedVersion: nil,
                    lastPromptedVersion: "1.0.0-beta03",
                    snoozedUntil: t0.addingTimeInterval(-1),
                    now: t0
                ),
                "snoozed version should be eligible again once snooze expires"
            )
            expect(
                AppUpdatePromptPolicy.shouldAutoPrompt(
                    result: result,
                    skippedVersion: "1.0.0-beta02",
                    lastPromptedVersion: "1.0.0-beta02",
                    snoozedUntil: t0.addingTimeInterval(86_400),
                    now: t0
                ),
                "a strictly newer release must auto-prompt even if an older version was skipped or snoozed"
            )
            expect(
                !AppUpdatePromptPolicy.shouldAutoPrompt(
                    result: revalidated,
                    skippedVersion: nil,
                    lastPromptedVersion: nil,
                    snoozedUntil: nil,
                    now: t0
                ),
                "up-to-date result must not auto-prompt"
            )

            // Release notes cleaning tests
            let sampleBody = """
            <!-- comment -->
            ## Highlights
            - Added **Liquid Glass** update reminder with `NSWindow` support.
            - See [CHANGELOG](https://github.com/shanggqm/codexU/blob/main/CHANGELOG.md) for details.
            ### SHA256 Checksums
            - 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef codexU.dmg
            | File | SHA256 |
            | --- | --- |
            | codexU.dmg | abc |
            ## Notes
            1. Requires macOS 13+.
            """
            let formatted = AppUpdateReleaseNotesFormatter.items(from: sampleBody)
            expect(formatted.count == 5, "release notes formatter should keep 5 clean items and skip checksum section (got \(formatted.count))")
            expect(formatted.first?.kind == .heading && formatted.first?.text == "Highlights", "first heading should be preserved cleanly")
            expect(formatted.contains(where: { $0.kind == .bullet && $0.text.contains("Added Liquid Glass update reminder") }), "markdown formatting should be stripped from bullets")
            expect(formatted.contains(where: { $0.text.contains("See CHANGELOG for details.") }), "markdown links should keep display text only")
            expect(!formatted.contains(where: { $0.text.lowercased().contains("sha256") || $0.text.contains("0123456789abcdef") }), "checksum sections and raw hashes should be stripped")
        } catch {
            failures.append("fixture decode failed: \(error.localizedDescription)")
        }

        if failures.isEmpty {
            print("update self-test passed")
            return true
        }

        print("update self-test failed")
        for failure in failures {
            print("- \(failure)")
        }
        return false
    }
}

enum AppUpdateJSON {
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()
}
