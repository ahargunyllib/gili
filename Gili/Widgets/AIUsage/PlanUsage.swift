import AppKit
import Foundation

/// What one AI usage card read: its plan, limits, balances and history rows.
/// Claude, the coding tools, OpenRouter and Anthropic spend all use this one shape.
nonisolated struct PlanUsage: Codable, Equatable, Sendable {
    var plan: String?
    var limits: [PlanLimit]
    var balances: [PlanBalance] = []
    /// Spend and tokens over a period, like this month. Empty when the source has none.
    var history: [UsageHistoryRow] = []
    var fetchedAt: Date

    func history(_ period: UsageHistoryRow.Period) -> UsageHistoryRow? {
        history.first { $0.period == period }
    }

    /// The same reading with every limit and balance moved to an account, as a provider
    /// reads them without one. Nil, the first account, keeps the ids as they are.
    func tagged(account: String?) -> PlanUsage {
        guard let account else { return self }
        var usage = self
        usage.limits = limits.map { limit in
            var limit = limit
            limit.id.account = account
            return limit
        }
        usage.balances = balances.map { balance in
            var balance = balance
            balance.id.account = account
            return balance
        }
        return usage
    }
}

/// A limit's or balance's stable id, written `provider.key`, like `codex.primary_window`.
/// The key comes from the source, so the id stays the same across reads and relaunches.
/// A second account puts its name between them: `provider@account.key`, like
/// `claude@1e91dd84.five_hour`. The first account has none, so its ids are the ones saved
/// before accounts (#161). A merged card's account is `merged`.
nonisolated struct LimitID: Codable, Hashable, Sendable, CustomStringConvertible {
    var provider: String
    var key: String
    /// Nil for a provider's first account.
    var account: String?

    /// The account of a card that merges every account of a provider.
    static let merged = "merged"

    init(_ provider: String, _ key: String, account: String? = nil) {
        self.provider = provider
        self.key = key
        self.account = account
    }

    /// The card the limit is on: `claude`, or `claude@1e91dd84` for another account.
    var card: String { Self.card(provider, account: account) }

    var description: String { "\(card).\(key)" }

    /// A card's id: the provider, then `@account` for any account but the first.
    static func card(_ provider: String, account: String?) -> String {
        account.map { "\(provider)@\($0)" } ?? provider
    }

    /// The provider and account of a card id: `claude@merged` is `claude` and `merged`.
    static func parts(ofCard card: String) -> (provider: String, account: String?) {
        guard let at = card.firstIndex(of: "@") else { return (card, nil) }
        return (String(card[..<at]), String(card[card.index(after: at)...]))
    }
}

/// What a limit or balance counts.
nonisolated enum LimitUnit: Codable, Equatable, Sendable {
    /// From 0 to 100.
    case percent
    /// US dollars.
    case dollars
    /// Money in another currency, by its ISO code, like "EUR". US dollars are always `dollars`.
    case money(String)
    /// A count of something, named in the plural, like "credits" or "requests".
    case count(String)

    /// Money in any currency, US dollars included.
    var isMoney: Bool {
        switch self {
        case .dollars, .money: true
        case .percent, .count: false
        }
    }

    /// Dollars for "USD", else money in that currency.
    static func currency(_ code: String) -> LimitUnit {
        code.uppercased() == "USD" ? .dollars : .money(code.uppercased())
    }
}

/// One limit, like Codex's weekly window: how much is used, out of what, and when it resets.
nonisolated struct PlanLimit: Codable, Equatable, Identifiable, Sendable {
    var id: LimitID
    var title: String
    var unit: LimitUnit
    var used: Double
    /// The most that can be used, for money and counts. Nil when the service names none.
    /// A percent always runs to 100, so it leaves this nil.
    var cap: Double?
    var resetsAt: Date?
    /// How long the window is, in seconds, like 5 hours. Nil when the source doesn't say.
    var window: TimeInterval?
    /// Each account's part, on a merged card. Nil on any other card.
    var shares: [LimitShare]? = nil

    /// A percent limit.
    init(id: LimitID, title: String, percent: Double, resetsAt: Date? = nil, window: TimeInterval? = nil) {
        self.init(id: id, title: title, unit: .percent, used: percent, cap: nil, resetsAt: resetsAt, window: window)
    }

    init(id: LimitID, title: String, unit: LimitUnit, used: Double, cap: Double?, resetsAt: Date?, window: TimeInterval?) {
        self.id = id
        self.title = title
        self.unit = unit
        self.used = used
        self.cap = cap
        self.resetsAt = resetsAt
        self.window = window
    }

    /// How much is used, from 0 to 100. Nil for money or a count with no cap.
    var percent: Double? {
        switch unit {
        case .percent: used
        case .dollars, .money, .count: cap.flatMap { $0 > 0 ? used / $0 * 100 : nil }
        }
    }

    /// "Opus" for "Weekly Opus": Claude's per-model windows share a line.
    var shortTitle: String {
        title.hasPrefix("Weekly ") ? String(title.dropFirst("Weekly ".count)) : title
    }

    /// "5-hour", "Weekly", "Monthly" or "3-day", from the window's length.
    static func title(forWindow seconds: Double) -> String {
        let hours = Int((seconds / 3600).rounded())
        switch hours {
        case ..<24: return "\(max(hours, 1))-hour"
        case 7 * 24: return "Weekly"
        case 28 * 24...31 * 24: return "Monthly"
        default: return "\(hours / 24)-day"
        }
    }
}

