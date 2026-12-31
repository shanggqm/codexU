import Foundation

struct PublicCodexReset: Equatable {
    let date: Date
    let source: URL
    let scheduled: Bool
    let banked: Bool
    let scope: String?
    let quote: String?

    static func decode(_ data: Data) -> Self? {
        typealias Object = [String: Any]
        guard let root = try? JSONSerialization.jsonObject(with: data) as? Object,
              let status = root["data"] as? Object else { return nil }

        func timestamp(_ value: Any?) -> Date? {
            guard let string = value as? String else { return nil }
            return (try? Date(string, strategy: .iso8601.time(includingFractionalSeconds: true)))
                ?? (try? Date(string, strategy: .iso8601))
        }

        for scheduled in [true, false] {
            guard let event = status[scheduled ? "scheduled_reset" : "latest_reset"] as? Object,
                  let date = timestamp(event[scheduled ? "scheduled_for" : "announced_at"]),
                  let source = event["source"] as? Object,
                  let link = source["url"] as? String, let url = URL(string: link),
                  url.scheme == "https", url.host?.isEmpty == false, url.user == nil else { continue }

            var quote: String?
            if !scheduled, let note = status["no_more_for_now"] as? Object,
               note["tweet_url"] as? String == link || (timestamp(note["observed_at"]) ?? .distantPast) >= date,
               let text = note["text"] as? String {
                let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                if !words.isEmpty { quote = words }
            }
            // The compatibility feed uses "regular" for both full and partial resets.
            let type = event["reset_type"] as? String
            let scope = event["scope"] as? String ?? (type == "full" ? "all" : nil)
            return Self(date: date, source: url, scheduled: scheduled, banked: type == "banked",
                        scope: scope, quote: quote)
        }
        return nil
    }

    func title(_ language: WidgetLanguage, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language.text("zh_CN", "en_US_POSIX"))
        formatter.timeZone = timeZone
        formatter.dateFormat = language.text("M月d日 HH:mm", "MMM d HH:mm")
        let label = scheduled ? language.text("已宣布重置", "Reset announced for")
                              : language.text("最近公开重置", "Last public reset")
        var parts = [label, formatter.string(from: date)]
        if banked { parts.append(language.text("可留待使用", "Banked")) }
        if scope == "all" { parts.append(language.text("全部套餐", "All plans")) }
        if scope == "subset" { parts.append(language.text("部分用户", "Some users")) }
        if let quote { parts.append("“\(quote)”") }
        return parts.joined(separator: " · ")
    }
}

enum PublicResetFeed {
    private static let cacheKey = "codexU.publicReset.response"
    private static let attemptKey = "codexU.publicReset.attempt"
    private static let interval: TimeInterval = 15 * 60

    static var cached: PublicCodexReset? {
        UserDefaults.standard.data(forKey: cacheKey).flatMap(PublicCodexReset.decode)
    }

    @MainActor
    static func observe(_ update: (PublicCodexReset) -> Void) async {
        let defaults = UserDefaults.standard
        while !Task.isCancelled {
            if let last = defaults.object(forKey: attemptKey) as? Date {
                let remaining = interval + last.timeIntervalSinceNow
                if remaining > 0 {
                    try? await Task.sleep(for: .seconds(min(interval, remaining)), tolerance: .seconds(10))
                    continue
                }
            }
            defaults.set(Date(), forKey: attemptKey)
            if let data = try? await fetch(), let reset = PublicCodexReset.decode(data) {
                defaults.set(data, forKey: cacheKey)
                update(reset)
            }
        }
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    private static func fetch() async throws -> Data? {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let url = URL(string: "https://gpt-resets.com/api/v1/status?format=codex-resets&ref=gh-codexu")!
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("codexU/\(AppVersion.current())", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request, delegate: NoRedirects())
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 64 * 1024 else { return nil }
        return data
    }
}
