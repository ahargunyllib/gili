import Foundation
import Testing
@testable import Gili

struct UsageDisplayTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func later(_ seconds: TimeInterval) -> Date {
        now.addingTimeInterval(seconds)
    }

    // MARK: Countdown

    @Test func countdownInMinutes() {
        let fortyFive: String = UsageFormat.countdown(to: later(2700), now: now)
        let halfMinute: String = UsageFormat.countdown(to: later(30), now: now)
        #expect(fortyFive == "45m")
        // Minutes round up, so a reset under a minute away never reads "0m".
        #expect(halfMinute == "1m")
    }

    @Test func countdownInHoursAndMinutes() {
        let seconds: TimeInterval = 15_120 // 4h 12m
        let wholeHours: TimeInterval = 10_800
        #expect(UsageFormat.countdown(to: later(seconds), now: now) == "4h 12m")
        #expect(UsageFormat.countdown(to: later(wholeHours), now: now) == "3h")
    }

    @Test func countdownInDaysAndHours() {
        let seconds: TimeInterval = 191_999 // 2d 5h 19m 59s
        let wholeDays: TimeInterval = 259_200
        #expect(UsageFormat.countdown(to: later(seconds), now: now) == "2d 5h")
        #expect(UsageFormat.countdown(to: later(wholeDays), now: now) == "3d")
    }

    @Test func countdownAtOrAfterTheReset() {
        #expect(UsageFormat.countdown(to: now, now: now) == "now")
        #expect(UsageFormat.countdown(to: later(-600), now: now) == "now")
    }

    @Test func resetLineFollowsTheChoice() {
        let seconds: TimeInterval = 15_120 // 4h 12m
        let british = Locale(identifier: "en_GB")
        #expect(UsageFormat.resetLine(later(seconds), shown: .countdown, now: now) == "Resets in 4h 12m")
        #expect(UsageFormat.resetLine(later(-5), shown: .countdown, now: now) == "Resets now")
        let exact = UsageFormat.resetLine(later(seconds), shown: .exact, now: now, locale: british, clock: .twentyFourHour)
        let expected = "Resets \(UsageFormat.reset(later(seconds), now: now, locale: british, clock: .twentyFourHour))"
        #expect(exact == expected)
    }

    // MARK: Used or left

    @Test func percentUsedOrLeft() {
        let limit = PlanLimit(id: LimitID("claude", "five_hour"), title: "5-hour session", percent: 34)
        let left: Double = 66
        let used: Double = 34
        #expect(limit.amount(.left) == left)
        #expect(limit.amount(.used) == used)
        #expect(limit.amountText(.left) == "66% left")
        #expect(limit.amountText(.used) == "34% used")
        #expect(limit.barPercent(.left) == left)
        #expect(limit.barPercent(.used) == used)
    }

    @Test func leftNeverGoesUnderZero() {
        let limit = PlanLimit(id: LimitID("claude", "five_hour"), title: "5-hour session", percent: 104)
        let zero: Double = 0
        let full: Double = 100
        #expect(limit.amount(.left) == zero)
        #expect(limit.barPercent(.left) == zero)
        #expect(limit.barPercent(.used) == full)
    }

    @Test func moneyWithACap() {
        let limit = PlanLimit(id: LimitID("x", "spend"), title: "Monthly", unit: .dollars, used: 3.2, cap: 10, resetsAt: nil, window: nil)
        let left: Double = 6.8
        #expect(abs(limit.amount(.left) - left) < 0.0001)
        #expect(limit.amountText(.left) == "$6.80 of $10.00 left")
        #expect(limit.amountText(.used) == "$3.20 of $10.00 used")
    }

    @Test func countWithACap() {
        let limit = PlanLimit(id: LimitID("x", "requests"), title: "Daily", unit: .count("requests"), used: 12, cap: 50, resetsAt: nil, window: nil)
        let left: Double = 38
        let leftBar: Double = 76
        #expect(limit.amount(.left) == left)
        #expect(limit.amountText(.left) == "38 of 50 requests left")
        #expect(limit.amountText(.used) == "12 of 50 requests used")
        #expect(limit.barPercent(.left) == leftBar)
    }

    @Test func noCapAlwaysShowsUsed() {
        let limit = PlanLimit(id: LimitID("x", "spend"), title: "Spend", unit: .dollars, used: 3.2, cap: nil, resetsAt: nil, window: nil)
        #expect(limit.shows(.left) == .used)
        #expect(limit.amountText(.left) == "$3.20 used")
        #expect(limit.barPercent(.left) == nil)
    }

    @Test func balanceWithATotalShowsUsed() {
        let balance = OpenRouterCredits(totalCredits: 20, totalUsage: 7.35, fetchedAt: now).usage.balances[0]
        let used: Double = 7.35
        #expect(abs(balance.amount(.used) - used) < 0.0001)
        #expect(balance.amountText(.left) == "$12.65 left")
        #expect(balance.amountText(.used) == "$7.35 of $20.00 used")
    }

    @Test func balanceWithoutATotalAlwaysShowsLeft() {
        let credits = PlanBalance(id: LimitID("codex", "credits"), amount: 12.5, unit: .count("credits"))
        #expect(credits.shows(.used) == .left)
        #expect(credits.amountText(.used) == "12.5 credits left")
    }

    // MARK: Stale

    @Test func staleAfterTwoRefreshes() {
        let refresh: TimeInterval = 300
        let justUnder: TimeInterval = 600
        let over: TimeInterval = 601
        #expect(!PlanUsage.isStale(readAt: now, refresh: refresh, now: later(justUnder)))
        #expect(PlanUsage.isStale(readAt: now, refresh: refresh, now: later(over)))
        #expect(!PlanUsage.isStale(readAt: now, refresh: refresh, now: now))
    }

    // MARK: Saved choices

    @Test func leftAndCountdownByDefault() throws {
        let defaults = try #require(UserDefaults(suiteName: "gili-display-\(UUID().uuidString)"))
        let service = AIUsageService(storage: WidgetStorage(widgetID: "aiusage", defaults: defaults), island: Island(), t3URL: URL(filePath: "/nonexistent"))
        #expect(service.display.amount == .left)
        #expect(service.display.reset == .countdown)
    }

    @Test func choicesSurviveARelaunch() throws {
        let defaults = try #require(UserDefaults(suiteName: "gili-display-\(UUID().uuidString)"))
        let storage = WidgetStorage(widgetID: "aiusage", defaults: defaults)
        let service = AIUsageService(storage: storage, island: Island(), t3URL: URL(filePath: "/nonexistent"))
        service.display.toggleAmount()
        service.display.toggleReset()
        let again = AIUsageService(storage: storage, island: Island(), t3URL: URL(filePath: "/nonexistent"))
        #expect(again.display.amount == .used)
        #expect(again.display.reset == .exact)
        again.display.toggleAmount()
        #expect(UsageDisplay(storage: storage).amount == .left)
    }
}
