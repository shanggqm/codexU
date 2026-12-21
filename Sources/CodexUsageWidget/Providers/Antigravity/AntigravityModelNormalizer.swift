import Foundation

enum AntigravityModelNormalizer {
    private static let effortSuffixes = [
        "-tiered-xhigh", "-tiered-high", "-tiered-medium", "-tiered-low",
        "-thinking", "-xhigh", "-high", "-medium", "-low", "-max", "-none"
    ]

    /// Strips a single trailing reasoning-effort suffix (`gemini-4-neon-xhigh` -> `gemini-4-neon`,
    /// `claude-opus-5-5-high` -> `claude-opus-5-5`). Empty/nil returns `""` (reference-priced).
    static func normalize(_ raw: String?) -> String {
        guard let raw else { return "" }
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty else { return "" }
        for suffix in effortSuffixes {
            if value.hasSuffix(suffix) && value.count > suffix.count {
                value.removeLast(suffix.count)
                break
            }
        }
        return value
    }
}

enum AntigravityDateParser {
    private static let lock = NSLock()
    private static let isoFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let isoBasic: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// Parses RFC3339 (`2026-12-16T04:09:38Z`) and SQLite datetime (`2026-12-16 04:09:19.991994+00:00`).
    static func parse(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized: String
        if trimmed.count >= 11 {
            let idx = trimmed.index(trimmed.startIndex, offsetBy: 10)
            if trimmed[idx] == " " {
                normalized = trimmed.replacingCharacters(in: idx...idx, with: "T")
            } else {
                normalized = trimmed
            }
        } else {
            normalized = trimmed
        }
        lock.lock()
        defer { lock.unlock() }
        return isoFractional.date(from: normalized) ?? isoBasic.date(from: normalized)
    }

    static func parseEpochMs(_ raw: String) -> Int64? {
        parse(raw).map { Int64($0.timeIntervalSince1970 * 1000) }
    }
}

enum AntigravitySourceRoots {
    static let relativePaths = [
        ".gemini/antigravity",
        ".gemini/antigravity-cli",
        ".gemini/antigravity-ide"
    ]

    static func existingRoots(home: URL) -> [URL] {
        var seen = Set<String>()
        var roots: [URL] = []
        for rel in relativePaths {
            let candidate = home.appendingPathComponent(rel, isDirectory: true)
            guard let resolved = SymlinkSafeFileSystem.resolvedDirectoryURL(at: candidate) else {
                continue
            }
            if seen.insert(resolved.path).inserted {
                roots.append(resolved)
            }
        }
        return roots
    }

    static func primaryWorkspacePath(from rawJSON: String?) -> String {
        guard let rawJSON, let data = rawJSON.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [String],
              let first = array.first?.trimmingCharacters(in: .whitespacesAndNewlines),
              !first.isEmpty else {
            return ""
        }
        if first.hasPrefix("file://"), let url = URL(string: first) {
            return url.path
        }
        return first
    }
}

func antigravityToolCategory(for toolName: String) -> String {
    let lower = toolName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    switch lower {
    case "read_file", "view_file", "grep_search", "find_by_name", "list_dir":
        return "Read"
    case "edit_file", "write_file", "replace_file_content", "multi_replace_file_content":
        return "Edit"
    case "run_command", "command_status", "send_command_input", "manage_task":
        return "Shell"
    case "search_web", "read_url_content", "webview_browser":
        return "Web"
    case "invoke_subagent", "define_subagent", "manage_subagents", "send_message", "swarm", "run_workflow":
        return "Agent"
    case "update_focus", "update_steps", "ask_question", "schedule":
        return "Plan"
    case "generate_image":
        return "Media"
    default:
        if lower.hasPrefix("mcp_") || lower.contains("__") {
            return "MCP"
        }
        return "Tool"
    }
}

struct AntigravitySkillReference: Equatable {
    let path: String
    let name: String
    let sourceLabel: String
}

enum AntigravitySkillPathParser {
    private static let readToolNames: Set<String> = ["read_file", "view_file"]
    private static let pathArgKeys = ["Path", "path", "AbsolutePath", "absolutePath"]

    /// Extracts a `SKILL.md` reference from an Antigravity tool call.
    /// Real Antigravity `transcript.jsonl` encodes tool `args` string values as JSON literals
    /// (e.g. `"\"/path/to/skill/SKILL.md\""`), so we unwrap surrounding JSON quotes cleanly.
    static func extract(toolName: String, args: [String: Any]) -> AntigravitySkillReference? {
        let lowerTool = toolName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard readToolNames.contains(lowerTool) else { return nil }

        var rawCandidate: String?
        for key in pathArgKeys {
            if let value = args[key] as? String {
                rawCandidate = value
                break
            }
        }
        guard let rawCandidate else { return nil }
        let normalized = unquotePath(rawCandidate)
        guard !normalized.isEmpty, normalized.lowercased().hasSuffix("/skill.md") else { return nil }

        let expanded: String
        if normalized.hasPrefix("~/") {
            expanded = NSHomeDirectory() + String(normalized.dropFirst())
        } else {
            expanded = normalized
        }
        guard expanded.hasPrefix("/") else { return nil }

        let skillURL = URL(fileURLWithPath: expanded).standardizedFileURL
        let skillName = skillURL.deletingLastPathComponent().lastPathComponent
        guard !skillName.isEmpty, skillName != "/" else { return nil }

        return AntigravitySkillReference(
            path: skillURL.path,
            name: skillName,
            sourceLabel: sourceLabel(for: skillURL.path)
        )
    }

    static func unquotePath(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, trimmed.first == "\"", trimmed.last == "\"" else {
            return trimmed
        }
        if let data = trimmed.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(String.self, from: data) {
            return decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func sourceLabel(for path: String) -> String {
        if path.contains("/.gemini/antigravity/builtin/skills/") {
            return "builtin"
        }
        if path.contains("/.gemini/config/plugins/") {
            return "plugin"
        }
        if path.contains("/.agents/skills/") {
            return "agents"
        }
        if path.contains("/.gemini/antigravity/skills/") {
            return "personal"
        }
        return "Antigravity"
    }
}
