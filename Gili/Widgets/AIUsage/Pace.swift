import Foundation

/// Where a limit stands against an even pace through its window, and where its current rate
/// lands at the reset. The page draws the tick from it; the priority groups and the notices
/// read `isBurningFast` and `runsOutAt`.
///
/// Every percent here is a used percent, from 0 to 100. `tick(_:)` turns it into what the bar shows.
nonisolated struct Pace: Equatable, Sendable {
    /// Too early to judge a rate before this share of the window has passed.
    static let minimumElapsed = 0.05

    /// The share of the window that has passed, from 0 to 1.
    let elapsed: Double
    /// The used percent now.
    let used: Double
    /// The used percent at the reset if the current rate holds. Nil while it's too early to tell.
    let projected: Double?
    /// When the limit runs out at the current rate. Nil when that comes after the reset.
    let runsOutAt: Date?

    /// A limit's pace. Nil without a percent, a reset or a window, outside its window, and once it's used up.
    init?(limit: PlanLimit, now: Date = .now) {
        guard let percent = limit.percent, let resetsAt = limit.resetsAt, let window = limit.window else { return nil }
        self.init(used: percent, resetsAt: resetsAt, window: window, now: now)
    }

    init?(used: Double, resetsAt: Date, window: TimeInterval, now: Date = .now) {
        let left = resetsAt.timeIntervalSince(now)
        guard window > 0, used < 100, left > 0, left <= window else { return nil }
        let passed = window - left
        let used = max(0, used)
        self.used = used
        elapsed = passed / window
        guard elapsed >= Pace.minimumElapsed else {
            projected = nil
            runsOutAt = nil
            return
        }
        let projected = used / elapsed
        self.projected = projected
        // At the current rate, the rest takes this long. Past 100% at the reset means it comes first.
        runsOutAt = projected > 100 ? now.addingTimeInterval(passed * (100 - used) / used) : nil
    }

    /// Where usage would be now at an even pace, as a used percent.
    var expected: Double { elapsed * 100 }

    /// True when the current rate runs the limit out before it resets.
    var isBurningFast: Bool { runsOutAt != nil }

    /// Where the tick sits on the bar, from 0 to 100: the even pace as used, or as left.
    func tick(_ shown: AmountShown) -> Double {
        shown == .left ? 100 - expected : expected
    }
}

// The words use the page's formatters, so they live on the main actor.
extension Pace {
    /// "At this pace: runs out in 1h 8m" or "At this pace: ends near 62%". Nil while it's too early.
    func projectionText(now: Date = .now) -> String? {
        if let runsOutAt {
            return "At this pace: runs out in \(UsageFormat.countdown(to: runsOutAt, now: now))"
        }
        guard let projected else { return nil }
        return "At this pace: ends near \(Int(projected.rounded()))%"
    }

    /// The bar's hover text: the projection, then what the tick means.
    func help(_ shown: AmountShown, now: Date = .now) -> String {
        let word = shown == .left ? "left" : "used"
        let tick = "The tick marks an even pace: \(Int(tick(shown).rounded()))% \(word) by now."
        guard let projection = projectionText(now: now) else { return "Too early to tell the pace. \(tick)" }
        return "\(projection). \(tick)"
    }
}
