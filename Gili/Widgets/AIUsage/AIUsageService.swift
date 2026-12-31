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
/// Every card but T3 Code holds a `PlanUsage`, so limits, balances and notices work the same on each.
@Observable
final class AIUsageService {
    private(set) var t3: UsageCardState<T3UsageReport> = .loading
    private(set) var claude: UsageCardState<PlanUsage> = .loading
    /// Why the Claude card shows an older value, like "Rate limited. Next try 10:42."
    private(set) var claudeNote: String?
    private(set) var openRouter: UsageCardState<PlanUsage> = .loading
    private(set) var openRouterNote: String?
    private(set) var anthropic: UsageCardState<PlanUsage> = .loading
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

    /// Used or left, and countdown or exact reset, for every card.
    let display: UsageDisplay
    /// When each card may read again, after an error or a 429.
    let backoff: RefreshBackoff

    /// The plan cards that show: set up, and not hidden.
    var shownPlans: [any PlanProvider] {
        setUpPlans.filter { !hiddenPlans.contains($0.id) }
    }

    private let storage: WidgetStorage
    private let island: Island
    private let t3URL: URL
    /// Every coding tool with a plan card. Tests pass their own.
    private let providers: [any PlanProvider]
    /// True in render mode: the made-up numbers stay, and the T3 cache isn't read.
    private var showsSample = false
    private let claudeClient = ClaudeLimitsClient()
    private let openRouterClient = OpenRouterClient()
    private let anthropicClient = AnthropicSpendClient()
    private var pollers: [Task<Void, Never>] = []
    private var noticePoller: Task<Void, Never>?
    /// Cards reading right now, so ⌘R and a poll don't ask twice at once.
    private var reading: Set<String> = []

    /// How often the open page reads the plans, and how often notices read them while it's closed.
    static let pageInterval: TimeInterval = 60
    static let noticeInterval: TimeInterval = 10 * 60

