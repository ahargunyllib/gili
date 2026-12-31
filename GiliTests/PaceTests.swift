import Foundation
import Testing
@testable import Gili

struct PaceTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private let fiveHours: TimeInterval = 5 * 3600

    /// A 5-hour percent limit with `left` seconds until its reset.
    private func limit(used: Double, left: TimeInterval, window: TimeInterval? = 5 * 3600) -> PlanLimit {
        PlanLimit(id: LimitID("claude", "five_hour"), title: "5-hour session", percent: used, resetsAt: now.addingTimeInterval(left), window: window)
    }

    @Test func startOfWindow() throws {
        // A minute in: the tick sits at the start, and it's too early to project.
        let pace = try #require(Pace(limit: limit(used: 3, left: fiveHours - 60), now: now))
        let leftTick: Double = 100 - pace.expected
        #expect(pace.expected < 1)
        #expect(pace.tick(.left) == leftTick)
        #expect(pace.projected == nil)
        #expect(!pace.isBurningFast)
        #expect(pace.projectionText(now: now) == nil)
    }

    @Test func middleOfWindow() throws {
        // Halfway through with 30% used: an even pace is 50%, and 30% ends near 60%.
        let pace = try #require(Pace(limit: limit(used: 30, left: fiveHours / 2), now: now))
        let half: Double = 50
        let projected: Double = 60
        #expect(pace.expected == half)
        #expect(pace.tick(.used) == half)
        #expect(pace.tick(.left) == half)
        #expect(pace.projected == projected)
        #expect(!pace.isBurningFast)
        #expect(pace.projectionText(now: now) == "At this pace: ends near 60%")
    }

    @Test func tickFollowsUsedOrLeft() throws {
        // A fifth of the way: 20% used by now, or 80% left.
        let pace = try #require(Pace(limit: limit(used: 10, left: fiveHours * 0.8), now: now))
        let used: Double = 20
        let left: Double = 80
        #expect(abs(pace.tick(.used) - used) < 0.0001)
        #expect(abs(pace.tick(.left) - left) < 0.0001)
        #expect(pace.help(.left, now: now) == "At this pace: ends near 50%. The tick marks an even pace: 80% left by now.")
    }

    @Test func endOfWindow() throws {
        // A minute before the reset: the tick sits at the end.
        let pace = try #require(Pace(limit: limit(used: 70, left: 60), now: now))
        #expect(pace.expected > 99)
        #expect(!pace.isBurningFast)
        #expect(pace.projectionText(now: now) == "At this pace: ends near 70%")
    }

    @Test func burningFast() throws {
        // 2 hours in with 60% used: the last 40% takes 1h 20m, before the reset in 3 hours.
        let pace = try #require(Pace(limit: limit(used: 60, left: 3 * 3600), now: now))
        let runsOut = now.addingTimeInterval(4800)
        let projected: Double = 150
        let landed = try #require(pace.projected)
        #expect(pace.isBurningFast)
        #expect(abs(landed - projected) < 0.0001)
        #expect(pace.runsOutAt == runsOut)
        #expect(pace.projectionText(now: now) == "At this pace: runs out in 1h 20m")
        #expect(pace.help(.used, now: now) == "At this pace: runs out in 1h 20m. The tick marks an even pace: 40% used by now.")
    }

    @Test func exactlyOnPaceIsNotBurningFast() throws {
        let pace = try #require(Pace(limit: limit(used: 50, left: fiveHours / 2), now: now))
        #expect(!pace.isBurningFast)
        #expect(pace.projectionText(now: now) == "At this pace: ends near 100%")
    }

    @Test func earlyWindowGuard() throws {
        // 4% in with 10% used would project 250%, but it's too early to call it burning fast.
        let early = try #require(Pace(limit: limit(used: 10, left: fiveHours * 0.96), now: now))
        #expect(early.projected == nil)
        #expect(!early.isBurningFast)
        #expect(early.help(.used, now: now) == "Too early to tell the pace. The tick marks an even pace: 4% used by now.")
        // Just past 5%, the same use is burning fast.
        let later = try #require(Pace(limit: limit(used: 10, left: fiveHours * 0.94), now: now))
        #expect(later.isBurningFast)
    }

    @Test func nothingUsedIsNotBurningFast() throws {
        let pace = try #require(Pace(limit: limit(used: 0, left: fiveHours / 2), now: now))
        let zero: Double = 0
        #expect(pace.projected == zero)
        #expect(!pace.isBurningFast)
        #expect(pace.projectionText(now: now) == "At this pace: ends near 0%")
    }

    @Test func usedUpHasNoPace() {
        #expect(Pace(limit: limit(used: 100, left: fiveHours / 2), now: now) == nil)
        #expect(Pace(limit: limit(used: 104, left: fiveHours / 2), now: now) == nil)
    }

    @Test func noWindowOrResetHasNoPace() {
        let noWindow = limit(used: 30, left: 3600, window: nil)
        let noReset = PlanLimit(id: LimitID("x", "y"), title: "Weekly", percent: 30, resetsAt: nil, window: 7 * 86_400)
        let noCap = PlanLimit(id: LimitID("x", "spend"), title: "Monthly", unit: .dollars, used: 3, cap: nil, resetsAt: now.addingTimeInterval(3600), window: 30 * 86_400)
        #expect(Pace(limit: noWindow, now: now) == nil)
        #expect(Pace(limit: noReset, now: now) == nil)
        #expect(Pace(limit: noCap, now: now) == nil)
    }

    @Test func outsideTheWindowHasNoPace() {
        // Past the reset, or a reset further away than one window.
        #expect(Pace(limit: limit(used: 30, left: -60), now: now) == nil)
        #expect(Pace(limit: limit(used: 30, left: fiveHours + 60), now: now) == nil)
    }

    @Test func moneyWithACapUsesItsPercent() throws {
        // $8 of $10 a quarter of the way through a month runs out early.
        let limit = PlanLimit(id: LimitID("x", "spend"), title: "Monthly", unit: .dollars, used: 8, cap: 10, resetsAt: now.addingTimeInterval(30 * 86_400 * 0.75), window: 30 * 86_400)
        let pace = try #require(Pace(limit: limit, now: now))
        #expect(pace.isBurningFast)
    }
}
