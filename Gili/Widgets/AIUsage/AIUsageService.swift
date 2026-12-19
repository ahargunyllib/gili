import Foundation

/// What one AI usage card shows: still loading, a value, or why it has none.
enum UsageCardState<Value: Equatable>: Equatable {
    case loading
    case ready(Value)
    case unavailable(String)

    var value: Value? {
        if case .ready(let value) = self { value } else { nil }
    }
}

/// Reads every AI usage source and keeps the last result for each card.
/// Every source is read only, and a failing source only changes its own card.
@Observable
final class AIUsageService {
    private(set) var t3: UsageCardState<T3UsageReport> = .loading
    private(set) var claude: UsageCardState<ClaudeLimits> = .loading
    /// Why the Claude card shows an older value, like "Rate limited. Next try 10:42."
    private(set) var claudeNote: String?
    private(set) var openRouter: UsageCardState<OpenRouterCredits> = .loading
    private(set) var openRouterNote: String?
    private(set) var anthropic: UsageCardState<AnthropicSpend> = .loading
    private(set) var anthropicNote: String?
    /// The coding tools' plan cards, by tool id.
    private(set) var plans: [String: UsageCardState<PlanUsage>] = [:]
    /// Why a plan card shows an older value.
    private(set) var planNotes: [String: String] = [:]
    /// Tools whose card wants a **Sign in** button.
    private(set) var needsSignIn: Set<String> = []
    /// The tools set up on this Mac, in card order. Read again when the page opens.
    private(set) var setUpPlans: [any PlanProvider] = []
    /// Cards turned off in Settings.
    private(set) var hiddenPlans: Set<String>
    /// The notices for every limit card. All off by default.
    var notices: PlanNoticeSettings {
        didSet {
            storage.encode(notices, for: "notices")
            restartNoticePoller()
        }
    }

    /// The plan cards that show: set up, and not hidden.
    var shownPlans: [any PlanProvider] {
        setUpPlans.filter { !hiddenPlans.contains($0.id) }
    }

    private let storage: WidgetStorage
    private let island: Island
    private let t3URL: URL
    /// True in render mode: the made-up numbers stay, and the T3 cache isn't read.
    private var showsSample = false
    private let claudeClient = ClaudeLimitsClient()
    private let openRouterClient = OpenRouterClient()
    private let anthropicClient = AnthropicSpendClient()
    private var pollers: [Task<Void, Never>] = []
    private var claudeDelay = ClaudeLimitsPolicy.interval
    private var noticePoller: Task<Void, Never>?
    /// No plan read before these times, after a 429.
    private var planWaits: [String: Date] = [:]
    private var planDelays: [String: TimeInterval] = [:]

    /// How often the open page reads the plans, and how often notices read them while it's closed.
    static let pageInterval: TimeInterval = 60
    static let noticeInterval: TimeInterval = 10 * 60

    init(storage: WidgetStorage, island: Island, t3URL: URL = T3Usage.cacheURL) {
        self.storage = storage
        self.island = island
        self.t3URL = t3URL
        if let cached = storage.decoded(ClaudeLimits.self, for: "claudeLimits") {
            claude = .ready(cached)
        }
        if let cached = storage.decoded(OpenRouterCredits.self, for: "openRouterCredits") {
            openRouter = .ready(cached)
        }
        if let cached = storage.decoded(AnthropicSpend.self, for: "anthropicSpend") {
            anthropic = .ready(cached)
        }
        hiddenPlans = Set(storage.decoded([String].self, for: "hiddenPlans") ?? [])
        notices = storage.decoded(PlanNoticeSettings.self, for: "notices") ?? PlanNoticeSettings()
        for provider in PlanProviders.all {
            if let cached = storage.decoded(PlanUsage.self, for: "plan.\(provider.id)") {
                plans[provider.id] = .ready(cached)
            }
        }
        findSetUpPlans()
    }

    // MARK: Lifecycle

