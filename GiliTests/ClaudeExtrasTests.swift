import Foundation
import Testing
@testable import Gili

/// Fable weekly, extra usage and Ultra (#157), from a saved usage response with made-up numbers.
struct ClaudeExtrasTests {
    private static let week: TimeInterval = 7 * 86_400

    /// `Fixtures/claude-usage.json`: the real response's shape, with fake numbers. It also has a
    /// `seven_day_sonnet` block, which came back null on the real read, to show both kinds side by side.
    private func fixture() throws -> Data {
        let url = try #require(Bundle(for: FixtureToken.self).url(forResource: "claude-usage", withExtension: "json"))
        return try Data(contentsOf: url)
    }

    private func json(_ text: String) -> Data { Data(text.utf8) }

    @Test func parsesEveryBlockOfASavedResponse() throws {
        let limits = try #require(ClaudeLimits.parseLimits(try fixture()))
        let ids = ["claude.five_hour", "claude.seven_day", "claude.seven_day_sonnet", "claude.fable", "claude.extra"]
        #expect(limits.map(\.id.description) == ids)
        let percents: [Double?] = [42, 61, 9, 23, 24.68]
        #expect(limits.map(\.percent) == percents)
    }

    @Test func fableWeeklyComesFromTheScopedEntry() throws {
        let limits = try #require(ClaudeLimits.parseLimits(try fixture()))
        let fable = try #require(limits.first { $0.id == LimitID("claude", "fable") })
        let reset = try #require(ClaudeLimits.parseDate("2027-01-08T01:00:00+00:00"))
        #expect(fable.title == "Weekly Fable")
        #expect(fable.shortTitle == "Fable")
        #expect(fable.unit == .percent)
        #expect(fable.resetsAt == reset)
        #expect(fable.window == Self.week)
    }

    @Test func extraUsageIsSpendAgainstTheMonthlyLimit() throws {
        let limits = try #require(ClaudeLimits.parseLimits(try fixture()))
        let extra = try #require(limits.last)
        let cap: Double? = 50
        #expect(extra.id == LimitID("claude", "extra"))
        #expect(extra.title == "Extra usage")
        #expect(extra.unit == .dollars)
        #expect(extra.used == 12.34)
        #expect(extra.cap == cap)
        #expect(extra.resetsAt == nil)
        #expect(extra.amountText(.left) == "$37.66 of $50.00 left")
    }

