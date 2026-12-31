import Foundation

/// When each AI usage card may read again, after an error or a 429.
///
/// Each card keeps its normal poll time; a wait only skips the polls that fall inside it.
/// - **Error:** the card waits 5 minutes, then 10, 20, 40, and at most 60. A good read resets it.
/// - **Offline:** no wait. The card simply tries at its next poll.
/// - **429:** the wait the service asks for, through `ClaudeLimitsPolicy`. It is saved,
///   so a relaunch doesn't ask early, and ⌘R never skips it.
///
/// Cards are named by a string: "claude", "openRouter", "anthropic", or "plan.<tool id>".
/// Another account adds its name, like "claude@1e91dd84" or "plan.codex@<folder hash>",
/// so each account waits on its own: a 429 on one Anthropic sign-in never stops another.
final class RefreshBackoff {
    static let firstWait: TimeInterval = 5 * 60
    static let maxWait: TimeInterval = 60 * 60

    /// A saved 429: no read before `until`, and the delay the next 429 doubles.
    nonisolated struct RateLimit: Codable, Equatable {
        var until: Date
        var delay: TimeInterval
    }

    private let storage: WidgetStorage
    private static let storageName = "rateLimits"
    /// Errors in a row, by card.
    private var errors: [String: Int] = [:]
    private var errorUntil: [String: Date] = [:]
    private var rateLimits: [String: RateLimit]

    init(storage: WidgetStorage) {
        self.storage = storage
        rateLimits = storage.decoded([String: RateLimit].self, for: Self.storageName) ?? [:]
    }

    /// The wait after `count` errors in a row: 5, 10, 20, 40, then 60 minutes.
    static func errorWait(after count: Int) -> TimeInterval {
        guard count > 0 else { return 0 }
        return min(maxWait, firstWait * pow(2, Double(min(count, 16) - 1)))
    }

    /// True when the card may read now. ⌘R skips the error wait, never a 429.
    func mayRead(_ card: String, now: Date = .now, skippingBackoff: Bool = false) -> Bool {
        if rateLimitedUntil(card, now: now) != nil { return false }
        if !skippingBackoff, let until = errorUntil[card], until > now { return false }
        return true
    }

    /// When a 429 lets the card ask again, while that is still ahead.
    func rateLimitedUntil(_ card: String, now: Date = .now) -> Date? {
        guard let limit = rateLimits[card], limit.until > now else { return nil }
        return limit.until
    }

    /// A good read: the error wait and the 429 delay start over.
    func succeeded(_ card: String) {
        errors[card] = nil
        errorUntil[card] = nil
        clearRateLimit(card)
    }

    /// An error. Returns when the card reads next.
    @discardableResult
    func failed(_ card: String, now: Date = .now) -> Date {
        let count = (errors[card] ?? 0) + 1
        errors[card] = count
        let until = now.addingTimeInterval(Self.errorWait(after: count))
        errorUntil[card] = until
        clearRateLimit(card)
        return until
    }

    /// Offline, or a problem that a wait doesn't help, like a sign-in: no new wait.
    func noNewWait(_ card: String) {
        clearRateLimit(card)
    }

    /// A 429. Saves the wait and returns when the card may ask again.
    /// `firstDelay` is what the first 429 doubles: Claude's poll interval, so its first wait is 10 minutes as before.
    @discardableResult
    func rateLimited(_ card: String, retryAfter: TimeInterval?, firstDelay: TimeInterval = 0, now: Date = .now) -> Date {
        let delay = ClaudeLimitsPolicy.backoff(after: rateLimits[card]?.delay ?? firstDelay, retryAfter: retryAfter)
        let until = now.addingTimeInterval(delay)
        rateLimits[card] = RateLimit(until: until, delay: delay)
        save()
        return until
    }

    private func clearRateLimit(_ card: String) {
        guard rateLimits.removeValue(forKey: card) != nil else { return }
        save()
    }

    private func save() {
        storage.encode(rateLimits, for: Self.storageName)
    }
}

/// When each card last tried its secondary read, like Codex's token history.
///
/// A secondary read runs at most hourly, only after a good main read. Each try counts,
/// good or not, so a failing endpoint is asked once an hour and never more. ⌘R doesn't skip
/// the hour. The times are saved, so a relaunch doesn't ask again early.
final class SecondaryReads {
    static let interval: TimeInterval = 60 * 60

    private let storage: WidgetStorage
    private static let storageName = "secondaryReads"
    private var tried: [String: Date]

    init(storage: WidgetStorage) {
        self.storage = storage
        tried = storage.decoded([String: Date].self, for: Self.storageName) ?? [:]
    }

    /// True when the card hasn't tried in the last hour. A try in the future (a clock that
    /// went back) counts as due.
    func isDue(_ card: String, now: Date = .now) -> Bool {
        guard let last = tried[card], last <= now else { return true }
        return now.timeIntervalSince(last) >= Self.interval
    }

    func record(_ card: String, now: Date = .now) {
        tried[card] = now
        storage.encode(tried, for: Self.storageName)
    }

    /// Makes the card due now, like after a new key.
    func forget(_ card: String) {
        tried[card] = nil
        storage.encode(tried, for: Self.storageName)
    }
}