    func start() {
        guard pollers.isEmpty else { return }
        pollers.append(Task { [weak self] in
            while !Task.isCancelled {
                await Presence.shared.whenHere()
                self?.refreshT3()
                await Presence.shared.sleep(for: .seconds(60))
            }
        })
        pollers.append(Task { [weak self] in
            while !Task.isCancelled, let self {
                await Presence.shared.whenHere()
                let delay = await self.refreshClaude()
                await Presence.shared.sleep(for: .seconds(delay))
            }
        })
        pollers.append(Task { [weak self] in
            while !Task.isCancelled, let self {
                await Presence.shared.whenHere()
                await self.refreshOpenRouter()
                await self.refreshAnthropic()
                await Presence.shared.sleep(for: .seconds(Self.keyedInterval))
            }
        })
        restartNoticePoller()
    }

    func stop() {
        pollers.forEach { $0.cancel() }
        pollers.removeAll()
        noticePoller?.cancel()
        noticePoller = nil
    }

    // MARK: Plan cards

    /// Looks again for the coding tools set up on this Mac.
    func findSetUpPlans() {
        setUpPlans = PlanProviders.all.filter { $0.isSetUp() }
    }

    func setShowsPlan(_ shows: Bool, id: String) {
        if shows { hiddenPlans.remove(id) } else { hiddenPlans.insert(id) }
        storage.encode(hiddenPlans.sorted(), for: "hiddenPlans")
    }

    /// Reads the plans while the page shows. The page's task cancels it when the page goes.
    func readPlansWhileOpen() async {
        findSetUpPlans()
        while !Task.isCancelled {
            await refreshPlans()
            await Presence.shared.sleep(for: .seconds(Self.pageInterval))
            await Presence.shared.whenHere()
        }
    }

    /// While a notice is on, the plans are read every 10 minutes, page open or not.
    private func restartNoticePoller() {
        noticePoller?.cancel()
        noticePoller = nil
        guard notices.anyOn, !pollers.isEmpty else { return }
        noticePoller = Task { [weak self] in
            while !Task.isCancelled {
                await Presence.shared.sleep(for: .seconds(Self.noticeInterval))
                await Presence.shared.whenHere()
                guard !Task.isCancelled else { return }
                await self?.refreshPlans()
            }
        }
    }

    /// Reads each shown plan once, except one that a 429 asked to wait.
    func refreshPlans(now: Date = .now) async {
        for provider in shownPlans {
            if let wait = planWaits[provider.id], wait > now { continue }
            if plans[provider.id] == nil { plans[provider.id] = .loading }
            do {
                let usage = try await provider.fetch()
                let old = plans[provider.id]?.value
                plans[provider.id] = .ready(usage)
                planNotes[provider.id] = nil
                needsSignIn.remove(provider.id)
                planDelays[provider.id] = nil
                storage.encode(usage, for: "plan.\(provider.id)")
                popNotices(tool: provider.title, old: old.map { ($0.limits, $0.balance) }, new: (usage.limits, usage.balance))
            } catch {
                var message: String
                switch error {
                case .signedOut(let text):
                    message = text
                    needsSignIn.insert(provider.id)
                case .rateLimited(let retryAfter):
                    let delay = ClaudeLimitsPolicy.backoff(after: planDelays[provider.id] ?? 0, retryAfter: retryAfter)
                    planDelays[provider.id] = delay
                    let next = now.addingTimeInterval(delay)
                    planWaits[provider.id] = next
                    message = "Rate limited. Next try \(TimeFormat.shared.string(next))."
                case .failed(let text):
                    message = text
                }
                var state = plans[provider.id] ?? .loading
                var note = planNotes[provider.id]
                keepLastValue(&state, note: &note, message: message)
                plans[provider.id] = state
                planNotes[provider.id] = note
            }
        }
    }

    private func popNotices(tool: String, old: (limits: [PlanLimit], balance: PlanBalance?)?, new: (limits: [PlanLimit], balance: PlanBalance?)) {
        for notice in PlanNotice.notices(from: old, to: new, settings: notices) {
            island.pop(notice.pop(tool: tool))
        }
    }