    @Test func extraUsageWithNoMonthlyLimitHasNoCap() throws {
        let data = json(#"{"seven_day":{"utilization":5},"extra_usage":{"is_enabled":true,"monthly_limit":null,"used_credits":875,"currency":"USD","decimal_places":2}}"#)
        let extra = try #require(ClaudeLimits.parseLimits(data)?.last)
        #expect(extra.cap == nil)
        #expect(extra.percent == nil)
        #expect(extra.amountText(.left) == "$8.75 used")
    }

    @Test func extraUsageKeepsItsCurrency() throws {
        let euros = json(#"{"seven_day":{"utilization":5},"extra_usage":{"is_enabled":true,"monthly_limit":2000,"used_credits":1234,"currency":"EUR","decimal_places":2}}"#)
        let extra = try #require(ClaudeLimits.parseLimits(euros)?.last)
        #expect(extra.unit == .money("EUR"))
        #expect(extra.amountText(.used) == "€12.34 of €20.00 used")
        #expect(extra.shortAmountText(.left) == "€7.66")

        let yen = json(#"{"seven_day":{"utilization":5},"extra_usage":{"is_enabled":true,"monthly_limit":5000,"used_credits":1200,"currency":"JPY","decimal_places":0}}"#)
        let inYen = try #require(ClaudeLimits.parseLimits(yen)?.last)
        let cap: Double? = 5000
        #expect(inYen.used == 1200)
        #expect(inYen.cap == cap)
    }

    @Test func enterpriseCallsItSpend() throws {
        let limits = try #require(ClaudeLimits.parseLimits(try fixture(), plan: "Enterprise"))
        #expect(limits.last?.title == "Spend")
        #expect(limits.last?.id == LimitID("claude", "extra"))
    }

    @Test func missingBlocksLeaveTheirRowsOut() throws {
        let plain = json(#"{"five_hour":{"utilization":10},"seven_day":{"utilization":20},"seven_day_opus":null}"#)
        let ids = ["claude.five_hour", "claude.seven_day"]
        #expect(ClaudeLimits.parseLimits(plain)?.map(\.id.description) == ids)

        // Null, empty or turned off: still only the two windows.
        let empty = json("""
        {"five_hour":{"utilization":10},"seven_day":{"utilization":20},
         "limits":[],"extra_usage":{"is_enabled":false,"monthly_limit":null,"used_credits":null}}
        """)
        #expect(ClaudeLimits.parseLimits(empty)?.map(\.id.description) == ids)
        let nulls = json(#"{"five_hour":{"utilization":10},"seven_day":{"utilization":20},"limits":null,"extra_usage":null}"#)
        #expect(ClaudeLimits.parseLimits(nulls)?.map(\.id.description) == ids)
    }

    @Test func onlyModelScopedWeeklyEntriesBecomeRows() throws {
        // `session` and `weekly_all` repeat the windows above. An entry with no model or no percent is skipped.
        let data = json("""
        {"seven_day":{"utilization":20},
         "limits":[
           {"kind":"session","percent":10,"scope":null},
           {"kind":"weekly_all","percent":20,"scope":null},
           {"kind":"weekly_scoped","percent":30,"scope":{"model":null,"surface":{"display_name":"Cowork"}}},
           {"kind":"weekly_scoped","scope":{"model":{"display_name":"Haiku"}}},
           {"kind":"weekly_scoped","percent":40,"resets_at":1799000000,"scope":{"model":{"id":null,"display_name":"Opus 6"}}}
         ]}
        """)
        let limits = try #require(ClaudeLimits.parseLimits(data))
        let ids = ["claude.seven_day", "claude.opus_6"]
        #expect(limits.map(\.id.description) == ids)
        let reset = Date(timeIntervalSince1970: 1_799_000_000)
        #expect(limits[1].title == "Weekly Opus 6")
        #expect(limits[1].resetsAt == reset)
    }

    @Test func aModelWithItsOwnBlockKeepsOneRow() throws {
        let data = json("""
        {"seven_day":{"utilization":20},"seven_day_opus":{"utilization":15},
         "limits":[{"kind":"weekly_scoped","percent":15,"scope":{"model":{"display_name":"Opus"}},"scope_key":"opus"}]}
        """)
        let ids = ["claude.seven_day", "claude.seven_day_opus"]
        #expect(ClaudeLimits.parseLimits(data)?.map(\.id.description) == ids)
    }

    @Test func ultraHasNoFiveHourRow() throws {
        let limits = try #require(ClaudeLimits.parseLimits(try fixture(), plan: ClaudeLimits.ultra))
        let ids = ["claude.seven_day", "claude.seven_day_sonnet", "claude.fable", "claude.extra"]
        #expect(limits.map(\.id.description) == ids)
        // Every other plan keeps it.
        let max = try #require(ClaudeLimits.parseLimits(try fixture(), plan: "Max 20×"))
        #expect(max.first?.id == LimitID("claude", "five_hour"))
    }

    @Test func ultraPlanName() {
        #expect(ClaudeCredentials.planName(subscription: "ultra", tier: nil) == "Ultra")
        #expect(ClaudeCredentials.planName(subscription: "max", tier: "default_claude_ultra") == "Ultra")
        #expect(ClaudeCredentials.planName(subscription: "max", tier: "default_claude_max_20x") == "Max 20×")
        #expect(ClaudeCredentials.planName(subscription: "team", tier: "default_claude_max_5x") == "Team 5×")
    }

    @Test func datesAreTextOrSecondsOrMilliseconds() {
        let date = Date(timeIntervalSince1970: 1_799_000_000)
        #expect(ClaudeLimits.date("2027-01-03T18:13:20Z") == date)
        #expect(ClaudeLimits.date(NSNumber(value: 1_799_000_000)) == date)
        #expect(ClaudeLimits.date(NSNumber(value: 1_799_000_000_000.0)) == date)
        #expect(ClaudeLimits.date(nil) == nil)
    }

    @Test func extraUsageIsARealLimitButNeverUseItOrLoseIt() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let nearCap = PlanLimit(id: LimitID("claude", "extra"), title: "Extra usage", unit: .money("EUR"), used: 45, cap: 50, resetsAt: nil, window: nil)
        #expect(PriorityBoard.group(of: nearCap, warningLevel: 30, now: now) == .runningOut)
        let fresh = PlanLimit(id: LimitID("claude", "extra"), title: "Extra usage", unit: .money("EUR"), used: 1, cap: 50,
                              resetsAt: now.addingTimeInterval(3600), window: 30 * 86_400)
        #expect(!PlanNotice.isUseItOrLoseIt(fresh, now: now))
        let noCap = PlanLimit(id: LimitID("claude", "extra"), title: "Extra usage", unit: .dollars, used: 400, cap: nil, resetsAt: nil, window: nil)
        #expect(PriorityBoard.group(of: noCap, warningLevel: 30, now: now) == .allClear)
        #expect(Pace(limit: noCap, now: now) == nil)
    }

    @Test func moneyLimitsSurviveTheCache() throws {
        let usage = PlanUsage(plan: "Pro", limits: [
            PlanLimit(id: LimitID("claude", "extra"), title: "Extra usage", unit: .money("EUR"), used: 3, cap: 10, resetsAt: nil, window: nil),
        ], fetchedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let decoded = try JSONDecoder().decode(PlanUsage.self, from: JSONEncoder().encode(usage))
        #expect(decoded == usage)
    }
}

private final class FixtureToken {}