/// One account's part of a merged limit: what it used, out of what.
nonisolated struct LimitShare: Codable, Equatable, Sendable {
    /// The account's card name, like "Claude 2".
    var name: String
    var used: Double
    var cap: Double?
}

/// Money or credits left.
nonisolated struct PlanBalance: Codable, Equatable, Identifiable, Sendable {
    var id: LimitID
    var amount: Double
    var unit: LimitUnit
    /// What the balance started from, like the credits bought, so it can show as used.
    /// Nil when the source doesn't say.
    var total: Double? = nil
    /// What it is, when a card has more than one dollar balance, like "Token Pass".
    var title: String? = nil

    /// True for US dollars. Credits and other units never trigger the under-$1 notice.
    var isDollars: Bool { unit == .dollars }

    static func dollars(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
    }

    var label: String {
        switch unit {
        case .dollars: PlanBalance.dollars(amount)
        case .money(let code): amount.formatted(.currency(code: code).locale(Locale(identifier: "en_US")))
        case .count(let noun): "\(amount.formatted(.number.precision(.fractionLength(0...1)))) \(noun)"
        case .percent: "\(Int(amount.rounded()))%"
        }
    }
}

/// Spend and tokens over one period, like today or the last 30 days. Clicking one shows
/// its details: cost, tokens and the top models.
nonisolated struct UsageHistoryRow: Codable, Equatable, Identifiable, Sendable {
    /// In the order the cards show them.
    enum Period: String, CaseIterable, Codable, Sendable {
        case today, yesterday, thisWeek, thisMonth, last30Days

        /// "Today", "Yesterday", "This week", "This month" or "30 days".
        var title: String {
            switch self {
            case .today: "Today"
            case .yesterday: "Yesterday"
            case .thisWeek: "This week"
            case .thisMonth: "This month"
            case .last30Days: "30 days"
            }
        }
    }

    var period: Period
    /// US dollars, when the source prices usage.
    var cost: Double?
    var tokens: Int?
    /// The end of the newest data the row covers, like the last full day in a cost report.
    var through: Date?
    /// What each model used in the period. Nil when the source doesn't break it down.
    var models: [ModelUsage]? = nil

    var id: Period { period }
}

/// One model's share of a history row. Each source fills what it knows: T3 Code gives cost
/// and tokens, Codex gives turns.
nonisolated struct ModelUsage: Codable, Equatable, Identifiable, Sendable {
    var model: String
    /// US dollars.
    var cost: Double?
    var tokens: Int?
    /// Requests the model answered, like Codex turns.
    var turns: Int?

    var id: String { model }
}

nonisolated enum PlanFailure: Error, Equatable {
    /// No sign-in on this Mac, or it expired.
    case signedOut(String)
    /// The service refused a key I typed: 401 or 403.
    case keyRefused(String)
    /// 429, with how long the service asks to wait.
    case rateLimited(retryAfter: TimeInterval?)
    /// Offline, or a local app that isn't running. No added wait: the card tries at the next refresh.
    case offline(String)
    case failed(String)
}

/// How a card's **Sign in** button signs in: the tool's own login in Terminal, or its app.
nonisolated enum SignIn: Equatable, Sendable {
    case command(String)
    case app(bundleID: String)
}

/// What a card reads: a tool's own sign-in on this Mac, or keys I type in Settings.
nonisolated enum PlanSetup: Equatable, Sendable {
    /// The tool's own sign-in. Its card's **Sign in** button runs this.
    case signIn(SignIn)
    /// Keys saved in the Keychain. The card shows once every one is saved.
    case typedKey([PlanKeyField])
}

/// One value a typed-key card needs, like an API key or an organization name.
nonisolated struct PlanKeyField: Equatable, Sendable {
    /// The Keychain account it's saved under, in Gili's own service.
    var account: String
    var title: String
    /// Where to get it, for Settings.
    var help: String
    /// False for a value that isn't secret, like an organization name, so Settings shows it.
    var isSecret = true
}

/// A typed-key card's saved values, by Keychain account.
typealias PlanKeys = [String: String]

