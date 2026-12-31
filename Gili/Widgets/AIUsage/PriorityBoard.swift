import Foundation

/// Why a card couldn't read last time. The service keeps one per card until its next good read.
nonisolated enum UsageProblem: Equatable, Sendable {
    /// No sign-in on this Mac.
    case signedOut
    /// The sign-in is there but expired.
    case expired
    /// The service refused the typed key.
    case keyRefused
    /// The source answered in a shape Gili can't read.
    case formatChanged
    /// Any other error.
    case failed
    /// 429. It clears on its own.
    case rateLimited
    /// Offline, or a local app that isn't running. It clears on its own.
    case offline

    /// True when I have to do something: a rate limit or being offline passes by itself.
    var needsAttention: Bool {
        switch self {
        case .signedOut, .expired, .keyRefused, .formatChanged, .failed: true
        case .rateLimited, .offline: false
        }
    }

    /// The short reason on a Needs attention entry.
    var reason: String {
        switch self {
        case .signedOut: "Signed out"
        case .expired: "Sign-in expired"
        case .keyRefused: "Key refused"
        case .formatChanged: "Format changed"
        case .failed: "Couldn't read"
        case .rateLimited: "Rate limited"
        case .offline: "Offline"
        }
    }
}

/// The priority groups at the top of the AI page: every visible limit in exactly one group,
/// and one Needs attention entry per card that can't read.
///
/// It is pure, so the page, copy as picture (#163) and the island (#164) all sort the same way.
nonisolated struct PriorityBoard: Equatable, Sendable {
    /// The groups, in the order the page shows them.
    enum Group: CaseIterable, Sendable {
        case runningOut, useItOrLoseIt, needsAttention, usedUp, allClear

        var title: String {
            switch self {
            case .runningOut: "Running out"
            case .useItOrLoseIt: "Use it or lose it"
            case .needsAttention: "Needs attention"
            case .usedUp: "Used up"
            case .allClear: "All clear"
            }
        }

        /// Used up and All clear start folded.
        var isFolded: Bool { self == .usedUp || self == .allClear }
    }

    /// One card as the board sees it: its shown limits, in my order, and why it can't read.
    struct Card: Equatable, Sendable {
        var id: String
        var name: String
        /// The limits that show, hidden ones gone. A failing card keeps its last good limits.
        var limits: [PlanLimit]
        var problem: UsageProblem?
        /// The tool's own sign-in, for cards that read one.
        var signIn: SignIn?
        /// True for cards that read a key I typed in Settings.
        var typedKey = false
        /// The card's own words for the problem, like "The service answered 500".
        var message: String? = nil
    }

    /// One limit in a group.
    struct Entry: Equatable, Identifiable, Sendable {
        var card: String
        /// The card's name, like "Claude" or the name I gave it.
        var cardName: String
        var limit: PlanLimit
        /// Nil when the limit has no pace, like Antigravity's or a used-up one.
        var pace: Pace?

        var id: LimitID { limit.id }
        /// When a burning-fast limit runs out at its current rate.
        var runsOutAt: Date? { pace?.runsOutAt }
    }

    /// What fixes a card that can't read.
    enum Fix: Equatable, Sendable {
        /// Runs the tool's own sign-in.
        case signIn(SignIn)
        /// Opens Settings › AI usage, to type the key again.
        case typeKey
    }

    /// A card that can't read.
    struct Attention: Equatable, Identifiable, Sendable {
        var card: String
        var cardName: String
        var problem: UsageProblem
        /// Nil when nothing I can do fixes it, like a changed format.
        var fix: Fix?
        /// The card's own words for the problem, for the hover text.
        var message: String? = nil

        var id: String { card }
    }

    var runningOut: [Entry] = []
    var useItOrLoseIt: [Entry] = []
    var needsAttention: [Attention] = []
    var usedUp: [Entry] = []
    var allClear: [Entry] = []

    /// Sorts the cards, in their page order. `warningLevel` is the warning notice's level, in percent left.
    init(cards: [Card], warningLevel: Double, now: Date = .now) {
        for card in cards {
            if let problem = card.problem, problem.needsAttention {
                needsAttention.append(Attention(card: card.id, cardName: card.name, problem: problem, fix: Self.fix(for: problem, card: card), message: card.message))
            }
            for limit in card.limits {
                let entry = Entry(card: card.id, cardName: card.name, limit: limit, pace: Pace(limit: limit, now: now))
                switch Self.group(of: limit, warningLevel: warningLevel, now: now) {
                case .runningOut: runningOut.append(entry)
                case .useItOrLoseIt: useItOrLoseIt.append(entry)
                case .usedUp: usedUp.append(entry)
                case .allClear, .needsAttention: allClear.append(entry)
                }
            }
        }
    }

    /// The one group a limit goes in. When it fits several, the first wins:
    /// used up, running out, use it or lose it, then all clear.
    /// A limit with no percent, like a count with no cap, can't run out, so it's all clear.
    static func group(of limit: PlanLimit, warningLevel: Double, now: Date = .now) -> Group {
        guard let percent = limit.percent else { return .allClear }
        let left = 100 - percent
        if left <= 0 { return .usedUp }
        if left <= warningLevel || Pace(limit: limit, now: now)?.isBurningFast == true { return .runningOut }
        if PlanNotice.isUseItOrLoseIt(limit, now: now) { return .useItOrLoseIt }
        return .allClear
    }

    /// A sign-in problem signs in; a refused key is typed again. Any other error offers the
    /// card's own fix. A changed format needs a Gili update, so nothing I do fixes it.
    static func fix(for problem: UsageProblem, card: Card) -> Fix? {
        let own: Fix? = card.signIn.map(Fix.signIn) ?? (card.typedKey ? .typeKey : nil)
        switch problem {
        case .keyRefused: return .typeKey
        case .signedOut, .expired, .failed: return own
        case .formatChanged, .rateLimited, .offline: return nil
        }
    }

    func entries(_ group: Group) -> [Entry] {
        switch group {
        case .runningOut: runningOut
        case .useItOrLoseIt: useItOrLoseIt
        case .usedUp: usedUp
        case .allClear: allClear
        case .needsAttention: []
        }
    }

    /// How many entries a group holds, Needs attention included.
    func count(_ group: Group) -> Int {
        group == .needsAttention ? needsAttention.count : entries(group).count
    }

    /// The groups with something in them, in page order. Empty groups don't show.
    var groups: [Group] {
        Group.allCases.filter { count($0) > 0 }
    }

    /// Nothing on the board at all: no limits, and every card reads.
    var isEmpty: Bool { groups.isEmpty }

    /// Every limit is all clear and every card reads, so the page shows one short line.
    var isAllClear: Bool { groups == [.allClear] }
}

extension UsageProblem {
    init(_ failure: PlanFailure) {
        switch failure {
        case .signedOut: self = .signedOut
        case .keyRefused: self = .keyRefused
        case .rateLimited: self = .rateLimited
        case .offline: self = .offline
        case .failed: self = .failed
        }
    }

    init(_ failure: ClaudeLimitsClient.Failure) {
        switch failure {
        case .expired: self = .expired
        case .offline: self = .offline
        case .rateLimited: self = .rateLimited
        case .failed: self = .failed
        }
    }

    /// Nil with no key: the card isn't set up, so it has nothing to fix.
    init?(_ failure: APIFailure) {
        switch failure {
        case .noKey: return nil
        case .rejected: self = .keyRefused
        case .rateLimited: self = .rateLimited
        case .offline: self = .offline
        case .failed: self = .failed
        }
    }
}
