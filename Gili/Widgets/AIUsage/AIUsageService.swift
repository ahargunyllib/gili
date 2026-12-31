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
    /// The Claude Code accounts on this Mac, the first account (`~/.claude`) first.
    private(set) var claudeAccounts: [ClaudeAccount] = [.first]
    /// Each Claude account's card, by card id: `claude`, `claude@1e91dd84`.
    private(set) var claudeCards: [String: UsageCardState<PlanUsage>] = [:]
    /// Why a Claude card shows an older value, like "Rate limited. Next try 10:42."
    private(set) var claudeNotes: [String: String] = [:]
    private(set) var openRouter: UsageCardState<PlanUsage> = .loading
    private(set) var openRouterNote: String?
    private(set) var anthropic: UsageCardState<PlanUsage> = .loading
    private(set) var anthropicNote: String?
    /// The coding tools' plan cards, by card id: `codex`, `codex@<folder hash>`, `ollama@2`.
    private(set) var plans: [String: UsageCardState<PlanUsage>] = [:]
    /// Why a plan card shows an older value.
    private(set) var planNotes: [String: String] = [:]
    /// Tools whose card wants a **Sign in** button.
    private(set) var needsSignIn: Set<String> = []
    /// Why each card couldn't read last time, by card id. Cleared by its next good read.
    /// A card with no key or no T3 cache isn't set up, so it has no problem.
    private(set) var problems: [String: UsageProblem] = [:]
    /// The tool accounts set up on this Mac, in card order. Read again when the page opens.
    private(set) var setUpPlans: [PlanAccount] = []
    /// The typed-key accounts with every key saved, by card id. Only these have a card.
    private(set) var typedKeysSaved: Set<String> = []
    /// The home folders added for tools that read one, like Codex's `CODEX_HOME`, by tool id.
    private(set) var homes: [String: [String]] {
        didSet { storage.encode(homes, for: "homes") }
    }
    /// The added accounts of each typed-key tool, by tool id, like `["2", "3"]`.
    private(set) var keyAccounts: [String: [String]] {
        didSet { storage.encode(keyAccounts, for: "keyAccounts") }
    }
    /// The providers whose accounts show as one merged card, while they have more than one.
    private(set) var merged: Set<String> {
        didSet { storage.encode(merged, for: "merged") }
    }
    /// Hidden cards and limits, the card and limit order, and card names. Saved on every change.
    private(set) var layout: UsageLayout {
        didSet {
            storage.encode(layout, for: "layout")
            islandPinsChanged()
        }
    }
    /// The limits I pinned to the island, oldest first. Saved on every change.
    private(set) var pins: IslandPins {
        didSet {
            storage.encode(pins, for: "islandPins")
            islandPinsChanged()
        }
    }
    /// The notices for every limit card. All off by default. Its warning and critical levels
    /// are the levels the priority groups use too.
    var notices: PlanNoticeSettings {
        didSet {
            storage.encode(notices, for: "notices")
            restartNoticePoller()
        }
    }

    /// Privacy mode: while the screen is shared or recorded, the page and the notices blur
    /// account names, emails and money. On by default.
    var privacyMode: Bool {
        didSet {
            storage.set(privacyMode, for: "privacyMode")
            watchCapture()
            updatePrivatePeek()
        }
    }

    /// True while names and money blur: privacy mode is on and the screen is captured.
    var blursPrivate: Bool {
        PrivacyMode.blurs(enabled: privacyMode, captured: island.isScreenCaptured)
    }

    /// Used or left, and countdown or exact reset, for every card.
    let display: UsageDisplay
    /// When each card may read again, after an error or a 429.
    let backoff: RefreshBackoff
    /// When each card last tried its hourly secondary read, like Codex's token history.
    let secondaryReads: SecondaryReads

    /// The plan accounts to read: set up, with a card that shows. A hidden tool card isn't
    /// read. While merged, every account is read for the merged card.
    var shownPlans: [PlanAccount] {
        setUpPlans.filter { account in
            let provider = account.provider.id
            return layout.showsCard(isMerging(provider) ? Self.mergedCard(provider) : account.id)
        }
    }

    private let storage: WidgetStorage
    private let island: Island
    private let t3URL: URL
    /// Every coding tool with a plan card. Tests pass their own.
    private let providers: [any PlanProvider]
    /// Where the typed-key tools' keys are saved. Tests pass their own.
    private let keyStore: any PlanKeyStore
    /// True in render mode: the made-up numbers stay, and the T3 cache isn't read.
    private var showsSample = false
    private let claudeClient = ClaudeLimitsClient()
    private let openRouterClient: OpenRouterClient
    private let anthropicClient = AnthropicSpendClient()
    private var pollers: [Task<Void, Never>] = []
    private var noticePoller: Task<Void, Never>?
    /// What popped in each limit's window, saved so a relaunch doesn't pop it again.
    @ObservationIgnored private var noticeMemory: NoticeMemory
    /// Cards reading right now, so ⌘R and a poll don't ask twice at once.
    private var reading: Set<String> = []
    /// When each Claude account reads next, by card id.
    @ObservationIgnored private var claudeDue: [String: Date] = [:]

    /// How often the open page reads the plans, and how often notices read them while it's closed.
    static let pageInterval: TimeInterval = 60
    static let noticeInterval: TimeInterval = 10 * 60

    init(
        storage: WidgetStorage,
        island: Island,
        t3URL: URL = T3Usage.cacheURL,
        providers: [any PlanProvider] = PlanProviders.all,
        keyStore: any PlanKeyStore = KeychainKeyStore(),
        openRouterClient: OpenRouterClient = OpenRouterClient()
    ) {
        self.storage = storage
        self.island = island
        self.t3URL = t3URL
        self.providers = providers
        self.keyStore = keyStore
        self.openRouterClient = openRouterClient
        display = UsageDisplay(storage: storage)
        backoff = RefreshBackoff(storage: storage)
        secondaryReads = SecondaryReads(storage: storage)
        // The storage keys keep their old names, so a cache saved before #150 is still found.
        if let cached = LegacyUsageCache.load("claudeLimits", from: storage, legacy: LegacyUsageCache.Claude.self) {
            claudeCards = [Card.claude: .ready(cached)]
        }
        if let cached = LegacyUsageCache.load("openRouterCredits", from: storage, legacy: OpenRouterCredits.self) {
            openRouter = .ready(cached)
        }
        if let cached = LegacyUsageCache.load("anthropicSpend", from: storage, legacy: AnthropicSpend.self) {
            anthropic = .ready(cached)
        }
        // Tool cards hidden before #154 were saved on their own; they become hidden cards.
        layout = storage.decoded(UsageLayout.self, for: "layout")
            ?? UsageLayout(hiddenCards: Set(storage.decoded([String].self, for: "hiddenPlans") ?? []))
        notices = storage.decoded(PlanNoticeSettings.self, for: "notices") ?? PlanNoticeSettings()
        noticeMemory = storage.decoded(NoticeMemory.self, for: "noticeMemory") ?? NoticeMemory()
        homes = storage.decoded([String: [String]].self, for: "homes") ?? [:]
        keyAccounts = storage.decoded([String: [String]].self, for: "keyAccounts") ?? [:]
        merged = storage.decoded(Set<String>.self, for: "merged") ?? []
        privacyMode = storage.bool("privacyMode", default: true)
        pins = storage.decoded(IslandPins.self, for: "islandPins") ?? IslandPins()
        for provider in providers {
            if let cached = LegacyUsageCache.loadPlan("plan.\(provider.id)", provider: provider.id, from: storage) {
                plans[provider.id] = .ready(cached)
            }
        }
        findSetUpPlans()
        watchCapture()
        updatePrivatePeek()
    }

    /// The island checks for a screen share while the AI page shows, only with privacy mode on.
    private func watchCapture() {
        if privacyMode {
            island.privateTabs.insert(AIUsageWidget.widgetID)
        } else {
            island.privateTabs.remove(AIUsageWidget.widgetID)
        }
    }

    // MARK: Lifecycle

    func start() {
        guard pollers.isEmpty else { return }
        Task { await findTypedKeys() }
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
                await self.findClaudeAccounts()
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
        Task {
            await findClaudeAccounts()
            _ = await refreshClaude(skippingBackoff: true)
        }
        Task { await refreshOpenRouter(skippingBackoff: true) }
        Task { await refreshAnthropic(skippingBackoff: true) }
        Task {
            await findTypedKeys()
            await refreshPlans(skippingBackoff: true)
        }
    }

    /// The note for a card that a 429 asked to wait.
    static func rateLimitMessage(until: Date) -> String {
        "Rate limited. Next try \(TimeFormat.shared.string(until))."
    }

    // MARK: Plan cards

    /// Looks again for the tool accounts set up on this Mac: each tool's first account and its
    /// added home folders when signed in, and the typed-key accounts whose keys are saved.
    func findSetUpPlans() {
        setUpPlans = providers.flatMap(accounts(for:)).filter { account in
            account.provider.keyFields.isEmpty ? account.provider.isSetUp() : typedKeysSaved.contains(account.id)
        }
        for account in setUpPlans where account.account != nil && plans[account.id] == nil {
            if let cached = storage.decoded(PlanUsage.self, for: "plan.\(account.id)") {
                plans[account.id] = .ready(cached)
            }
        }
    }

    /// A tool's accounts, set up or not: the first one, then each added home folder or key.
    /// With more than one, each is named by its sign-in when it says who it is.
    func accounts(for provider: any PlanProvider) -> [PlanAccount] {
        var accounts = [PlanAccount(provider: provider, account: nil)]
        for path in homes[provider.id] ?? [] {
            let folder = URL(filePath: path, directoryHint: .isDirectory)
            if let atHome = provider.atHome(folder) {
                accounts.append(PlanAccount(provider: atHome, account: AccountHash.folder(folder)))
            }
        }
        if !provider.keyFields.isEmpty {
            accounts += (keyAccounts[provider.id] ?? []).map { PlanAccount(provider: provider, account: $0) }
        }
        if accounts.count > 1, provider.readsHomes {
            for index in accounts.indices {
                accounts[index].name = accounts[index].provider.accountName()
            }
        }
        return accounts
    }

    /// Checks which typed-key accounts have every key saved, then finds the set-up tools again.
    func findTypedKeys() async {
        var saved: Set<String> = []
        for provider in providers where !provider.keyFields.isEmpty {
            for account in accounts(for: provider) where await savedKeys(account) != nil {
                saved.insert(account.id)
            }
        }
        typedKeysSaved = saved
        findSetUpPlans()
    }

    /// A typed-key account's saved values, by the tool's own field accounts, or nil while any
    /// is missing. Sign-in tools need none.
    private func savedKeys(_ account: PlanAccount) async -> PlanKeys? {
        var keys: PlanKeys = [:]
        for field in account.provider.keyFields {
            guard let value = await keyStore.value(PlanAccount.keychainAccount(field, account: account.account)), !value.isEmpty else { return nil }
            keys[field.account] = value
        }
        return keys
    }

    /// The tools read from keys I type, in card order, for Settings.
    var typedKeyProviders: [any PlanProvider] {
        providers.filter { !$0.keyFields.isEmpty }
    }

    /// The tools that read a home folder, like Codex, for Settings.
    var homeProviders: [any PlanProvider] {
        providers.filter(\.readsHomes)
    }

    /// True for a card that reads keys I type: OpenRouter, Anthropic and the typed-key tools.
    func isTypedKey(_ card: String) -> Bool {
        let provider = LimitID.parts(ofCard: card).provider
        return card == Card.openRouter || card == Card.anthropic || providers.contains { $0.id == provider && !$0.keyFields.isEmpty }
    }

    /// Saves or removes one of a typed-key account's keys, then reads its card again.
    /// An account missing any key has no card, and nothing to fix.
    func setKey(_ value: String, field: PlanKeyField, provider id: String, account: String? = nil) {
        keyStore.set(value.trimmingCharacters(in: .whitespacesAndNewlines), for: PlanAccount.keychainAccount(field, account: account))
        let card = LimitID.card(id, account: account)
        forgetPlan(card)
        Task {
            await findTypedKeys()
            if let plan = shownPlans.first(where: { $0.id == card }) {
                await readPlan(plan, now: .now, skippingBackoff: true)
            }
        }
    }

    /// Adds another account to a typed-key tool, numbered from 2. Its card shows once its keys are saved.
    @discardableResult
    func addKeyAccount(provider id: String) -> String {
        let taken = (keyAccounts[id] ?? []).compactMap { Int($0) }
        let account = String(max(taken.max() ?? 1, 1) + 1)
        keyAccounts[id, default: []].append(account)
        return account
    }

    /// Removes an added typed-key account, and deletes its keys from the Keychain.
    func removeKeyAccount(provider id: String, account: String) {
        if let provider = providers.first(where: { $0.id == id }) {
            for field in provider.keyFields {
                keyStore.set("", for: PlanAccount.keychainAccount(field, account: account))
            }
        }
        keyAccounts[id]?.removeAll { $0 == account }
        if keyAccounts[id]?.isEmpty == true { keyAccounts[id] = nil }
        forgetPlan(LimitID.card(id, account: account))
        Task { await findTypedKeys() }
    }

    /// Adds another home folder to a tool that reads one, like a second `CODEX_HOME`, then reads it.
    func addHome(_ folder: URL, provider id: String) {
        guard let provider = providers.first(where: { $0.id == id }), provider.readsHomes else { return }
        let path = folder.standardizedFileURL.path
        let taken = accounts(for: provider).compactMap { $0.provider.homeFolder?.standardizedFileURL.path }
        guard !taken.contains(path), !(homes[id] ?? []).contains(path) else { return }
        homes[id, default: []].append(path)
        findSetUpPlans()
        let card = LimitID.card(id, account: AccountHash.folder(folder))
        Task {
            if let plan = shownPlans.first(where: { $0.id == card }) {
                await readPlan(plan, now: .now, skippingBackoff: true)
            }
        }
    }

    /// Removes an added home folder. Gili never touches the folder itself.
    func removeHome(_ path: String, provider id: String) {
        homes[id]?.removeAll { $0 == path }
        if homes[id]?.isEmpty == true { homes[id] = nil }
        forgetPlan(LimitID.card(id, account: AccountHash.folder(URL(filePath: path, directoryHint: .isDirectory))))
        findSetUpPlans()
    }

    /// Drops a plan card's reading, so a new key or folder reads its own history and plan.
    private func forgetPlan(_ card: String) {
        secondaryReads.forget("plan.\(card)")
        storage.set(nil, for: "plan.\(card)")
        plans[card] = nil
        planNotes[card] = nil
        problems[card] = nil
        needsSignIn.remove(card)
    }

    /// Reads the plans while the page shows. The page's task cancels it when the page goes.
    func readPlansWhileOpen() async {
        await findTypedKeys()
        while !Task.isCancelled {
            await refreshPlans()
            await Presence.shared.sleep(for: .seconds(Self.pageInterval))
            await Presence.shared.whenHere()
        }
    }

    /// True when the plans are read every 10 minutes, page open or not: a notice is on, or a
    /// tool card's limit is pinned to the island. Claude keeps its own poll either way.
    var readsInBackground: Bool {
        notices.anyOn || pins.needsBackgroundReads(layout: layout)
    }

    /// While the plans read in the background, they are read every 10 minutes, page open or not.
    private func restartNoticePoller() {
        noticePoller?.cancel()
        noticePoller = nil
        guard readsInBackground, !pollers.isEmpty else { return }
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
        for account in shownPlans {
            await readPlan(account, now: now, skippingBackoff: skippingBackoff)
        }
    }

    /// Reads one plan account's card, with its saved keys for a typed-key tool. Each account
    /// has its own backoff, history hour and cache, under its card id.
    private func readPlan(_ account: PlanAccount, now: Date, skippingBackoff: Bool) async {
        let provider = account.provider
        let id = account.id
        let card = "plan.\(id)"
        if let until = backoff.rateLimitedUntil(card, now: now) {
            problems[id] = .rateLimited
            showPlanFailure(id, message: Self.rateLimitMessage(until: until))
            return
        }
        guard backoff.mayRead(card, now: now, skippingBackoff: skippingBackoff), reading.insert(card).inserted else { return }
        defer { reading.remove(card) }
        guard let keys = await savedKeys(account) else {
            // A key was removed outside Settings: no key, no card, nothing to fix.
            typedKeysSaved.remove(id)
            findSetUpPlans()
            return
        }
        if plans[id] == nil { plans[id] = .loading }
        do {
            var usage = try await provider.fetch(keys: keys).tagged(account: account.account)
            let old = plans[id]?.value
            let extras = await readExtras(account, keys: keys, last: old, now: now)
            if usage.history.isEmpty, let history = extras.history {
                usage.history = history
            }
            if usage.plan == nil {
                usage.plan = extras.plan
            }
            planNotes[id] = nil
            problems[id] = nil
            needsSignIn.remove(id)
            backoff.succeeded(card)
            storage.encode(usage, for: card)
            store(usage, provider: provider.id, card: id, old: old, now: now) {
                plans[id] = .ready(usage)
            }
        } catch {
            let message: String
            switch error {
            case .signedOut(let text):
                message = text
                needsSignIn.insert(id)
                backoff.noNewWait(card)
            case .keyRefused(let text):
                message = text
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
            problems[id] = UsageProblem(error)
            showPlanFailure(id, message: message)
        }
    }

    /// A tool's history rows and plan name: read again when its hour is up, else the last ones.
    /// A failed read keeps the last ones, and never changes the card, its problem or its backoff.
    /// Each is nil when the tool has none and none was read before.
    private func readExtras(_ account: PlanAccount, keys: PlanKeys, last: PlanUsage?, now: Date) async -> (history: [UsageHistoryRow]?, plan: String?) {
        let card = "plan.\(account.id)"
        let lastHistory = last.flatMap { $0.history.isEmpty ? nil : $0.history }
        guard secondaryReads.isDue(card, now: now) else { return (lastHistory, last?.plan) }
        secondaryReads.record(card, now: now)
        let history = (try? await account.provider.fetchHistory(keys: keys, now: now)) ?? lastHistory
        let plan = (try? await account.provider.fetchPlan(keys: keys)) ?? last?.plan
        return (history, plan)
    }

    /// Saves one account's new reading with `save`, then pops what it calls for: on the
    /// account's own card, or on the merged card while its provider is merged.
    private func store(_ usage: PlanUsage, provider: String, card: String, old: PlanUsage?, now: Date, save: () -> Void) {
        let mergedCard = Self.mergedCard(provider)
        let merging = isMerging(provider)
        let before = merging ? reading(of: mergedCard) : nil
        save()
        if merging, let after = reading(of: mergedCard) {
            popNotices(card: mergedCard, old: before, new: after, now: now)
        } else {
            popNotices(card: card, old: old, new: usage, now: now)
        }
    }

    private func showPlanFailure(_ id: String, message: String) {
        var state = plans[id] ?? .loading
        var note = planNotes[id]
        keepLastValue(&state, note: &note, message: message)
        plans[id] = state
        planNotes[id] = note
    }

    /// Pops what the new read calls for, under the card's name, once per window. Hidden limits never pop.
    func popNotices(card: String, old: PlanUsage?, new: PlanUsage, now: Date = .now) {
        var memory = noticeMemory
        let found = PlanNotice.notices(from: old, to: new, settings: notices, layout: layout, memory: &memory, now: now)
        if memory != noticeMemory {
            noticeMemory = memory
            storage.encode(memory, for: "noticeMemory")
        }
        for notice in found {
            var pop = notice.pop(tool: name(of: card), now: now)
            pop.detailIsPrivate = pop.detailIsPrivate && privacyMode
            island.pop(pop)
        }
    }

    // MARK: Island

    /// True when a limit is pinned to the island.
    func isPinned(_ id: LimitID) -> Bool { pins.contains(id) }

    /// True when a limit can be pinned: it isn't hidden.
    func canPin(_ id: LimitID) -> Bool { IslandPins.canPin(id, layout: layout) }

    /// Pins a limit to the island. With both places taken, it replaces the oldest.
    func pin(_ id: LimitID) { pins.pin(id, layout: layout) }

    func unpin(_ id: LimitID) { pins.unpin(id) }

    /// The name of the pin that pinning `id` would replace, like "Claude 5-hour session".
    func pinReplaced(by id: LimitID) -> String? {
        guard canPin(id), let old = pins.replaced(by: id, layout: layout) else { return nil }
        let title = reading(of: old.card)?.limits.first { $0.id == old }?.title ?? old.key
        return "\(name(of: old.card)) \(title)"
    }

    /// The pins that show on the island, with their latest readings.
    func pinnedLimits(now: Date = .now) -> [PinnedLimit] {
        IslandPins.limits(pins.shown(in: layout), reading: reading(of:), warningLevel: notices.warningLevel, now: now)
    }

    /// The AI limits idle look: every pin, or nil with nothing pinned.
    var islandLimits: PeekContent? {
        IslandLimitsView.content(pinnedLimits(), amount: display.amount, blurs: blursPrivate)
    }

    /// The peek: the pins, while one of them is Running out.
    var runningOutPeek: PeekContent? {
        let limits = pinnedLimits()
        guard IslandPins.peeks(limits) else { return nil }
        return IslandLimitsView.content(limits, amount: display.amount, blurs: blursPrivate)
    }

    /// Pins or hidden limits changed: read in the background only while it's needed, and
    /// watch for a screen share while a pin may show money.
    private func islandPinsChanged() {
        if readsInBackground != (noticePoller != nil) { restartNoticePoller() }
        updatePrivatePeek()
    }

    /// The closed island may show money while privacy mode is on and a shown pin is money, or
    /// has no reading yet to tell. A limit keeps its unit, so this is checked only on a change.
    private func updatePrivatePeek() {
        let money = pins.shown(in: layout).contains { id in
            guard let limit = reading(of: id.card)?.limits.first(where: { $0.id == id }) else { return true }
            return limit.isPrivate
        }
        island.privatePeek = privacyMode && money
    }

    // MARK: Layout

    /// The cards that are always on the page, in their first order. Tool cards follow.
    enum Card {
        static let t3 = "t3"
        static let claude = ClaudeLimits.provider
        static let openRouter = "openrouter"
        static let anthropic = "anthropic"
        /// Anthropic comes before OpenRouter, so it sits under Claude. More Claude accounts
        /// follow the first one.
        static let fixed = [t3, claude, anthropic, openRouter]
        /// The small cards, with one dollar figure.
        static let small: Set<String> = [anthropic]

        /// True when a small card may sit under this card. T3 Code and OpenRouter are too full.
        static func sharesColumn(_ card: String) -> Bool {
            card != t3 && card != openRouter
        }
    }

    /// Every card, hidden or not: the fixed ones with each Claude account (or the merged card)
    /// in Claude's place, then each tool account set up on this Mac (or each tool's merged card).
    var allCards: [String] {
        Card.fixed.flatMap { $0 == Card.claude ? claudeCardIDs : [$0] } + planCardIDs
    }

    /// The Claude cards: one per account, or the merged one.
    private var claudeCardIDs: [String] {
        isMerging(Card.claude) ? [Self.mergedCard(Card.claude)] : claudeAccounts.map(\.card)
    }

    /// The tool cards in tool order: one per set-up account, or each tool's merged one.
    private var planCardIDs: [String] {
        providers.flatMap { provider -> [String] in
            let accounts = setUpPlans.filter { $0.provider.id == provider.id }
            guard !accounts.isEmpty else { return [] }
            return isMerging(provider.id) ? [Self.mergedCard(provider.id)] : accounts.map(\.id)
        }
    }

    /// Every card, hidden or not, in my order. Settings lists these.
    var orderedCards: [String] {
        layout.orderedCards(allCards)
    }

    /// The cards that show, in my order.
    var shownCards: [String] {
        layout.shownCards(allCards)
    }

    /// A card's own name. A second account is numbered, like "Claude 2"; a merged card has the tool's name.
    func defaultName(of card: String) -> String {
        let (provider, account) = LimitID.parts(ofCard: card)
        let title = switch provider {
        case Card.t3: "T3 Code"
        case Card.claude: "Claude"
        case Card.openRouter: "OpenRouter"
        case Card.anthropic: "Anthropic"
        default: providers.first { $0.id == provider }?.title ?? provider
        }
        guard let account, account != LimitID.merged else { return title }
        // A typed key's number is short; a folder's 8-digit hash can be all digits too.
        if account.count < 8, let number = Int(account) { return "\(title) \(number)" }
        let cards = accountCards(provider)
        return "\(title) \((cards.firstIndex(of: card) ?? cards.count) + 1)"
    }

    /// A card's name: the one I gave it, or its own.
    func name(of card: String) -> String {
        layout.name(of: card, default: defaultName(of: card))
    }

    /// Who an account's card belongs to, like an email, while its tool has more than one
    /// account; "3 accounts" on a merged card. Nil when there is nothing to tell apart.
    func accountName(of card: String) -> String? {
        let (provider, account) = LimitID.parts(ofCard: card)
        let cards = accountCards(provider)
        if account == LimitID.merged { return "\(cards.count) accounts" }
        guard cards.count > 1 else { return nil }
        if provider == Card.claude { return claudeAccounts.first { $0.card == card }?.name }
        return setUpPlans.first { $0.id == card }?.name
    }

    /// A card's name and account line, as the page shows them or as a picture does. A picture
    /// leaves names out: a card I renamed shows its own name, and an account's email goes. A
    /// merged card keeps "3 accounts", which names no one.
    func label(of card: String, forPicture: Bool = false) -> CardLabel {
        guard forPicture else { return CardLabel(name: name(of: card), account: accountName(of: card)) }
        return CardLabel(name: defaultName(of: card), account: Self.isMergedCard(card) ? accountName(of: card) : nil)
    }

    // MARK: Accounts

    /// The id of a provider's merged card: `claude@merged`.
    static func mergedCard(_ provider: String) -> String {
        LimitID.card(provider, account: LimitID.merged)
    }

    /// True for a merged card's id.
    static func isMergedCard(_ card: String) -> Bool {
        LimitID.parts(ofCard: card).account == LimitID.merged
    }

    /// A provider's account cards, merged or not: each Claude account, or each set-up tool account.
    func accountCards(_ provider: String) -> [String] {
        provider == Card.claude
            ? claudeAccounts.map(\.card)
            : setUpPlans.filter { $0.provider.id == provider }.map(\.id)
    }

    /// True for a provider whose accounts can merge: Claude and the tools that read a home folder.
    func canMerge(_ provider: String) -> Bool {
        provider == Card.claude || providers.contains { $0.id == provider && $0.readsHomes }
    }

    /// True while a provider's accounts show as one card: Merge is on and it has more than one.
    func isMerging(_ provider: String) -> Bool {
        merged.contains(provider) && accountCards(provider).count > 1
    }

    /// Turns Merge on or off for a provider. The merged card takes the first account's place.
    func setMerged(_ on: Bool, provider: String) {
        guard canMerge(provider) else { return }
        if on {
            merged.insert(provider)
            layout.place(Self.mergedCard(provider), at: provider)
        } else {
            merged.remove(provider)
        }
    }

    /// The merged card's state, from each account's card.
    func mergedState(_ provider: String) -> UsageCardState<PlanUsage> {
        AccountMerge.state(accountCards(provider).map { (name(of: $0), state(of: $0)) }, provider: provider)
    }

    /// The account whose problem a merged card shows: the first that needs me, else the
    /// first with any problem.
    private func problemAccount(_ provider: String) -> String? {
        let cards = accountCards(provider)
        return cards.first { problems[$0]?.needsAttention == true } ?? cards.first { problems[$0] != nil }
    }

    /// Why a card couldn't read last time. A merged card shows its accounts' worst.
    func problem(of card: String) -> UsageProblem? {
        guard Self.isMergedCard(card) else { return problems[card] }
        return problemAccount(LimitID.parts(ofCard: card).provider).flatMap { problems[$0] }
    }

    // MARK: Readings

    /// A limit card's state: a Claude account, OpenRouter, Anthropic, a tool account, or a merged card.
    func state(of card: String) -> UsageCardState<PlanUsage> {
        let provider = LimitID.parts(ofCard: card).provider
        if Self.isMergedCard(card) { return mergedState(provider) }
        switch card {
        case Card.openRouter: return openRouter
        case Card.anthropic: return anthropic
        default: return provider == Card.claude ? claudeCards[card] ?? .loading : plans[card] ?? .loading
        }
    }

    /// Why a limit card shows an older value. A merged card names the account.
    func note(of card: String) -> String? {
        let provider = LimitID.parts(ofCard: card).provider
        if Self.isMergedCard(card) {
            for account in accountCards(provider) {
                if let note = note(of: account) { return "\(name(of: account)): \(note)" }
            }
            // An account with no value while the others have one.
            guard mergedState(provider).value != nil else { return nil }
            for account in accountCards(provider) {
                if case .unavailable(let message) = state(of: account) { return "\(name(of: account)): \(message)" }
            }
            return nil
        }
        switch card {
        case Card.openRouter: return openRouterNote
        case Card.anthropic: return anthropicNote
        default: return provider == Card.claude ? claudeNotes[card] : planNotes[card]
        }
    }

    /// The first Claude account's card.
    var claude: UsageCardState<PlanUsage> { state(of: Card.claude) }

    /// A card's latest reading, with every limit. T3 Code has none.
    func reading(of card: String) -> PlanUsage? {
        card == Card.t3 ? nil : state(of: card).value
    }

    /// True when a card has a value to show, so it can be copied as a picture.
    func hasValue(_ card: String) -> Bool {
        card == Card.t3 ? t3.value != nil : state(of: card).value != nil
    }

    /// A card's history row for a period, for the details view. T3 Code's come from its report.
    func historyRow(of card: String, _ period: UsageHistoryRow.Period) -> UsageHistoryRow? {
        if card == Card.t3 { return t3.value?.history.first { $0.period == period } }
        return reading(of: card)?.history(period)
    }

    /// What a card's history rows mean, when its source says.
    func historyNote(of card: String) -> String? {
        if card == Card.openRouter { return Self.openRouterHistoryNote }
        let provider = LimitID.parts(ofCard: card).provider
        return providers.first { $0.id == provider }?.historyNote
    }

    /// A card as the page shows it: hidden limits gone, limits in my order.
    func shown(_ state: UsageCardState<PlanUsage>, card: String) -> UsageCardState<PlanUsage> {
        guard case .ready(let usage) = state else { return state }
        return .ready(layout.apply(to: usage, card: card))
    }

    /// The limits a card shows, in order.
    func shownLimits(of card: String) -> [PlanLimit] {
        reading(of: card).map { layout.apply(to: $0, card: card).limits } ?? []
    }

    // MARK: Priority

    /// The shown cards as the priority groups see them: limits, problem and fix. A picture
    /// leaves names out: each card has its own name, and no message, which can name an account.
    func priorityCards(forPicture: Bool = false) -> [PriorityBoard.Card] {
        shownCards.map { card in
            PriorityBoard.Card(
                id: card,
                name: label(of: card, forPicture: forPicture).name,
                limits: shownLimits(of: card),
                problem: problem(of: card),
                signIn: signIn(of: card),
                typedKey: isTypedKey(card),
                message: forPicture ? nil : problemMessage(of: card)
            )
        }
    }

    /// What a card says about its last failed read: its note, or the message it shows instead of a value.
    func problemMessage(of card: String) -> String? {
        if card == Card.t3 {
            if case .unavailable(let message) = t3 { return message }
            return nil
        }
        if let note = note(of: card) { return note }
        if case .unavailable(let message) = state(of: card) { return message }
        return nil
    }

    /// The priority groups for the shown cards, at the warning notice's level.
    /// `forPicture` leaves names out, for copy as picture.
    func priority(now: Date = .now, forPicture: Bool = false) -> PriorityBoard {
        PriorityBoard(cards: priorityCards(forPicture: forPicture), warningLevel: notices.warningLevel, now: now)
    }

    /// A card's own sign-in: the Claude account's, or the tool account's. A merged card signs
    /// in the account with the problem. Nil for T3 Code and the typed-key cards.
    func signIn(of card: String) -> SignIn? {
        let provider = LimitID.parts(ofCard: card).provider
        if Self.isMergedCard(card) { return problemAccount(provider).flatMap(signIn(of:)) }
        switch card {
        case Card.t3, Card.openRouter, Card.anthropic: return nil
        default:
            if provider == Card.claude { return claudeAccounts.first { $0.card == card }?.signIn }
            return setUpPlans.first { $0.id == card }?.provider.toolSignIn
        }
    }

    /// Runs a Needs attention entry's **Fix**: the tool's own sign-in, or Settings to type the key.
    func perform(_ fix: PriorityBoard.Fix) {
        switch fix {
        case .signIn(let signIn): SignInRunner.run(signIn)
        case .typeKey: island.showSettings(AIUsageWidget.widgetID)
        }
    }

    func setShowsCard(_ shows: Bool, _ card: String) {
        layout.setShowsCard(shows, card)
    }

    func setShowsLimit(_ shows: Bool, _ id: LimitID) {
        layout.setShowsLimit(shows, id)
    }

    func rename(_ card: String, to name: String) {
        layout.rename(card, to: name, default: defaultName(of: card))
    }

    /// Moves a shown card one place left (-1) or right (+1).
    func moveCard(_ card: String, by offset: Int) {
        layout.moveCard(card, by: offset, in: allCards)
    }

    /// Moves cards in Settings' list, hidden ones included.
    func moveCards(fromOffsets source: IndexSet, toOffset destination: Int) {
        layout.moveCards(allCards, fromOffsets: source, toOffset: destination)
    }

    /// Every limit of a card's latest reading, hidden or not, in my order.
    func orderedLimits(of card: String) -> [PlanLimit] {
        layout.orderedLimits(reading(of: card)?.limits ?? [], card: card)
    }

    /// Moves a shown limit one place up (-1) or down (+1) in its card.
    func moveLimit(_ id: LimitID, by offset: Int) {
        layout.moveLimit(id, by: offset, in: reading(of: id.card)?.limits.map(\.id) ?? [])
    }

    /// Moves a card's limits in Settings' list, hidden ones included.
    func moveLimits(of card: String, fromOffsets source: IndexSet, toOffset destination: Int) {
        layout.moveLimits(orderedLimits(of: card).map(\.id), card: card, fromOffsets: source, toOffset: destination)
    }

    /// Gives the open island the keyboard, for the rename field.
    func takeKeyboard() {
        island.takeKeyboard()
    }

    // MARK: T3 Code

    /// Reads the T3 cache again. The file is small, so this is cheap.
    func refreshT3() {
        guard !showsSample else { return }
        do {
            t3 = .ready(T3UsageReport(try T3Usage.read(from: t3URL)))
            problems[Card.t3] = nil
        } catch {
            switch error {
            case .missing:
                t3 = .unavailable("No T3 usage yet. Open the usage view in T3 Code once.")
                problems[Card.t3] = nil
            case .formatChanged:
                t3 = .unavailable("T3 format changed. Gili needs an update to read it.")
                problems[Card.t3] = .formatChanged
            }
        }
    }

    // MARK: Claude plan limits

    /// Finds the Claude Code accounts on this Mac again, from the Keychain's item names.
    func findClaudeAccounts() async {
        guard !showsSample else { return }
        useClaudeAccounts(await ClaudeAccounts.discover())
    }

    /// Takes the accounts found, and each new account's last reading from the cache.
    func useClaudeAccounts(_ accounts: [ClaudeAccount]) {
        for account in accounts where account.account != nil && claudeCards[account.card] == nil {
            if let cached = storage.decoded(PlanUsage.self, for: Self.claudeStorageName(account.card)) {
                claudeCards[account.card] = .ready(cached)
            }
        }
        if accounts != claudeAccounts { claudeAccounts = accounts }
    }

    /// Where a Claude card's reading is saved: `claudeLimits`, as before #161, then
    /// `claudeLimits@<account>` for each other account.
    static func claudeStorageName(_ card: String) -> String {
        let account = LimitID.parts(ofCard: card).account
        return account.map { "claudeLimits@\($0)" } ?? "claudeLimits"
    }

    /// Asks for the plan limits of each account that is due, and returns how long to wait
    /// before the next one is: each account keeps its own poll time, so a short 429 wait on
    /// one never makes another read early. ⌘R reads every account now.
    private func refreshClaude(skippingBackoff: Bool = false) async -> TimeInterval {
        var delay = ClaudeLimitsPolicy.interval
        for account in claudeAccounts {
            if !skippingBackoff, let due = claudeDue[account.card], due > .now {
                delay = min(delay, due.timeIntervalSinceNow)
                continue
            }
            let wait = await refreshClaude(account, skippingBackoff: skippingBackoff)
            claudeDue[account.card] = .now.addingTimeInterval(wait)
            delay = min(delay, wait)
        }
        return max(1, delay)
    }

    /// Asks for one account's plan limits once, and returns how long to wait before the next try:
    /// the poll interval, or what is left of a 429 wait. An error wait only skips polls.
    /// The last good value stays on the card when a try fails. Each account is its own
    /// Anthropic sign-in, so each has its own backoff and 429 wait, under its card id.
    private func refreshClaude(_ account: ClaudeAccount, skippingBackoff: Bool) async -> TimeInterval {
        let card = account.card
        if let until = backoff.rateLimitedUntil(card) {
            problems[card] = .rateLimited
            showClaudeFailure(card, Self.rateLimitMessage(until: until))
            return max(1, until.timeIntervalSinceNow)
        }
        guard backoff.mayRead(card, skippingBackoff: skippingBackoff), reading.insert(card).inserted else {
            return ClaudeLimitsPolicy.interval
        }
        defer { reading.remove(card) }
        guard let credentials = await ClaudeCredentials.load(service: account.service) else {
            showClaudeFailure(card, "Sign in to Claude Code to see your plan limits.")
            problems[card] = .signedOut
            backoff.noNewWait(card)
            return ClaudeLimitsPolicy.interval
        }
        do {
            let usage = try await claudeClient.fetch(credentials).tagged(account: account.account)
            let old = claudeCards[card]?.value
            claudeNotes[card] = nil
            problems[card] = nil
            backoff.succeeded(card)
            storage.encode(usage, for: Self.claudeStorageName(card))
            store(usage, provider: Card.claude, card: card, old: old, now: .now) {
                claudeCards[card] = .ready(usage)
            }
        } catch {
            problems[card] = UsageProblem(error)
            switch error {
            case .expired:
                showClaudeFailure(card, "Claude Code's sign-in expired. Use Claude Code once to renew it.")
                backoff.noNewWait(card)
            case .offline:
                showClaudeFailure(card, "Offline or Anthropic didn't answer.")
                backoff.noNewWait(card)
            case .rateLimited(let retryAfter):
                let until = backoff.rateLimited(card, retryAfter: retryAfter, firstDelay: ClaudeLimitsPolicy.interval)
                showClaudeFailure(card, Self.rateLimitMessage(until: until))
                return max(1, until.timeIntervalSinceNow)
            case .failed(let message):
                showClaudeFailure(card, message)
                backoff.failed(card)
            }
        }
        return ClaudeLimitsPolicy.interval
    }

    // MARK: OpenRouter

    /// Balances change slowly, so the keyed cards ask every 5 minutes.
    static let keyedInterval: TimeInterval = 5 * 60

    /// What the OpenRouter rows mean. Only a management key has Yesterday and 30 days.
    static let openRouterHistoryNote = "UTC days; weeks start Monday."
    static let openRouterKeyKind = "key from openrouter.ai"

    func refreshOpenRouter(skippingBackoff: Bool = false) async {
        guard let key = await Keychain.loadGiliSecret(OpenRouterClient.keyAccount) else {
            openRouter = .unavailable("Add an OpenRouter key in Settings.")
            openRouterNote = nil
            problems[Card.openRouter] = nil
            return
        }
        await readOpenRouter(key: key, skippingBackoff: skippingBackoff)
    }

    /// Reads the OpenRouter card once with this key, unless it waits after a 429 or an error.
    /// A management key also reads the spend history, at most hourly.
    func readOpenRouter(key: String, now: Date = .now, skippingBackoff: Bool = false) async {
        let card = "openRouter"
        if let until = backoff.rateLimitedUntil(card, now: now) {
            problems[Card.openRouter] = .rateLimited
            keepLastValue(&openRouter, note: &openRouterNote, message: Self.rateLimitMessage(until: until))
            return
        }
        guard backoff.mayRead(card, now: now, skippingBackoff: skippingBackoff), reading.insert(card).inserted else { return }
        defer { reading.remove(card) }
        do {
            let result = try await openRouterClient.fetch(key: key, now: now)
            var usage = result.usage
            let old = openRouter.value
            if result.isManagement {
                usage.history = await readOpenRouterHistory(key: key, last: old?.history, now: now)
            }
            openRouter = .ready(usage)
            popNotices(card: Card.openRouter, old: old, new: usage)
            openRouterNote = nil
            problems[Card.openRouter] = nil
            backoff.succeeded(card)
            storage.encode(usage, for: "openRouterCredits")
        } catch {
            problems[Card.openRouter] = UsageProblem(error)
            keepLastValue(&openRouter, note: &openRouterNote, message: record(error, card: card, keyKind: Self.openRouterKeyKind))
        }
    }

    /// A management key's history rows: read again when the hour is up, else the last ones.
    /// A failed read keeps the last rows, and never changes the card, its problem or its backoff.
    private func readOpenRouterHistory(key: String, last: [UsageHistoryRow]?, now: Date) async -> [UsageHistoryRow] {
        let card = "openRouter"
        guard secondaryReads.isDue(card, now: now) else { return last ?? [] }
        secondaryReads.record(card, now: now)
        do {
            return try await openRouterClient.fetchHistory(key: key, now: now)
        } catch {
            return last ?? []
        }
    }

    /// Saves or removes the OpenRouter key, then asks again.
    func setOpenRouterKey(_ key: String) {
        Keychain.setGiliSecret(key.trimmingCharacters(in: .whitespacesAndNewlines), for: OpenRouterClient.keyAccount)
        if key.isEmpty { storage.set(nil, for: "openRouterCredits") }
        // A new key reads its own history now, not the last key's.
        secondaryReads.forget("openRouter")
        openRouter = .loading
        Task { await refreshOpenRouter(skippingBackoff: true) }
    }

    // MARK: Anthropic

    func refreshAnthropic(skippingBackoff: Bool = false) async {
        let card = "anthropic"
        guard let key = await Keychain.loadGiliSecret(AnthropicSpendClient.keyAccount) else {
            anthropic = .unavailable("Add an Admin key in Settings.")
            anthropicNote = nil
            problems[Card.anthropic] = nil
            return
        }
        if let until = backoff.rateLimitedUntil(card) {
            problems[Card.anthropic] = .rateLimited
            keepLastValue(&anthropic, note: &anthropicNote, message: Self.rateLimitMessage(until: until))
            return
        }
        guard backoff.mayRead(card, skippingBackoff: skippingBackoff), reading.insert(card).inserted else { return }
        defer { reading.remove(card) }
        do {
            let usage = try await anthropicClient.fetch(key: key)
            anthropic = .ready(usage)
            anthropicNote = nil
            problems[Card.anthropic] = nil
            backoff.succeeded(card)
            storage.encode(usage, for: "anthropicSpend")
        } catch {
            problems[Card.anthropic] = UsageProblem(error)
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

    /// Keeps a Claude card's last good value with a note, or shows the message when there is none.
    private func showClaudeFailure(_ card: String, _ message: String) {
        var state = claudeCards[card] ?? .loading
        var note = claudeNotes[card]
        keepLastValue(&state, note: &note, message: message)
        claudeCards[card] = state
        claudeNotes[card] = note
    }
}

extension AIUsageService {
    /// Made-up usage for render mode: a month of T3 Code, two Claude Code accounts (the first
    /// with Fable and extra usage, a second on Pro), and a Codex card with Spark, a credit
    /// limit, credits, banked resets and token history.
    /// Two typed-key cards follow: Z.ai with its windows and banked resets, and MiniMax with a
    /// refused key and its **Type key** button.
    /// The priority groups get one of each: the Claude 5-hour runs out, the Codex weekly is use
    /// it or lose it, the Anthropic and MiniMax keys are refused, and the rest is all clear.
    /// The Claude 5-hour and the Codex weekly are pinned to the island.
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
        let second = ClaudeAccount(account: "1e91dd84", service: "\(ClaudeCredentials.service)-1e91dd84", name: "work@example.com")
        claudeAccounts = [ClaudeAccount(account: nil, service: ClaudeCredentials.service, name: "me@example.com"), second]
        claudeNotes = [:]
        claudeCards[second.card] = .ready(PlanUsage(
            plan: "Pro",
            limits: [
                PlanLimit(id: LimitID("claude", "five_hour", account: second.account), title: "5-hour session", percent: 23, resetsAt: .now.addingTimeInterval(1.2 * 3600.0), window: 5 * 3600),
                PlanLimit(id: LimitID("claude", "seven_day", account: second.account), title: "Weekly", percent: 30, resetsAt: .now.addingTimeInterval(2 * 86_400.0), window: 7 * 86_400),
            ],
            fetchedAt: .now
        ))
        claudeCards[Card.claude] = .ready(PlanUsage(
            plan: "Max 5×",
            limits: [
                PlanLimit(id: LimitID("claude", "five_hour"), title: "5-hour session", percent: 82, resetsAt: .now.addingTimeInterval(2.5 * 3600.0), window: 5 * 3600),
                PlanLimit(id: LimitID("claude", "seven_day"), title: "Weekly", percent: 48, resetsAt: .now.addingTimeInterval(3 * 86_400.0), window: 7 * 86_400),
                PlanLimit(id: LimitID("claude", "fable"), title: "Weekly Fable", percent: 35, resetsAt: .now.addingTimeInterval(3 * 86_400.0), window: 7 * 86_400),
                PlanLimit(id: LimitID("claude", ClaudeLimits.extraKey), title: "Extra usage", unit: .dollars, used: 12.34, cap: 50, resetsAt: nil, window: nil),
            ],
            fetchedAt: .now
        ))
        // A management key, read 20 minutes ago, so the render shows the stale clock.
        let utc = OpenRouterPeriod.self
        openRouter = .ready(PlanUsage(
            plan: nil,
            limits: [
                PlanLimit(id: OpenRouterKey.budgetID, title: "Budget", unit: .dollars, used: 40, cap: 100,
                          resetsAt: utc.weekly.interval(at: .now)?.end, window: 7 * 86_400),
                PlanLimit(id: OpenRouterKey.freeRequestsID, title: "Free requests", unit: .count("requests"), used: 18, cap: 50,
                          resetsAt: utc.daily.interval(at: .now)?.end, window: 86_400),
            ],
            balances: [OpenRouterCredits(totalCredits: 20, totalUsage: 7.35, fetchedAt: .now).balanceItem],
            history: [
                UsageHistoryRow(period: .today, cost: 0.84),
                UsageHistoryRow(period: .yesterday, cost: 2.31, tokens: 1_870_000, models: [
                    ModelUsage(model: "anthropic/claude-sonnet-5.5", cost: 1.62, tokens: 910_000),
                    ModelUsage(model: "google/gemini-3-pro", cost: 0.69, tokens: 960_000),
                ]),
                UsageHistoryRow(period: .thisWeek, cost: 6.1),
                UsageHistoryRow(period: .thisMonth, cost: 18.42),
                UsageHistoryRow(period: .last30Days, cost: 27.95, tokens: 24_600_000, models: [
                    ModelUsage(model: "anthropic/claude-sonnet-5.5", cost: 14.2, tokens: 8_100_000),
                    ModelUsage(model: "google/gemini-3-pro", cost: 6.35, tokens: 7_400_000),
                    ModelUsage(model: "openai/gpt-6-mini", cost: 3.1, tokens: 4_900_000),
                    ModelUsage(model: "deepseek/deepseek-v4", cost: 2.2, tokens: 2_800_000),
                    ModelUsage(model: "x-ai/grok-5", cost: 1.4, tokens: 900_000),
                    ModelUsage(model: "meta-llama/llama-5-70b:free", cost: 0, tokens: 500_000),
                    ModelUsage(model: "mistralai/mistral-large-3", cost: 0.7, tokens: 0),
                ]),
            ],
            fetchedAt: .now.addingTimeInterval(-20 * 60)
        ))
        anthropic = .ready(AnthropicSpend(monthUsd: 42.18, through: .now, fetchedAt: .now).usage)
        anthropicNote = Self.message(for: .rejected, keyKind: "Admin key")
        problems = [Card.anthropic: .keyRefused, "minimax": .keyRefused]
        let tools: [any PlanProvider] = [CodexPlan(), ZaiPlan(), MiniMaxPlan()]
        setUpPlans = tools.map { PlanAccount(provider: $0, account: nil) }
        needsSignIn = []
        plans = ["codex": .ready(PlanUsage(
            plan: "Plus",
            limits: [
                PlanLimit(id: LimitID("codex", "primary_window"), title: "5-hour", percent: 21, resetsAt: .now.addingTimeInterval(3 * 3600.0), window: 5 * 3600),
                PlanLimit(id: LimitID("codex", "secondary_window"), title: "Weekly", percent: 30, resetsAt: .now.addingTimeInterval(20 * 3600.0), window: 7 * 86_400),
                PlanLimit(id: LimitID("codex", "spark_primary_window"), title: "Spark 5-hour", percent: 12, resetsAt: .now.addingTimeInterval(4 * 3600.0), window: 5 * 3600),
                PlanLimit(id: LimitID("codex", "spark_secondary_window"), title: "Spark weekly", percent: 41, resetsAt: .now.addingTimeInterval(4 * 86_400.0), window: 7 * 86_400),
                PlanLimit(id: LimitID("codex", "credit_limit"), title: "Credit limit", unit: .count("credits"), used: 120, cap: 500, resetsAt: .now.addingTimeInterval(9 * 86_400.0), window: nil),
            ],
            balances: [
                PlanBalance(id: LimitID("codex", "credits"), amount: 380, unit: .count("credits")),
                PlanBalance(id: LimitID("codex", "banked_resets"), amount: 2, unit: .count("banked resets")),
            ],
            history: [
                UsageHistoryRow(period: .today, tokens: 1_240_000, models: [
                    ModelUsage(model: "gpt-6-codex", turns: 41), ModelUsage(model: "gpt-6-codex-spark", turns: 12),
                ]),
                UsageHistoryRow(period: .yesterday, tokens: 3_420_000, models: [
                    ModelUsage(model: "gpt-6-codex", turns: 96), ModelUsage(model: "gpt-6-codex-spark", turns: 30),
                    ModelUsage(model: "gpt-6-mini", turns: 8),
                ]),
                UsageHistoryRow(period: .last30Days, tokens: 48_900_000, models: [
                    ModelUsage(model: "gpt-6-codex", turns: 1_310), ModelUsage(model: "gpt-6-codex-spark", turns: 402),
                    ModelUsage(model: "gpt-6-mini", turns: 188), ModelUsage(model: "gpt-6", turns: 75),
                    ModelUsage(model: "gpt-5.5-codex", turns: 41), ModelUsage(model: "o5-mini", turns: 22),
                    ModelUsage(model: "gpt-5.5", turns: 9),
                ]),
            ],
            fetchedAt: .now
        ))]
        plans["zai"] = .ready(PlanUsage(
            plan: "GLM Coding Pro",
            limits: [
                PlanLimit(id: LimitID("zai", "tokens_18000"), title: "5-hour", percent: 44, resetsAt: .now.addingTimeInterval(1.5 * 3600.0), window: 5 * 3600),
                PlanLimit(id: LimitID("zai", "tokens_604800"), title: "Weekly", percent: 63, resetsAt: .now.addingTimeInterval(2 * 86_400.0), window: 7 * 86_400),
                PlanLimit(id: LimitID("zai", "web_searches"), title: "Web searches", unit: .count("searches"), used: 120, cap: 1000,
                          resetsAt: .now.addingTimeInterval(12 * 86_400.0), window: nil),
            ],
            balances: [PlanBalance(id: LimitID("zai", "banked_resets"), amount: 1, unit: .count("banked resets"))],
            fetchedAt: .now
        ))
        plans["minimax"] = .unavailable(PlanHTTP.keyRefused)
        // Two limits on the island: the Claude 5-hour runs out, so it peeks too.
        pins = IslandPins([LimitID("claude", "five_hour"), LimitID("codex", "secondary_window")])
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
