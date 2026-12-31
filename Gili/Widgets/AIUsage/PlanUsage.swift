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
}

/// A limit's or balance's stable id, written `provider.key`, like `codex.primary_window`.
/// The key comes from the source, so the id stays the same across reads and relaunches.
/// Multiple accounts (#161) will put the account between them: `provider@account.key`.
nonisolated struct LimitID: Codable, Hashable, Sendable, CustomStringConvertible {
    var provider: String
    var key: String

    init(_ provider: String, _ key: String) {
        self.provider = provider
        self.key = key
    }

    var description: String { "\(provider).\(key)" }
}

/// What a limit or balance counts.
nonisolated enum LimitUnit: Codable, Equatable, Sendable {
    /// From 0 to 100.
    case percent
    /// US dollars.
    case dollars
    /// A count of something, named in the plural, like "credits" or "requests".
    case count(String)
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
        case .dollars, .count: cap.flatMap { $0 > 0 ? used / $0 * 100 : nil }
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

/// Money or credits left.
nonisolated struct PlanBalance: Codable, Equatable, Identifiable, Sendable {
    var id: LimitID
    var amount: Double
    var unit: LimitUnit
    /// What the balance started from, like the credits bought, so it can show as used.
    /// Nil when the source doesn't say.
    var total: Double? = nil

    /// True for US dollars. Credits and other units never trigger the under-$1 notice.
    var isDollars: Bool { unit == .dollars }

    static func dollars(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
    }

    var label: String {
        switch unit {
        case .dollars: PlanBalance.dollars(amount)
        case .count(let noun): "\(amount.formatted(.number.precision(.fractionLength(0...1)))) \(noun)"
        case .percent: "\(Int(amount.rounded()))%"
        }
    }
}

/// Spend and tokens over one period. The slot exists on every card; most sources fill it later in M11.
nonisolated struct UsageHistoryRow: Codable, Equatable, Identifiable, Sendable {
    enum Period: String, Codable, Sendable {
        case today, yesterday, thisWeek, thisMonth, last30Days
    }

    var period: Period
    /// US dollars, when the source prices usage.
    var cost: Double?
    var tokens: Int?
    /// The end of the newest data the row covers, like the last full day in a cost report.
    var through: Date?

    var id: Period { period }
}

nonisolated enum PlanFailure: Error, Equatable {
    /// No sign-in on this Mac, or it expired.
    case signedOut(String)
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

/// One coding tool that Gili can read. Each reads its own sign-in, read-only, and sends it
/// only to its own service. It never refreshes or rewrites another app's sign-in.
protocol PlanProvider: Sendable {
    nonisolated var id: String { get }
    nonisolated var title: String { get }
    nonisolated var signIn: SignIn { get }
    /// True when the tool is set up on this Mac. Tools that aren't get no card.
    nonisolated func isSetUp() -> Bool
    nonisolated func fetch() async throws(PlanFailure) -> PlanUsage
}

/// Every coding tool with a plan card, in card order.
enum PlanProviders {
    static let all: [any PlanProvider] = [CodexPlan(), AntigravityPlan()]
}

// MARK: Notices

/// The notices for AI limits. All off by default.
nonisolated struct PlanNoticeSettings: Codable, Equatable, Sendable {
    var nearlyUsed = false
    /// The percent at which "nearly used up" pops.
    var threshold: Double = 80
    var ranOut = false
    var backAfterReset = false
    var lowBalance = false

    var anyOn: Bool { nearlyUsed || ranOut || backAfterReset || lowBalance }
}

/// One notice to pop.
nonisolated enum PlanNotice: Equatable, Sendable {
    case nearlyUsed(limit: String, percent: Double)
    case ranOut(limit: String)
    case back(limit: String)
    case lowBalance(amount: Double)

    /// Compares two reads of one card. A notice pops only when a line is crossed, so it pops
    /// once, and the first read after launch (no old read) never pops. Limits without a percent
    /// never pop, and neither do hidden limits, nor anything on a hidden card.
    static func notices(from old: PlanUsage?, to new: PlanUsage, settings: PlanNoticeSettings, layout: UsageLayout = UsageLayout()) -> [PlanNotice] {
        guard let old else { return [] }
        var notices: [PlanNotice] = []
        let before = Dictionary(old.limits.compactMap { limit in limit.percent.map { (limit.id, $0) } }, uniquingKeysWith: { first, _ in first })
        for limit in new.limits where layout.isVisible(limit.id) {
            guard let was = before[limit.id], let percent = limit.percent else { continue }
            if settings.ranOut && was < 100 && percent >= 100 {
                notices.append(.ranOut(limit: limit.title))
            } else if settings.nearlyUsed && was < settings.threshold && percent >= settings.threshold && percent < 100 {
                notices.append(.nearlyUsed(limit: limit.title, percent: percent))
            }
            if settings.backAfterReset && was >= 100 && percent < 100 {
                notices.append(.back(limit: limit.title))
            }
        }
        if settings.lowBalance {
            let before = Dictionary(old.balances.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for now in new.balances where layout.isVisible(now.id) {
                guard let was = before[now.id], was.isDollars, now.isDollars, was.amount >= 1, now.amount < 1 else { continue }
                notices.append(.lowBalance(amount: now.amount))
            }
        }
        return notices
    }

    func pop(tool: String) -> Pop {
        switch self {
        case .nearlyUsed(let limit, let percent):
            Pop(source: "aiusage", symbol: "gauge.with.needle", title: "\(tool) \(limit)", detail: "\(Int(percent.rounded()))% used", duration: .seconds(8))
        case .ranOut(let limit):
            Pop(source: "aiusage", symbol: "gauge.with.needle.fill", title: "\(tool) \(limit)", detail: "Limit reached", duration: .seconds(8))
        case .back(let limit):
            Pop(source: "aiusage", symbol: "arrow.counterclockwise", title: "\(tool) \(limit)", detail: "Back after its reset", duration: .seconds(6))
        case .lowBalance(let amount):
            Pop(source: "aiusage", symbol: "dollarsign.circle", title: "\(tool) balance", detail: "\(PlanBalance.dollars(amount)) left", duration: .seconds(8))
        }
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
