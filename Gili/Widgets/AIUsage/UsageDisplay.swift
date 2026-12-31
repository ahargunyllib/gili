import Foundation

/// Whether amounts show what is used or what is left.
nonisolated enum AmountShown: String, Codable, Sendable {
    case left, used
}

/// Whether resets show a countdown, like "4h 12m", or the exact time.
nonisolated enum ResetShown: String, Codable, Sendable {
    case countdown, exact
}

/// The two display switches of the AI page. Clicking any amount or reset flips one for every
/// card. Both are saved, so they survive a relaunch. Only the display changes: notices keep
/// working on the used percent.
@Observable
final class UsageDisplay {
    /// Left by default.
    var amount: AmountShown {
        didSet { storage.set(amount.rawValue, for: "amountShown") }
    }

    /// A countdown by default.
    var reset: ResetShown {
        didSet { storage.set(reset.rawValue, for: "resetShown") }
    }

    @ObservationIgnored private let storage: WidgetStorage

    init(storage: WidgetStorage) {
        self.storage = storage
        amount = storage.string("amountShown").flatMap(AmountShown.init(rawValue:)) ?? .left
        reset = storage.string("resetShown").flatMap(ResetShown.init(rawValue:)) ?? .countdown
    }

    func toggleAmount() {
        amount = amount == .left ? .used : .left
    }

    func toggleReset() {
        reset = reset == .countdown ? .exact : .countdown
    }
}

// MARK: Used or left

extension PlanLimit {
    /// The most that can be used: 100 for a percent, else the cap. Nil when there is no cap.
    var total: Double? {
        unit == .percent ? 100 : cap
    }

    /// What the amount really shows. Left needs a total, so a limit with no cap shows used.
    func shows(_ choice: AmountShown) -> AmountShown {
        choice == .left && total == nil ? .used : choice
    }

    /// The amount used or left, in the limit's unit. Left never goes under zero.
    func amount(_ choice: AmountShown) -> Double {
        switch shows(choice) {
        case .used: used
        case .left: max(0, (total ?? 0) - used)
        }
    }

    /// How full the bar is, from 0 to 100: the used or left share. Nil with no cap.
    func barPercent(_ choice: AmountShown) -> Double? {
        guard let percent else { return nil }
        return shows(choice) == .left ? max(0, 100 - percent) : min(percent, 100)
    }

    /// "66% left", "$6.80 of $10 left", "38 of 50 credits left", or "12 credits used" with no cap.
    func amountText(_ choice: AmountShown) -> String {
        let shown = shows(choice)
        let suffix = shown == .left ? "left" : "used"
        let value = amount(choice)
        switch unit {
        case .percent:
            return "\(Int(value.rounded()))% \(suffix)"
        case .dollars, .money:
            let figure = UsageFormat.money(value, unit)
            return cap.map { "\(figure) of \(UsageFormat.money($0, unit)) \(suffix)" } ?? "\(figure) \(suffix)"
        case .count(let noun):
            let figure = UsageFormat.count(value)
            return cap.map { "\(figure) of \(UsageFormat.count($0)) \(noun) \(suffix)" } ?? "\(figure) \(noun) \(suffix)"
        }
    }

    /// The number alone, for the short per-model line: "66%" or "$6.80".
    func shortAmountText(_ choice: AmountShown) -> String {
        let value = amount(choice)
        switch unit {
        case .percent: return "\(Int(value.rounded()))%"
        case .dollars, .money: return UsageFormat.money(value, unit)
        case .count: return UsageFormat.count(value)
        }
    }
}

extension PlanLimit {
    /// Each account's amount on a merged limit, one line each, like "Claude 2: 40% left".
    /// Nil on any other limit.
    func sharesText(_ choice: AmountShown) -> String? {
        guard let shares, !shares.isEmpty else { return nil }
        return shares.map { share in
            var part = self
            part.used = share.used
            part.cap = share.cap
            part.shares = nil
            return "\(share.name): \(part.amountText(choice))"
        }.joined(separator: "\n")
    }
}

extension PlanBalance {
    /// What the balance really shows. Used needs the total it started from, so a balance
    /// without one, like Codex credits, always shows left.
    func shows(_ choice: AmountShown) -> AmountShown {
        choice == .used && total == nil ? .left : choice
    }

    /// The amount left, or used out of the total.
    func amount(_ choice: AmountShown) -> Double {
        switch shows(choice) {
        case .left: amount
        case .used: (total ?? amount) - amount
        }
    }

    /// The figure alone, in the balance's unit: "$12.65" or "12.5 credits".
    func figure(_ value: Double) -> String {
        switch unit {
        case .dollars, .money: UsageFormat.money(value, unit)
        case .count(let noun): "\(UsageFormat.count(value)) \(noun)"
        case .percent: "\(Int(value.rounded()))%"
        }
    }

    /// "$12.65 left" or "$7.35 of $20 used".
    func amountText(_ choice: AmountShown) -> String {
        "\(figure(amount(choice))) \(caption(choice))"
    }

    /// The words after the figure: "left", or "of $20 used".
    func caption(_ choice: AmountShown) -> String {
        guard shows(choice) == .used, let total else { return "left" }
        return "of \(figure(total)) used"
    }
}

// MARK: Stale

extension PlanUsage {
    /// True when the last good read is older than two refreshes, so the card shows a clock.
    static func isStale(readAt: Date, refresh: TimeInterval, now: Date = .now) -> Bool {
        now.timeIntervalSince(readAt) > 2 * refresh
    }
}

// MARK: Resets

extension UsageFormat {
    /// "45m", "4h 12m" or "2d 5h" until the date, or "now" once it has passed.
    /// Minutes round up, so 30 seconds away reads "1m", not "0m".
    static func countdown(to date: Date, now: Date = .now) -> String {
        let seconds = date.timeIntervalSince(now)
        guard seconds > 0 else { return "now" }
        let minutes = Int((seconds / 60).rounded(.up))
        let days = minutes / 1440
        let hours = minutes % 1440 / 60
        let rest = minutes % 60
        if days > 0 { return hours > 0 ? "\(days)d \(hours)h" : "\(days)d" }
        if hours > 0 { return rest > 0 ? "\(hours)h \(rest)m" : "\(hours)h" }
        return "\(rest)m"
    }

    /// "Resets in 4h 12m", "Resets now", or "Resets Mon 09:00" in the chosen clock.
    static func resetLine(_ date: Date, shown: ResetShown, now: Date = .now, locale: Locale = .current, clock: ClockStyle = TimeFormat.shared.clock) -> String {
        switch shown {
        case .countdown:
            let left = countdown(to: date, now: now)
            return left == "now" ? "Resets now" : "Resets in \(left)"
        case .exact:
            return "Resets \(reset(date, now: now, locale: locale, clock: clock))"
        }
    }

    /// "$12.34" for dollars, "€12.34" for euros: money in its own currency.
    static func money(_ value: Double, _ unit: LimitUnit) -> String {
        guard case .money(let code) = unit else { return usd(value) }
        return value.formatted(.currency(code: code).locale(Locale(identifier: "en_US")).precision(.fractionLength(value >= 1000 ? 0 : 2)))
    }

    /// 12, 12.5 or 1,200: a count with at most one decimal.
    static func count(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "en_US")))
    }
}