    // MARK: T3 Code

    /// Reads the T3 cache again. The file is small, so this is cheap.
    func refreshT3() {
        guard !showsSample else { return }
        do {
            t3 = .ready(T3UsageReport(try T3Usage.read(from: t3URL)))
        } catch {
            switch error {
            case .missing:
                t3 = .unavailable("No T3 usage yet. Open the usage view in T3 Code once.")
            case .formatChanged:
                t3 = .unavailable("T3 format changed. Gili needs an update to read it.")
            }
        }
    }

    // MARK: Claude plan limits

    /// Asks for the plan limits once, and returns how long to wait before the next try.
    /// The last good value stays on the card when a try fails.
    private func refreshClaude() async -> TimeInterval {
        guard let credentials = await ClaudeCredentials.load() else {
            showClaudeFailure("Sign in to Claude Code, then allow Gili to read its Keychain item.")
            return ClaudeLimitsPolicy.interval
        }
        do {
            let limits = try await claudeClient.fetch(credentials)
            let old = claude.value
            claude = .ready(limits)
            claudeNote = nil
            storage.encode(limits, for: "claudeLimits")
            popNotices(tool: "Claude", old: old.map { (Self.limits(of: $0), nil) }, new: (Self.limits(of: limits), nil))
            claudeDelay = ClaudeLimitsPolicy.interval
        } catch {
            switch error {
            case .expired:
                showClaudeFailure("Claude Code's sign-in expired. Use Claude Code once to renew it.")
            case .rateLimited(let retryAfter):
                claudeDelay = ClaudeLimitsPolicy.backoff(after: claudeDelay, retryAfter: retryAfter)
                let next = Date.now.addingTimeInterval(claudeDelay)
                showClaudeFailure("Rate limited. Next try \(TimeFormat.shared.string(next)).")
                return claudeDelay
            case .failed(let message):
                showClaudeFailure(message)
            }
            claudeDelay = ClaudeLimitsPolicy.interval
        }
        return claudeDelay
    }

    // MARK: OpenRouter

    /// Balances change slowly, so the keyed cards ask every 5 minutes.
    static let keyedInterval: TimeInterval = 5 * 60

    func refreshOpenRouter() async {
        guard let key = await Keychain.loadGiliSecret(OpenRouterClient.keyAccount) else {
            openRouter = .unavailable("Add a management key in Settings.")
            openRouterNote = nil
            return
        }
        do {
            let credits = try await openRouterClient.fetch(key: key)
            let old = openRouter.value
            openRouter = .ready(credits)
            popNotices(
                tool: "OpenRouter",
                old: old.map { ([], PlanBalance(amount: $0.balance, isDollars: true)) },
                new: ([], PlanBalance(amount: credits.balance, isDollars: true))
            )
            openRouterNote = nil
            storage.encode(credits, for: "openRouterCredits")
        } catch {
            keepLastValue(&openRouter, note: &openRouterNote, message: Self.message(for: error, keyKind: "management key"))
        }
    }

    /// Saves or removes the OpenRouter key, then asks again.
    func setOpenRouterKey(_ key: String) {
        Keychain.setGiliSecret(key.trimmingCharacters(in: .whitespacesAndNewlines), for: OpenRouterClient.keyAccount)
        if key.isEmpty { storage.set(nil, for: "openRouterCredits") }
        openRouter = .loading
        Task { await refreshOpenRouter() }
    }

    // MARK: Anthropic

    func refreshAnthropic() async {
        guard let key = await Keychain.loadGiliSecret(AnthropicSpendClient.keyAccount) else {
            anthropic = .unavailable("Add an Admin key in Settings.")
            anthropicNote = nil
            return
        }
        do {
            let spend = try await anthropicClient.fetch(key: key)
            anthropic = .ready(spend)
            anthropicNote = nil
            storage.encode(spend, for: "anthropicSpend")
        } catch {
            keepLastValue(&anthropic, note: &anthropicNote, message: Self.message(for: error, keyKind: "Admin key (sk-ant-admin…)"))
        }
    }

