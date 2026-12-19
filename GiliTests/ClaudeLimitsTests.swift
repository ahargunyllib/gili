import Foundation
import Testing
@testable import Gili

struct ClaudeLimitsTests {
    @Test func parsesWindowsInOrderAndSkipsNull() throws {
        let data = Data("""
        {"five_hour":{"utilization":42.0,"resets_at":"2026-12-12T07:00:00.123456+00:00"},
         "seven_day":{"utilization":81,"resets_at":"2026-12-15T01:00:00+00:00"},
         "seven_day_opus":null,
         "extra_usage":{"is_enabled":false}}
        """.utf8)
        let windows = try #require(ClaudeLimits.parseWindows(data))
        #expect(windows.map(\.id) == ["five_hour", "seven_day"])
        #expect(windows[0].percent == 42)
        #expect(windows[0].resetsAt == ISO8601DateFormatter().date(from: "2026-12-12T07:00:00Z")?.addingTimeInterval(0.123456))
        #expect(windows[1].title == "Weekly")
    }

    @Test func unknownShapeIsNil() {
        #expect(ClaudeLimits.parseWindows(Data(#"{"something":"else"}"#.utf8)) == nil)
        #expect(ClaudeLimits.parseWindows(Data("not json".utf8)) == nil)
    }

    @Test func readsCredentialsAndPlan() throws {
        let data = Data("""
        {"claudeAiOauth":{"accessToken":"token","refreshToken":"r","expiresAt":1796000000000,
         "scopes":["user:inference"],"subscriptionType":"max","rateLimitTier":"default_claude_max_20x"}}
        """.utf8)
        let credentials = try #require(ClaudeCredentials.parse(data))
        #expect(credentials.accessToken == "token")
        #expect(credentials.expiresAt == Date(timeIntervalSince1970: 1_796_000_000))
        #expect(credentials.plan == "Max 20×")
        #expect(ClaudeCredentials.parse(Data(#"{"claudeAiOauth":{}}"#.utf8)) == nil)
    }

    @Test func planNames() {
        #expect(ClaudeCredentials.planName(subscription: "max", tier: "default_claude_max_5x") == "Max 5×")
        #expect(ClaudeCredentials.planName(subscription: "pro", tier: "default_claude_pro") == "Pro")
        #expect(ClaudeCredentials.planName(subscription: "max", tier: nil) == "Max")
        #expect(ClaudeCredentials.planName(subscription: nil, tier: "x") == nil)
    }

    @Test func expiredTokenIsNotSent() async {
        let credentials = ClaudeCredentials(accessToken: "t", expiresAt: .distantPast, plan: nil)
        await #expect(throws: ClaudeLimitsClient.Failure.expired) {
            try await ClaudeLimitsClient().fetch(credentials)
        }
    }

    @Test func backsOffOnRateLimit() {
        let interval = ClaudeLimitsPolicy.interval
        #expect(ClaudeLimitsPolicy.backoff(after: interval, retryAfter: nil) == 2 * interval)
        #expect(ClaudeLimitsPolicy.backoff(after: interval, retryAfter: 1800) == 1800)
        #expect(ClaudeLimitsPolicy.backoff(after: 50 * 60, retryAfter: nil) == ClaudeLimitsPolicy.maxBackoff)
    }

    @Test func warningThresholds() {
        #expect(ClaudeLimitsPolicy.threshold(for: 79.9) == nil)
        #expect(ClaudeLimitsPolicy.threshold(for: 80) == 80)
        #expect(ClaudeLimitsPolicy.threshold(for: 96) == 95)
    }

    @Test func formatsResetTimes() {
        var calendar = Calendar.current
        calendar.timeZone = .current
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 10))!
        let later = calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 14, minute: 30))!
        let monday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 9))!
        let british = Locale(identifier: "en_GB")
        #expect(UsageFormat.reset(later, now: now, locale: british) == "14:30")
        // The locale picks the hour digits, and ICU versions differ: "Mon 9:00" or "Mon 09:00".
        let monday9 = UsageFormat.reset(monday, now: now, locale: british)
        #expect(monday9.hasPrefix("Mon ") && monday9.hasSuffix("9:00"))
    }

    @Test func perModelWindowsHaveShortTitles() {
        #expect(ClaudeLimits.Window(id: "seven_day_opus", title: "Weekly Opus", percent: 1).shortTitle == "Opus")
        #expect(ClaudeLimits.Window(id: "five_hour", title: "5-hour session", percent: 1).shortTitle == "5-hour session")
    }
}
