import Foundation

/// Privacy mode: while the screen is shared or recorded, the AI page and its pops blur
/// account names, emails and money. Percents, counts, tokens, times and limit titles stay
/// readable. The island tells whether the screen is captured; see `ScreenCaptureProbe`.
enum PrivacyMode {
    /// Names and money blur only with the setting on and the screen captured.
    static func blurs(enabled: Bool, captured: Bool) -> Bool {
        enabled && captured
    }
}

// What blurs. Each figure that can show money says so here, so the views stay simple.

extension PlanLimit {
    /// True for a money limit, like extra usage or a budget. Percents and counts stay.
    var isPrivate: Bool { unit.isMoney }
}

extension PlanBalance {
    /// True for a money balance, like OpenRouter's. Credits stay.
    var isPrivate: Bool { unit.isMoney }
}

extension UsageHistoryRow {
    /// True when the row's figure is its cost. Tokens alone stay.
    var figureIsPrivate: Bool { cost != nil }
}