    init(storage: WidgetStorage, island: Island, t3URL: URL = T3Usage.cacheURL, providers: [any PlanProvider] = PlanProviders.all) {
        self.storage = storage
        self.island = island
        self.t3URL = t3URL
        self.providers = providers
        display = UsageDisplay(storage: storage)
        backoff = RefreshBackoff(storage: storage)
        // The storage keys keep their old names, so a cache saved before #150 is still found.
        if let cached = LegacyUsageCache.load("claudeLimits", from: storage, legacy: LegacyUsageCache.Claude.self) {
            claude = .ready(cached)
        }
        if let cached = LegacyUsageCache.load("openRouterCredits", from: storage, legacy: OpenRouterCredits.self) {
            openRouter = .ready(cached)
        }
        if let cached = LegacyUsageCache.load("anthropicSpend", from: storage, legacy: AnthropicSpend.self) {
            anthropic = .ready(cached)
        }
        hiddenPlans = Set(storage.decoded([String].self, for: "hiddenPlans") ?? [])
        notices = storage.decoded(PlanNoticeSettings.self, for: "notices") ?? PlanNoticeSettings()
        for provider in providers {
            if let cached = LegacyUsageCache.loadPlan("plan.\(provider.id)", provider: provider.id, from: storage) {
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

    /// ⌘R: reads every card again now. It skips the error waits, never a 429.
    /// The poll times stay as they are.
    func refreshNow() {
        guard !showsSample else { return }
        refreshT3()
        findSetUpPlans()
        Task { _ = await refreshClaude(skippingBackoff: true) }
        Task { await refreshOpenRouter(skippingBackoff: true) }
        Task { await refreshAnthropic(skippingBackoff: true) }
        Task { await refreshPlans(skippingBackoff: true) }
    }

    /// The note for a card that a 429 asked to wait.
    static func rateLimitMessage(until: Date) -> String {
        "Rate limited. Next try \(TimeFormat.shared.string(until))."
    }

    // MARK: Plan cards

    /// Looks again for the coding tools set up on this Mac.
    func findSetUpPlans() {
        setUpPlans = providers.filter { $0.isSetUp() }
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

    /// Reads each shown plan once, except one waiting after a 429 or, unless `skippingBackoff`, after an error.
    func refreshPlans(now: Date = .now, skippingBackoff: Bool = false) async {
        for provider in shownPlans {
            let card = "plan.\(provider.id)"
            if let until = backoff.rateLimitedUntil(card, now: now) {
                showPlanFailure(provider.id, message: Self.rateLimitMessage(until: until))
                continue
            }
            guard backoff.mayRead(card, now: now, skippingBackoff: skippingBackoff), reading.insert(card).inserted else { continue }
            defer { reading.remove(card) }
            if plans[provider.id] == nil { plans[provider.id] = .loading }
            do {
                let usage = try await provider.fetch()
                let old = plans[provider.id]?.value
                plans[provider.id] = .ready(usage)
                planNotes[provider.id] = nil
                needsSignIn.remove(provider.id)
                backoff.succeeded(card)
                storage.encode(usage, for: "plan.\(provider.id)")
                popNotices(tool: provider.title, old: old, new: usage)
            } catch {
                let message: String
                switch error {
                case .signedOut(let text):
                    message = text
                    needsSignIn.insert(provider.id)
                    backoff.noNewWait(card)
                case .rateLimited(let retryAfter):
                    message = Self.rateLimitMessage(until: backoff.rateLimited(card, retryAfter: retryAfter, now: now))
                case .offline(let text):
                    message = text
                    backoff.noNewWait(card)
                case .failed(let text):
                    message = text
                    backoff.failed(card, now: now)
                }
                showPlanFailure(provider.id, message: message)
            }
        }
    }

    private func showPlanFailure(_ id: String, message: String) {
        var state = plans[id] ?? .loading
        var note = planNotes[id]
        keepLastValue(&state, note: &note, message: message)
        plans[id] = state
        planNotes[id] = note
    }

    private func popNotices(tool: String, old: PlanUsage?, new: PlanUsage) {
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

    /// Asks for the plan limits once, and returns how long to wait before the next try:
    /// the poll interval, or what is left of a 429 wait. An error wait only skips polls.
    /// The last good value stays on the card when a try fails.
    private func refreshClaude(skippingBackoff: Bool = false) async -> TimeInterval {
        let card = "claude"
        if let until = backoff.rateLimitedUntil(card) {
            showClaudeFailure(Self.rateLimitMessage(until: until))
            return max(1, until.timeIntervalSinceNow)
        }
        guard backoff.mayRead(card, skippingBackoff: skippingBackoff), reading.insert(card).inserted else {
            return ClaudeLimitsPolicy.interval
        }
        defer { reading.remove(card) }
        guard let credentials = await ClaudeCredentials.load() else {
            showClaudeFailure("Sign in to Claude Code to see your plan limits.")
            backoff.noNewWait(card)
            return ClaudeLimitsPolicy.interval
        }
        do {
            let usage = try await claudeClient.fetch(credentials)
            let old = claude.value
            claude = .ready(usage)
            claudeNote = nil
            backoff.succeeded(card)
            storage.encode(usage, for: "claudeLimits")
            popNotices(tool: "Claude", old: old, new: usage)
        } catch {
            switch error {
            case .expired:
                showClaudeFailure("Claude Code's sign-in expired. Use Claude Code once to renew it.")
                backoff.noNewWait(card)
            case .offline:
                showClaudeFailure("Offline or Anthropic didn't answer.")
                backoff.noNewWait(card)
            case .rateLimited(let retryAfter):
                let until = backoff.rateLimited(card, retryAfter: retryAfter, firstDelay: ClaudeLimitsPolicy.interval)
                showClaudeFailure(Self.rateLimitMessage(until: until))
                return max(1, until.timeIntervalSinceNow)
            case .failed(let message):
                showClaudeFailure(message)
                backoff.failed(card)
            }
        }
        return ClaudeLimitsPolicy.interval
    }

    // MARK: OpenRouter

    /// Balances change slowly, so the keyed cards ask every 5 minutes.
    static let keyedInterval: TimeInterval = 5 * 60

    func refreshOpenRouter(skippingBackoff: Bool = false) async {
        let card = "openRouter"
        guard let key = await Keychain.loadGiliSecret(OpenRouterClient.keyAccount) else {
            openRouter = .unavailable("Add a management key in Settings.")
            openRouterNote = nil
            return
        }
        if let until = backoff.rateLimitedUntil(card) {
            keepLastValue(&openRouter, note: &openRouterNote, message: Self.rateLimitMessage(until: until))
            return
        }
        guard backoff.mayRead(card, skippingBackoff: skippingBackoff), reading.insert(card).inserted else { return }
        defer { reading.remove(card) }
        do {
            let usage = try await openRouterClient.fetch(key: key)
            let old = openRouter.value
            openRouter = .ready(usage)
            popNotices(tool: "OpenRouter", old: old, new: usage)
            openRouterNote = nil
            backoff.succeeded(card)
            storage.encode(usage, for: "openRouterCredits")
        } catch {
            keepLastValue(&openRouter, note: &openRouterNote, message: record(error, card: card, keyKind: "management key"))
        }
    }

    /// Saves or removes the OpenRouter key, then asks again.
    func setOpenRouterKey(_ key: String) {
        Keychain.setGiliSecret(key.trimmingCharacters(in: .whitespacesAndNewlines), for: OpenRouterClient.keyAccount)
        if key.isEmpty { storage.set(nil, for: "openRouterCredits") }
        openRouter = .loading
        Task { await refreshOpenRouter(skippingBackoff: true) }
    }

    // MARK: Anthropic

    func refreshAnthropic(skippingBackoff: Bool = false) async {
        let card = "anthropic"
        guard let key = await Keychain.loadGiliSecret(AnthropicSpendClient.keyAccount) else {
            anthropic = .unavailable("Add an Admin key in Settings.")
            anthropicNote = nil
            return
        }
        if let until = backoff.rateLimitedUntil(card) {
            keepLastValue(&anthropic, note: &anthropicNote, message: Self.rateLimitMessage(until: until))
            return
        }
        guard backoff.mayRead(card, skippingBackoff: skippingBackoff), reading.insert(card).inserted else { return }
        defer { reading.remove(card) }
        do {
            let usage = try await anthropicClient.fetch(key: key)
            anthropic = .ready(usage)
            anthropicNote = nil
            backoff.succeeded(card)
            storage.encode(usage, for: "anthropicSpend")
        } catch {
            keepLastValue(&anthropic, note: &anthropicNote, message: record(error, card: card, keyKind: "Admin key (sk-ant-admin…)"))
        }
    }

    /// Saves or removes the Anthropic Admin key, then asks again.
    func setAnthropicKey(_ key: String) {
        Keychain.setGiliSecret(key.trimmingCharacters(in: .whitespacesAndNewlines), for: AnthropicSpendClient.keyAccount)
        if key.isEmpty { storage.set(nil, for: "anthropicSpend") }
        anthropic = .loading
        Task { await refreshAnthropic(skippingBackoff: true) }
    }

    static func message(for failure: APIFailure, keyKind: String) -> String {
        switch failure {
        case .noKey: "Add a \(keyKind) in Settings."
        case .rejected: "The key was refused. It must be a \(keyKind)."
        case .rateLimited: "Rate limited. Trying again later."
        case .offline: "Offline, or the service didn't answer."
        case .failed(let message): message
        }
    }

    /// Sets a keyed card's wait for a failure, and returns the card's note.
    private func record(_ failure: APIFailure, card: String, keyKind: String) -> String {
        switch failure {
        case .rateLimited:
            return Self.rateLimitMessage(until: backoff.rateLimited(card, retryAfter: nil))
        case .failed:
            backoff.failed(card)
        case .noKey, .rejected, .offline:
            backoff.noNewWait(card)
        }
        return Self.message(for: failure, keyKind: keyKind)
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
        claude = .ready(PlanUsage(
            plan: "Max 5×",
            limits: [
                PlanLimit(id: LimitID("claude", "five_hour"), title: "5-hour session", percent: 34, resetsAt: .now.addingTimeInterval(2.5 * 3600.0), window: 5 * 3600),
                PlanLimit(id: LimitID("claude", "seven_day"), title: "Weekly", percent: 58, resetsAt: .now.addingTimeInterval(3 * 86_400.0), window: 7 * 86_400),
            ],
            fetchedAt: .now
        ))
        // Read 20 minutes ago, so the render shows the stale clock.
        openRouter = .ready(OpenRouterCredits(totalCredits: 20, totalUsage: 7.35, fetchedAt: .now.addingTimeInterval(-20 * 60)).usage)
        anthropic = .ready(AnthropicSpend(monthUsd: 42.18, through: .now, fetchedAt: .now).usage)
        setUpPlans = [CodexPlan()]
        needsSignIn = []
        plans = ["codex": .ready(PlanUsage(
            plan: "Plus",
            limits: [
                PlanLimit(id: LimitID("codex", "primary_window"), title: "5-hour", percent: 21, resetsAt: .now.addingTimeInterval(3 * 3600.0), window: 5 * 3600),
                PlanLimit(id: LimitID("codex", "secondary_window"), title: "Weekly", percent: 47, resetsAt: .now.addingTimeInterval(4 * 86_400.0), window: 7 * 86_400),
            ],
            fetchedAt: .now
        ))]
    }
}

/// Reads the card caches saved before the shared model (#150), so the first launch after the
/// update still shows each card's last value. The next good read saves the new shape over it.
enum LegacyUsageCache {
    /// A cache from before #150 that can become a card's reading.
    protocol Reading: Decodable {
        var usage: PlanUsage { get }
    }

    nonisolated struct Limit: Decodable {
        var id: String
        var title: String
        var percent: Double
        var resetsAt: Date?
    }

    /// The old Claude cache: its windows and plan.
    nonisolated struct Claude: Reading {
        var windows: [Limit]
        var plan: String?
        var fetchedAt: Date

        var usage: PlanUsage {
            let lengths = Dictionary(ClaudeLimits.knownWindows.map { ($0.key, $0.window) }, uniquingKeysWith: { first, _ in first })
            return PlanUsage(
                plan: plan,
                limits: windows.map {
                    PlanLimit(id: LimitID(ClaudeLimits.provider, $0.id), title: $0.title, percent: $0.percent, resetsAt: $0.resetsAt, window: lengths[$0.id])
                },
                fetchedAt: fetchedAt
            )
        }
    }

    /// The old tool card cache, with string ids and one balance.
    nonisolated struct Plan: Decodable {
        struct Balance: Decodable {
            var amount: Double
            var isDollars: Bool
        }

        var plan: String?
        var limits: [Limit]
        var balance: Balance?
        var fetchedAt: Date

        func usage(provider: String) -> PlanUsage {
            PlanUsage(
                plan: plan,
                limits: limits.map { PlanLimit(id: LimitID(provider, $0.id), title: $0.title, percent: $0.percent, resetsAt: $0.resetsAt) },
                balances: balance.map {
                    [$0.isDollars
                        ? PlanBalance(id: LimitID(provider, "balance"), amount: $0.amount, unit: .dollars)
                        : PlanBalance(id: LimitID(provider, "credits"), amount: $0.amount, unit: .count("credits"))]
                } ?? [],
                fetchedAt: fetchedAt
            )
        }
    }

    /// The saved reading under `name`, in the new shape or the old one.
    static func load(_ name: String, from storage: WidgetStorage, legacy: (some Reading).Type) -> PlanUsage? {
        storage.decoded(PlanUsage.self, for: name) ?? storage.decoded(legacy, for: name)?.usage
    }

    static func loadPlan(_ name: String, provider: String, from storage: WidgetStorage) -> PlanUsage? {
        storage.decoded(PlanUsage.self, for: name) ?? storage.decoded(Plan.self, for: name)?.usage(provider: provider)
    }
}

extension OpenRouterCredits: LegacyUsageCache.Reading {}
extension AnthropicSpend: LegacyUsageCache.Reading {}
