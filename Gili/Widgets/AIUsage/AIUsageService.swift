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

    private let storage: WidgetStorage
    private let island: Island
    private let t3URL: URL
    private let claudeClient = ClaudeLimitsClient()
    private let openRouterClient = OpenRouterClient()
    private let anthropicClient = AnthropicSpendClient()
    private var pollers: [Task<Void, Never>] = []
    private var claudeDelay = ClaudeLimitsPolicy.interval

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
    }

    func stop() {
        pollers.forEach { $0.cancel() }
        pollers.removeAll()
    }

    // MARK: T3 Code

    /// Reads the T3 cache again. The file is small, so this is cheap.
    func refreshT3() {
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
            claude = .ready(limits)
            claudeNote = nil
            storage.encode(limits, for: "claudeLimits")
            warnIfNeeded(limits)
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
            openRouter = .ready(credits)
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

    /// Pops once when a window passes 80%, and once more at 95%. A new window starts over.
    private func warnIfNeeded(_ limits: ClaudeLimits) {
        var warned = storage.decoded([String: Double].self, for: "claudeWarned") ?? [:]
        let current = Set(limits.windows.map(ClaudeLimitsPolicy.warningKey))
        warned = warned.filter { current.contains($0.key) }
        for window in limits.windows {
            let key = ClaudeLimitsPolicy.warningKey(window)
            guard let threshold = ClaudeLimitsPolicy.threshold(for: window.percent),
                  threshold > (warned[key] ?? 0) else { continue }
            warned[key] = threshold
            var detail = "\(Int(window.percent))% used"
            if let resetsAt = window.resetsAt {
                detail += " · resets \(TimeFormat.shared.string(resetsAt))"
            }
            island.pop(Pop(source: "aiusage", symbol: "gauge.with.needle", title: "Claude \(window.title)", detail: detail, duration: .seconds(8)))
        }
        storage.encode(warned, for: "claudeWarned")
    }
}
