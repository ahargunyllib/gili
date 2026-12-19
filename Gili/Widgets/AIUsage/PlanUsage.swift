import AppKit
import Foundation

/// One coding tool's plan: its limits and what is left. The same shape for every tool.
nonisolated struct PlanUsage: Codable, Equatable, Sendable {
    var plan: String?
    var limits: [PlanLimit]
    var balance: PlanBalance?
    var fetchedAt: Date
}

/// One limit window, like Codex's weekly limit.
nonisolated struct PlanLimit: Codable, Equatable, Identifiable, Sendable {
    /// Stable for this window across reads, like "primary".
    var id: String
    var title: String
    /// From 0 to 100.
    var percent: Double
    var resetsAt: Date?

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
nonisolated struct PlanBalance: Codable, Equatable, Sendable {
    var amount: Double
    /// True for US dollars. Credits and other units never trigger the under-$1 notice.
    var isDollars: Bool

    static func dollars(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
    }

    var label: String {
        isDollars ? PlanBalance.dollars(amount) : "\(amount.formatted(.number.precision(.fractionLength(0...1)))) credits"
    }
}

nonisolated enum PlanFailure: Error, Equatable {
    /// No sign-in on this Mac, or it expired.
    case signedOut(String)
    /// 429, with how long the service asks to wait.
    case rateLimited(retryAfter: TimeInterval?)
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

    /// Compares two reads of one tool. A notice pops only when a line is crossed, so it pops
    /// once, and the first read after launch (no old read) never pops.
    static func notices(
        from old: (limits: [PlanLimit], balance: PlanBalance?)?,
        to new: (limits: [PlanLimit], balance: PlanBalance?),
        settings: PlanNoticeSettings
    ) -> [PlanNotice] {
        guard let old else { return [] }
        var notices: [PlanNotice] = []
        let before = Dictionary(old.limits.map { ($0.id, $0.percent) }, uniquingKeysWith: { first, _ in first })
        for limit in new.limits {
            guard let was = before[limit.id] else { continue }
            if settings.ranOut && was < 100 && limit.percent >= 100 {
                notices.append(.ranOut(limit: limit.title))
            } else if settings.nearlyUsed && was < settings.threshold && limit.percent >= settings.threshold && limit.percent < 100 {
                notices.append(.nearlyUsed(limit: limit.title, percent: limit.percent))
            }
            if settings.backAfterReset && was >= 100 && limit.percent < 100 {
                notices.append(.back(limit: limit.title))
            }
        }
        if settings.lowBalance, let was = old.balance, let now = new.balance,
           was.isDollars, now.isDollars, was.amount >= 1, now.amount < 1 {
            notices.append(.lowBalance(amount: now.amount))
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