    /// Saves or removes the Anthropic Admin key, then asks again.
    func setAnthropicKey(_ key: String) {
        Keychain.setGiliSecret(key.trimmingCharacters(in: .whitespacesAndNewlines), for: AnthropicSpendClient.keyAccount)
        if key.isEmpty { storage.set(nil, for: "anthropicSpend") }
        anthropic = .loading
        Task { await refreshAnthropic() }
    }

    static func message(for failure: APIFailure, keyKind: String) -> String {
        switch failure {
        case .noKey: "Add a \(keyKind) in Settings."
        case .rejected: "The key was refused. It must be a \(keyKind)."
        case .rateLimited: "Rate limited. Trying again later."
        case .failed(let message): message
        }
    }

    /// Keeps a card's last good value with a note, or shows the message when there is none.
    private func keepLastValue<Value>(_ state: inout UsageCardState<Value>, note: inout String?, message: String) {
        if state.value != nil {
            note = message
        } else {
            state = .unavailable(message)
        }
    }

    /// Keeps the last good value with a note, or shows the message when there is none.
    private func showClaudeFailure(_ message: String) {
        keepLastValue(&claude, note: &claudeNote, message: message)
    }

    /// Claude's windows as plan limits, for the notices.
    static func limits(of claude: ClaudeLimits) -> [PlanLimit] {
        claude.windows.map { PlanLimit(id: $0.id, title: $0.title, percent: $0.percent, resetsAt: $0.resetsAt) }
    }
}

extension AIUsageService {
    /// Made-up usage for render mode: a month of T3 Code, the Claude windows and a Codex card.
    func loadSample() {
        showsSample = true
        let calendar = Calendar.current
        let models = [("claude-opus-5-5", 3.1), ("claude-sonnet-5-5", 1.2), ("gpt-5-codex", 0.6)]
        let buckets = (0..<30).flatMap { back -> [T3Usage.Bucket] in
            let date = calendar.date(byAdding: .day, value: -back, to: .now) ?? .now
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let day = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
            let busy = 0.4 + 0.6 * abs(sin(Double(back) / 2.5))
            return models.map { model, weight in
                let tokens = Int(busy * weight * 1_800_000)
                var totals = T3Usage.Totals.zero
                totals.cachedInputTokens = tokens
                return T3Usage.Bucket(day: day, provider: "sample", model: model, totals: totals, costUsd: busy * weight * 4)
            }
        }
        t3 = .ready(T3UsageReport(T3Usage.Snapshot(readAt: .now, timeZone: .current, buckets: buckets)))
        claude = .ready(ClaudeLimits(
            windows: [
                .init(id: "five_hour", title: "5-hour session", percent: 34, resetsAt: .now.addingTimeInterval(2.5 * 3600.0)),
                .init(id: "seven_day", title: "Weekly", percent: 58, resetsAt: .now.addingTimeInterval(3 * 86_400.0)),
            ],
            plan: "Max 5×",
            fetchedAt: .now
        ))
        openRouter = .ready(OpenRouterCredits(totalCredits: 20, totalUsage: 7.35, fetchedAt: .now))
        anthropic = .ready(AnthropicSpend(monthUsd: 42.18, through: .now, fetchedAt: .now))
        setUpPlans = [CodexPlan()]
        needsSignIn = []
        plans = ["codex": .ready(PlanUsage(
            plan: "Plus",
            limits: [
                PlanLimit(id: "primary", title: "5-hour", percent: 21, resetsAt: .now.addingTimeInterval(3 * 3600.0)),
                PlanLimit(id: "secondary", title: "Weekly", percent: 47, resetsAt: .now.addingTimeInterval(4 * 86_400.0)),
            ],
            balance: nil,
            fetchedAt: .now
        ))]
    }
}