/// One AI tool that Gili can read, from its own sign-in or from keys I type. Each sends what
/// it reads only to its own service. It never refreshes or rewrites another app's sign-in, and
/// never calls anything that spends, claims or changes something.
protocol PlanProvider: Sendable {
    nonisolated var id: String { get }
    nonisolated var title: String { get }
    nonisolated var setup: PlanSetup { get }
    /// True when a sign-in tool is set up on this Mac. Tools that aren't get no card.
    /// Typed-key tools say true: the service checks their keys instead.
    nonisolated func isSetUp() -> Bool
    /// Reads the card. `keys` holds a typed-key tool's saved values; sign-in tools get none.
    nonisolated func fetch(keys: PlanKeys) async throws(PlanFailure) -> PlanUsage
    /// History rows, from a second endpoint. The service asks at most hourly, only after a
    /// good `fetch`, and a failure here never touches the card. Nil when the tool has none.
    nonisolated func fetchHistory(keys: PlanKeys, now: Date) async throws(PlanFailure) -> [UsageHistoryRow]?
    /// The plan's name, from a second endpoint, asked with the history. Nil when `fetch` names it.
    nonisolated func fetchPlan(keys: PlanKeys) async throws(PlanFailure) -> String?
    /// What the history rows' numbers mean, when it isn't plain, like "Days are UTC days".
    nonisolated var historyNote: String? { get }
    /// The same tool reading another home folder, like a second `CODEX_HOME`. Nil for a
    /// tool that has one sign-in per Mac.
    nonisolated func atHome(_ folder: URL) -> (any PlanProvider)?
    /// The home folder this copy reads, for a tool that reads one. Nil for any other tool.
    nonisolated var homeFolder: URL? { get }
    /// Who is signed in, like an email, to name the account's card. Nil when it doesn't say.
    nonisolated func accountName() -> String?
}

extension PlanProvider {
    nonisolated func isSetUp() -> Bool { true }
    nonisolated func fetchHistory(keys: PlanKeys, now: Date) async throws(PlanFailure) -> [UsageHistoryRow]? { nil }
    nonisolated func fetchPlan(keys: PlanKeys) async throws(PlanFailure) -> String? { nil }
    nonisolated var historyNote: String? { nil }
    nonisolated func atHome(_ folder: URL) -> (any PlanProvider)? { nil }
    nonisolated var homeFolder: URL? { nil }
    nonisolated func accountName() -> String? { nil }

    /// True for a tool that can read more than one home folder, like Codex.
    nonisolated var readsHomes: Bool { atHome(URL.homeDirectory) != nil }

    /// The tool's own sign-in, or nil for a typed-key tool.
    nonisolated var toolSignIn: SignIn? {
        if case .signIn(let signIn) = setup { signIn } else { nil }
    }

    /// The keys a typed-key tool needs, or none for a sign-in tool.
    nonisolated var keyFields: [PlanKeyField] {
        if case .typedKey(let fields) = setup { fields } else { [] }
    }
}

/// A tool that reads its own sign-in on this Mac, like Codex. It needs no typed keys.
protocol SignInPlanProvider: PlanProvider {
    nonisolated var signIn: SignIn { get }
    nonisolated func fetch() async throws(PlanFailure) -> PlanUsage
    nonisolated func fetchHistory(now: Date) async throws(PlanFailure) -> [UsageHistoryRow]?
}

extension SignInPlanProvider {
    nonisolated var setup: PlanSetup { .signIn(signIn) }
    nonisolated func fetch(keys: PlanKeys) async throws(PlanFailure) -> PlanUsage { try await fetch() }
    nonisolated func fetchHistory(now: Date) async throws(PlanFailure) -> [UsageHistoryRow]? { nil }
    nonisolated func fetchHistory(keys: PlanKeys, now: Date) async throws(PlanFailure) -> [UsageHistoryRow]? {
        try await fetchHistory(now: now)
    }
}

/// Every AI tool with a plan card, in card order: the sign-in tools, then the typed-key ones.
/// This is the one list of tools.
enum PlanProviders {
    static let all: [any PlanProvider] = [CodexPlan(), AntigravityPlan()] + typedKey()

    /// The tools read from keys I type. Tests pass their own `send`.
    static func typedKey(send: @escaping PlanHTTP.Send = PlanHTTP.live) -> [any PlanProvider] {
        [
            OllamaPlan(send: send), VercelPlan(send: send), CapyPlan(send: send), NexusPlan(send: send),
            CopilotOrgPlan(send: send), ZaiPlan(send: send), MiniMaxPlan(send: send),
        ]
    }
}

// MARK: Sign in

enum SignInRunner {
    /// Runs a tool's login in Terminal, from a small `.command` file, so Gili needs no
    /// Automation permission. Or opens the tool's app.
    static func run(_ signIn: SignIn) {
        switch signIn {
        case .command(let command):
            let file = FileManager.default.temporaryDirectory.appending(path: "gili-sign-in-\(UUID().uuidString.prefix(8)).command")
            let script = "#!/bin/zsh -l\n\(command)\n"
            guard (try? script.write(to: file, atomically: true, encoding: .utf8)) != nil else { return }
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            NSWorkspace.shared.open(file)
        case .app(let bundleID):
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}
