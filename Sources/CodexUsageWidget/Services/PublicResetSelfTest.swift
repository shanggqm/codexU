import Foundation

enum PublicResetSelfTest {
    static func run() -> Bool {
        let zone = TimeZone(secondsFromGMT: 8 * 3600)!
        let event = #""announced_at":"2026-12-30T01:37:03.000Z","source":{"url":"https://example.org/post"}"#
        func decode(_ fields: String) -> PublicCodexReset? {
            PublicCodexReset.decode(Data(#"{"data":{\#(fields)}}"#.utf8))
        }
        let latest = #""latest_reset":{"reset_type":"regular",\#(event)}"#
        let note = #""no_more_for_now":{"text":"Last one for a bit","tweet_url":"https://example.org/post"}"#
        let next = #""scheduled_reset":{"scheduled_for":"2026-12-31T02:00:00Z","source":{"url":"https://example.org/next"}}"#
        let scheduled = decode([latest, note, next].joined(separator: ","))
        guard decode(#""latest_reset":{"reset_type":"full",\#(event)}"#)?.title(.zh, timeZone: zone)
                == "最近公开重置 · 12月30日 09:37 · 全部套餐",
              decode(#""latest_reset":{"reset_type":"banked",\#(event)}"#)?.title(.en, timeZone: zone)
                == "Last public reset · Dec 30 09:37 · Banked",
              decode(latest + "," + note)?.title(.en, timeZone: zone)
                == "Last public reset · Dec 30 09:37 · “Last one for a bit”",
              decode(latest + #","no_more_for_now":{"observed_at":"2026-12-31T00:00:00Z","text":"Later"}"#)?.quote == "Later",
              decode(latest + #","no_more_for_now":{"observed_at":"2026-12-29T00:00:00Z","text":"Old"}"#)?.quote == nil,
              scheduled?.title(.zh, timeZone: zone) == "已宣布重置 · 12月31日 10:00",
              scheduled?.source.absoluteString == "https://example.org/next",
              decode(latest.replacingOccurrences(of: "https:", with: "file:")) == nil,
              decode("!") == nil, decode("") == nil, decode(#""latest_reset":null"#) == nil else {
            print("Public reset self-test failed")
            return false
        }
        print("Public reset self-test passed")
        return true
    }
}
