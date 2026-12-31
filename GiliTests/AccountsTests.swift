import Foundation
import Synchronization
import Testing
@testable import Gili

/// More than one account per provider (#161): finding Claude Code's accounts, the id scheme,
/// the merge math, notices per account, Codex home folders and typed-key accounts.
struct AccountsTests {
    private let now = Date(timeIntervalSince1970: 1_798_700_400)
    private static let hour: TimeInterval = 3600

    private func storage() throws -> WidgetStorage {
        let defaults = try #require(UserDefaults(suiteName: "gili-accounts-\(UUID().uuidString)"))
        return WidgetStorage(widgetID: "aiusage", defaults: defaults)
    }

    // MARK: Claude account discovery

    @Test func claudeAccountsComeFromTheKeychainItemNames() {
        let services = [
            "Claude Code-credentials-b2c3d4e5",
            "Some other app",
            "Claude Code-credentials",
            "Claude Code-credentials-1e91dd84",
            "Claude Code-credentials-not-hex!",
            "Claude Code-credentials-12345",
        ]
        let accounts = ClaudeAccounts.accounts(services: services, folders: []) { _ in nil }
        let ids: [String?] = [nil, "1e91dd84", "b2c3d4e5"]
        #expect(accounts.map(\.account) == ids)
        let names = ["Claude Code-credentials", "Claude Code-credentials-1e91dd84", "Claude Code-credentials-b2c3d4e5"]
        #expect(accounts.map(\.service) == names)
        let cards = ["claude", "claude@1e91dd84", "claude@b2c3d4e5"]
        #expect(accounts.map(\.card) == cards)
    }

    @Test func theFirstAccountIsAlwaysThere() {
        let accounts = ClaudeAccounts.accounts(services: [], folders: []) { _ in "me@example.com" }
        #expect(accounts == [ClaudeAccount(account: nil, service: "Claude Code-credentials", name: "me@example.com")])
        #expect(accounts[0].signIn == ClaudeLimits.signIn)
    }

    @Test func aSuffixIsTheStartOfTheFoldersSHA256() {
        // `printf %s /Users/me/.claude-work | shasum -a 256`, as Claude Code names the item.
        #expect(AccountHash.short("/Users/me/.claude-work") == "1e91dd84")
    }

    @Test func eachSuffixFindsItsConfigFolderAndName() {
        let work = URL(filePath: "/Users/me/.claude-work", directoryHint: .isDirectory)
        let other = URL(filePath: "/Users/me/.claude-other", directoryHint: .isDirectory)
        let services = ["Claude Code-credentials", "Claude Code-credentials-1e91dd84", "Claude Code-credentials-ffffffff"]
        let accounts = ClaudeAccounts.accounts(services: services, folders: [other, work]) { folder in
            folder == nil ? "me@example.com" : folder == work ? "work@example.com" : "other@example.com"
        }
        #expect(accounts.count == 3)
        #expect(accounts[0].name == "me@example.com")
        #expect(accounts[1].configDir == work)
        #expect(accounts[1].name == "work@example.com")
        #expect(accounts[1].signIn == .command("CLAUDE_CONFIG_DIR='/Users/me/.claude-work' claude"))
        // No folder hashes to it: no name, and no sign-in that would sign in the wrong account.
        #expect(accounts[2].configDir == nil)
        #expect(accounts[2].name == nil)
        #expect(accounts[2].signIn == nil)
    }

    @Test func theAccountNameIsTheEmailElseTheDisplayName() {
        let both = Data(#"{"oauthAccount":{"emailAddress":"me@example.com","displayName":"Me"}}"#.utf8)
        let nameOnly = Data(#"{"oauthAccount":{"emailAddress":"","displayName":"Me"}}"#.utf8)
        let none = Data(#"{"numStartups":3}"#.utf8)
        #expect(ClaudeAccounts.name(fromConfig: both) == "me@example.com")
        #expect(ClaudeAccounts.name(fromConfig: nameOnly) == "Me")
        #expect(ClaudeAccounts.name(fromConfig: none) == nil)
    }

    @Test func shellQuotingSurvivesQuotes() {
        #expect(ShellQuote.quote("/Users/me/it's here") == #"'/Users/me/it'\''s here'"#)
    }

    // MARK: Id scheme

    @Test func theFirstAccountKeepsItsOldIds() throws {
        let first = LimitID("claude", "five_hour")
        #expect(first.description == "claude.five_hour")
        #expect(first.card == "claude")
        let second = LimitID("claude", "five_hour", account: "1e91dd84")
        #expect(second.description == "claude@1e91dd84.five_hour")
        #expect(second.card == "claude@1e91dd84")
        #expect(first != second)

        // Saved the old way, it decodes as the first account's, and encodes back without an account.
        let old = try JSONDecoder().decode(LimitID.self, from: Data(#"{"provider":"claude","key":"five_hour"}"#.utf8))
        #expect(old == first)
        let encoded = try #require(String(data: try JSONEncoder().encode(first), encoding: .utf8))
        #expect(!encoded.contains("account"))
        let round = try JSONDecoder().decode(LimitID.self, from: try JSONEncoder().encode(second))
        #expect(round == second)
    }

    @Test func cardIdsSplitIntoProviderAndAccount() {
        let merged = LimitID.parts(ofCard: "claude@merged")
        #expect(merged.provider == "claude")
        #expect(merged.account == "merged")
        let first = LimitID.parts(ofCard: "codex")
        #expect(first.provider == "codex")
        #expect(first.account == nil)
        #expect(LimitID.card("ollama", account: "2") == "ollama@2")
        #expect(AIUsageService.mergedCard("codex") == "codex@merged")
    }

    @Test func taggingMovesEveryLimitAndBalanceToTheAccount() {
        let usage = PlanUsage(
            plan: "Plus",
            limits: [PlanLimit(id: LimitID("codex", "primary_window"), title: "5-hour", percent: 10)],
            balances: [PlanBalance(id: LimitID("codex", "credits"), amount: 5, unit: .count("credits"))],
            fetchedAt: now
        )
        #expect(usage.tagged(account: nil) == usage)
        let tagged = usage.tagged(account: "ab12cd34")
        let limitIDs = ["codex@ab12cd34.primary_window"]
        let balanceIDs = ["codex@ab12cd34.credits"]
        #expect(tagged.limits.map(\.id.description) == limitIDs)
        #expect(tagged.balances.map(\.id.description) == balanceIDs)
    }

    @Test func hidingIsPerAccount() {
        var layout = UsageLayout()
        layout.setShowsLimit(false, LimitID("claude", "five_hour"))
        #expect(!layout.isVisible(LimitID("claude", "five_hour")))
        #expect(layout.isVisible(LimitID("claude", "five_hour", account: "1e91dd84")))
        layout.setShowsCard(false, "claude@1e91dd84")
        #expect(!layout.isVisible(LimitID("claude", "seven_day", account: "1e91dd84")))
        #expect(layout.isVisible(LimitID("claude", "seven_day")))
    }

    // MARK: Merge math

    private func part(_ name: String, plan: String?, limits: [PlanLimit], balances: [PlanBalance] = [], history: [UsageHistoryRow] = [], at date: Date? = nil) -> AccountMerge.Part {
        AccountMerge.Part(name: name, usage: PlanUsage(plan: plan, limits: limits, balances: balances, history: history, fetchedAt: date ?? now))
    }

    @Test func percentLimitsAverageWhatsLeftAndTakeTheSoonestReset() throws {
        let soon = now.addingTimeInterval(Self.hour)
        let later = now.addingTimeInterval(3 * Self.hour)
        let window: TimeInterval = 5 * Self.hour
        let merged = try #require(AccountMerge.merge([
            part("Claude", plan: "Max 5×", limits: [PlanLimit(id: LimitID("claude", "five_hour"), title: "5-hour session", percent: 20, resetsAt: later, window: window)]),
            part("Claude 2", plan: "Max 5×", limits: [PlanLimit(id: LimitID("claude", "five_hour", account: "b"), title: "5-hour session", percent: 70, resetsAt: soon, window: window)]),
        ], provider: "claude"))
        let limit = try #require(merged.limits.first)
        // 80% and 30% left average to 55% left: 45% used.
        let used: Double = 45
        #expect(limit.used == used)
        #expect(limit.unit == .percent)
        #expect(limit.resetsAt == soon)
        #expect(limit.window == window)
        #expect(limit.id.description == "claude@merged.five_hour")
        #expect(merged.plan == "Max 5×")
        let shares = [LimitShare(name: "Claude", used: 20, cap: nil), LimitShare(name: "Claude 2", used: 70, cap: nil)]
        #expect(limit.shares == shares)
        #expect(limit.sharesText(.left) == "Claude: 80% left\nClaude 2: 30% left")
    }

    @Test func moneyAndCountsAddUpPerCurrency() throws {
        let merged = try #require(AccountMerge.merge([
            part("A", plan: nil, limits: [
                PlanLimit(id: LimitID("claude", "extra"), title: "Extra usage", unit: .dollars, used: 10, cap: 50, resetsAt: nil, window: nil),
                PlanLimit(id: LimitID("codex", "credit_limit"), title: "Credit limit", unit: .count("credits"), used: 100, cap: 500, resetsAt: nil, window: nil),
            ]),
            part("B", plan: nil, limits: [
                PlanLimit(id: LimitID("claude", "extra", account: "b"), title: "Extra usage", unit: .dollars, used: 5, cap: 20, resetsAt: nil, window: nil),
                PlanLimit(id: LimitID("codex", "credit_limit", account: "b"), title: "Credit limit", unit: .count("credits"), used: 30, cap: nil, resetsAt: nil, window: nil),
            ]),
            part("C", plan: nil, limits: [
                PlanLimit(id: LimitID("claude", "extra", account: "c"), title: "Extra usage", unit: .money("EUR"), used: 7, cap: 40, resetsAt: nil, window: nil),
            ]),
        ], provider: "claude"))
        let keys = ["extra", "credit_limit", "extra_eur"]
        #expect(merged.limits.map(\.id.key) == keys)
        let dollars = merged.limits[0]
        let dollarsUsed: Double = 15
        let dollarsCap: Double? = 70
        #expect(dollars.used == dollarsUsed)
        #expect(dollars.cap == dollarsCap)
        #expect(dollars.unit == .dollars)
        // One account names no cap, so the sum has none.
        let credits = merged.limits[1]
        let creditsUsed: Double = 130
        #expect(credits.used == creditsUsed)
        #expect(credits.cap == nil)
        let euros = merged.limits[2]
        let eurosUsed: Double = 7
        #expect(euros.used == eurosUsed)
        #expect(euros.unit == .money("EUR"))
    }

    @Test func balancesAndHistoryAddUp() throws {
        let merged = try #require(AccountMerge.merge([
            part("A", plan: "Plus", limits: [],
                 balances: [PlanBalance(id: LimitID("codex", "credits"), amount: 300, unit: .count("credits"))],
                 history: [UsageHistoryRow(period: .today, tokens: 1000, models: [ModelUsage(model: "m", turns: 3)])],
                 at: now),
            part("B", plan: "Pro", limits: [],
                 balances: [PlanBalance(id: LimitID("codex", "credits", account: "b"), amount: 80, unit: .count("credits"))],
                 history: [
                     UsageHistoryRow(period: .today, tokens: 500, models: [ModelUsage(model: "m", turns: 2), ModelUsage(model: "n", turns: 1)]),
                     UsageHistoryRow(period: .yesterday, tokens: 40),
                 ],
                 at: now.addingTimeInterval(-600)),
        ], provider: "codex"))
        let amount: Double = 380
        #expect(merged.balances.map(\.amount) == [amount])
        #expect(merged.balances.first?.id.description == "codex@merged.credits")
        let periods: [UsageHistoryRow.Period] = [.today, .yesterday]
        #expect(merged.history.map(\.period) == periods)
        let todayTokens: Int? = 1500
        #expect(merged.history(.today)?.tokens == todayTokens)
        let turns: [Int?] = [5, 1]
        #expect(merged.history(.today)?.models?.map(\.turns) == turns)
        #expect(merged.plan == AccountMerge.multiplePlans)
        // The oldest read, so the stale clock shows while any account is behind.
        #expect(merged.fetchedAt == now.addingTimeInterval(-600))
    }

    @Test func thePlanIsMultipleOnlyWhenPlansDiffer() {
        #expect(AccountMerge.plan(["Pro", "Pro"]) == "Pro")
        #expect(AccountMerge.plan(["Pro", nil]) == "Pro")
        #expect(AccountMerge.plan(["Pro", "Max 5×"]) == "Multiple")
        #expect(AccountMerge.plan([nil, nil]) == nil)
    }

    @Test func theMergedCardWaitsForAReadyAccount() {
        let usage = PlanUsage(plan: nil, limits: [PlanLimit(id: LimitID("claude", "five_hour"), title: "5-hour session", percent: 10)], fetchedAt: now)
        let loading = AccountMerge.state([("Claude", .loading), ("Claude 2", .unavailable("Signed out"))], provider: "claude")
        #expect(loading == .loading)
        let failing = AccountMerge.state([("Claude", .unavailable("Offline")), ("Claude 2", .unavailable("Signed out"))], provider: "claude")
        #expect(failing == .unavailable("Claude: Offline"))
        let ready = AccountMerge.state([("Claude", .ready(usage)), ("Claude 2", .unavailable("Signed out"))], provider: "claude")
        #expect(ready.value?.limits.map(\.id.description) == ["claude@merged.five_hour"])
    }

    // MARK: Notices

    @Test func eachAccountPopsOncePerWindowOnItsOwn() {
        let resets = now.addingTimeInterval(3 * Self.hour)
        func read(_ percent: Double, account: String?) -> PlanUsage {
            PlanUsage(plan: nil, limits: [
                PlanLimit(id: LimitID("claude", "five_hour", account: account), title: "5-hour session", percent: percent, resetsAt: resets, window: 5 * Self.hour),
            ], fetchedAt: now)
        }
        var settings = PlanNoticeSettings()
        settings.warning = true
        var memory = NoticeMemory()
        let first = PlanNotice.notices(from: read(60, account: nil), to: read(75, account: nil), settings: settings, memory: &memory, now: now)
        let second = PlanNotice.notices(from: read(60, account: "b"), to: read(75, account: "b"), settings: settings, memory: &memory, now: now)
        let expected = [PlanNotice.warning(limit: "5-hour session", left: 25)]
        #expect(first == expected)
        #expect(second == expected)
        let ids: Set<LimitID> = [LimitID("claude", "five_hour"), LimitID("claude", "five_hour", account: "b")]
        #expect(Set(memory.popped.map(\.limit)) == ids)
        // Each account's window remembers its own pop.
        let again = PlanNotice.notices(from: read(60, account: "b"), to: read(76, account: "b"), settings: settings, memory: &memory, now: now)
        #expect(again.isEmpty)
    }

    // MARK: Two Claude accounts on the page

    private func claudeReading(_ percent: Double, plan: String, account: String?) -> PlanUsage {
        PlanUsage(plan: plan, limits: [
            PlanLimit(id: LimitID("claude", "five_hour", account: account), title: "5-hour session", percent: percent,
                      resetsAt: now.addingTimeInterval(Self.hour), window: 5 * Self.hour),
        ], fetchedAt: now)
    }

    private func twoClaudeAccounts(_ storage: WidgetStorage) -> AIUsageService {
        storage.encode(claudeReading(20, plan: "Max 5×", account: nil), for: "claudeLimits")
        storage.encode(claudeReading(60, plan: "Pro", account: "1e91dd84"), for: "claudeLimits@1e91dd84")
        let service = AIUsageService(storage: storage, island: Island(), t3URL: URL(filePath: "/nonexistent"), providers: [])
        service.useClaudeAccounts([
            ClaudeAccount(account: nil, service: "Claude Code-credentials", name: "me@example.com"),
            ClaudeAccount(account: "1e91dd84", service: "Claude Code-credentials-1e91dd84", name: "work@example.com"),
        ])
        return service
    }

    @Test func twoClaudeAccountsShowAsTwoCards() throws {
        let service = twoClaudeAccounts(try storage())
        let cards = ["t3", "claude", "claude@1e91dd84", "anthropic", "openrouter"]
        #expect(service.shownCards == cards)
        #expect(service.name(of: "claude") == "Claude")
        #expect(service.name(of: "claude@1e91dd84") == "Claude 2")
        #expect(service.accountName(of: "claude") == "me@example.com")
        #expect(service.accountName(of: "claude@1e91dd84") == "work@example.com")
        let second = ["claude@1e91dd84.five_hour"]
        #expect(service.shownLimits(of: "claude@1e91dd84").map(\.id.description) == second)
        #expect(service.reading(of: "claude")?.limits.first?.id.description == "claude.five_hour")
        // Each account appears in the priority groups under its own name.
        let names = Set(service.priority(now: now).allClear.map(\.cardName))
        #expect(names == ["Claude", "Claude 2"])
    }

    @Test func mergeTurnsThemIntoOneCardInTheFirstPlace() throws {
        let storage = try storage()
        let service = twoClaudeAccounts(storage)
        service.moveCard("openrouter", by: -1)
        service.setMerged(true, provider: "claude")
        let cards = ["t3", "claude@merged", "openrouter", "anthropic"]
        #expect(service.shownCards == cards)
        #expect(service.name(of: "claude@merged") == "Claude")
        #expect(service.accountName(of: "claude@merged") == "2 accounts")
        let usage = try #require(service.reading(of: "claude@merged"))
        #expect(usage.plan == "Multiple")
        let used: Double = 40
        #expect(usage.limits.map(\.used) == [used])
        #expect(usage.limits.first?.id.description == "claude@merged.five_hour")

        // Merge is saved, and off brings the two cards back.
        let relaunched = twoClaudeAccounts(storage)
        #expect(relaunched.isMerging("claude"))
        relaunched.setMerged(false, provider: "claude")
        #expect(relaunched.shownCards.contains("claude@1e91dd84"))
        #expect(!relaunched.shownCards.contains("claude@merged"))
    }

    @Test func oneAccountNeverMerges() throws {
        let service = AIUsageService(storage: try storage(), island: Island(), t3URL: URL(filePath: "/nonexistent"), providers: [])
        service.setMerged(true, provider: "claude")
        #expect(!service.isMerging("claude"))
        #expect(service.shownCards.contains("claude"))
        #expect(service.accountName(of: "claude") == nil)
    }

    // MARK: Codex home folders

    @Test func codexReadsAnotherHomeFolder() throws {
        let home = URL(filePath: "/Users/me/.codex-work", directoryHint: .isDirectory)
        let plan = try #require(CodexPlan().atHome(home) as? CodexPlan)
        #expect(plan.authURL.path == "/Users/me/.codex-work/auth.json")
        #expect(plan.signIn == .command("CODEX_HOME='/Users/me/.codex-work' codex login"))
        #expect(CodexPlan().signIn == .command("codex login"))
        #expect(CodexPlan().readsHomes)
        #expect(!ZaiPlan().readsHomes)
    }

    @Test func aFolderHashOfOnlyDigitsIsNotATypedKeyNumber() throws {
        let service = AIUsageService(storage: try storage(), island: Island(), t3URL: URL(filePath: "/nonexistent"), providers: [])
        #expect(service.defaultName(of: "home@81950861") == "home 1")
        #expect(service.defaultName(of: "home@2") == "home 2")
    }

    @Test func codexNamesTheAccountFromItsIDToken() {
        // {"email":"work@example.com"}, base64url without padding.
        let auth = #"{"tokens":{"access_token":"t","id_token":"e30.eyJlbWFpbCI6IndvcmtAZXhhbXBsZS5jb20ifQ.sig"}}"#
        #expect(CodexPlan.email(from: Data(auth.utf8)) == "work@example.com")
        #expect(CodexPlan.email(from: Data(#"{"tokens":{"access_token":"t"}}"#.utf8)) == nil)
    }

    private func folder(email: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "gili-home-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data(email.utf8).write(to: url.appending(path: "auth.json"))
        return url
    }

    @Test func anAddedFolderGetsItsOwnCardBackoffAndMerge() async throws {
        let first = try folder(email: "me@example.com")
        let work = try folder(email: "work@example.com")
        let plan = HomePlan(home: first)
        let service = AIUsageService(storage: try storage(), island: Island(), t3URL: URL(filePath: "/nonexistent"), providers: [plan])
        let card = "home@\(AccountHash.folder(work))"
        service.addHome(work, provider: "home")
        // The same folder twice, or the first account's folder, isn't added again.
        service.addHome(work, provider: "home")
        service.addHome(first, provider: "home")
        let ids = ["home", card]
        #expect(service.setUpPlans.map(\.id) == ids)
        #expect(service.accountName(of: card) == "work@example.com")
        #expect(service.name(of: card) == "Home 2")
        #expect(service.signIn(of: card) == .command("home login \(work.standardizedFileURL.path)"))

        plan.failing = [work.standardizedFileURL.path]
        await service.refreshPlans(now: now, skippingBackoff: true)
        #expect(service.reading(of: "home")?.limits.map(\.id.description) == ["home.window"])
        #expect(service.problems[card] == .failed)
        #expect(service.problems["home"] == nil)
        #expect(service.backoff.mayRead("plan.home", now: now.addingTimeInterval(60)))
        #expect(!service.backoff.mayRead("plan.\(card)", now: now.addingTimeInterval(60)))

        plan.failing = []
        await service.refreshPlans(now: now.addingTimeInterval(6 * 60))
        let workIDs = ["\(card).window"]
        #expect(service.reading(of: card)?.limits.map(\.id.description) == workIDs)

        service.setMerged(true, provider: "home")
        #expect(service.shownCards.contains("home@merged"))
        #expect(!service.shownCards.contains(card))
        #expect(service.shownPlans.count == 2)
        let mergedIDs = ["home@merged.window"]
        #expect(service.reading(of: "home@merged")?.limits.map(\.id.description) == mergedIDs)

        service.removeHome(work.standardizedFileURL.path, provider: "home")
        let left = ["home"]
        #expect(service.setUpPlans.map(\.id) == left)
        #expect(service.plans[card] == nil)
    }

    // MARK: Typed-key accounts

    @Test func anotherKeyGetsItsOwnCardAndKeychainAccount() async throws {
        let keys = AccountKeys([KeyPlan.field.account: "first"])
        let plan = KeyPlan()
        let service = AIUsageService(storage: try storage(), island: Island(), t3URL: URL(filePath: "/nonexistent"), providers: [plan], keyStore: keys)
        let account = service.addKeyAccount(provider: "keyed")
        #expect(account == "2")
        await service.findTypedKeys()
        // No key saved yet for the second account: no card.
        #expect(service.setUpPlans.map(\.id) == ["keyed"])

        keys.set("second", for: PlanAccount.keychainAccount(KeyPlan.field, account: account))
        #expect(PlanAccount.keychainAccount(KeyPlan.field, account: account) == "keyed.key@2")
        await service.findTypedKeys()
        let ids = ["keyed", "keyed@2"]
        #expect(service.setUpPlans.map(\.id) == ids)
        #expect(service.name(of: "keyed@2") == "Keyed 2")
        #expect(!service.canMerge("keyed"))

        await service.refreshPlans(now: now)
        let used: [Double] = [5, 6]
        #expect([service.reading(of: "keyed"), service.reading(of: "keyed@2")].compactMap { $0?.limits.first?.used } == used)
        #expect(service.reading(of: "keyed@2")?.limits.first?.id.description == "keyed@2.quota")

        service.removeKeyAccount(provider: "keyed", account: account)
        #expect(await keys.value("keyed.key@2") == nil)
        #expect(service.keyAccounts["keyed"] == nil)
    }
}

/// A tool that reads a home folder, like Codex. Its `auth.json` holds the account's email.
/// Each folder's copy shares the set of folders that fail.
private nonisolated final class HomePlan: SignInPlanProvider, Sendable {
    let id = "home"
    let title = "Home"
    let home: URL
    private let failingHomes: Mutex<Set<String>>
    private let first: HomePlan?

    init(home: URL) {
        self.home = home
        failingHomes = Mutex([])
        first = nil
    }

    private init(home: URL, first: HomePlan) {
        self.home = home
        failingHomes = Mutex([])
        self.first = first
    }

    var failing: Set<String> {
        get { first?.failing ?? failingHomes.withLock { $0 } }
        set { failingHomes.withLock { $0 = newValue } }
    }

    var signIn: SignIn { .command("home login \(home.path)") }
    var homeFolder: URL? { home }

    func isSetUp() -> Bool { FileManager.default.fileExists(atPath: home.appending(path: "auth.json").path) }

    func atHome(_ folder: URL) -> (any PlanProvider)? { HomePlan(home: folder, first: first ?? self) }

    func accountName() -> String? {
        try? String(contentsOf: home.appending(path: "auth.json"), encoding: .utf8)
    }

    func fetch() async throws(PlanFailure) -> PlanUsage {
        if failing.contains(home.path) { throw .failed("The service answered 500") }
        return PlanUsage(plan: "Plus", limits: [PlanLimit(id: LimitID("home", "window"), title: "5-hour", percent: 10)], fetchedAt: .now)
    }
}

/// A typed-key tool whose limit's amount tells which key read it.
private nonisolated struct KeyPlan: PlanProvider {
    static let field = PlanKeyField(account: "keyed.key", title: "Keyed key", help: "")

    let id = "keyed"
    let title = "Keyed"
    let setup = PlanSetup.typedKey([KeyPlan.field])

    func fetch(keys: PlanKeys) async throws(PlanFailure) -> PlanUsage {
        let used: Double = keys.value(Self.field) == "first" ? 5 : 6
        return PlanUsage(plan: nil, limits: [
            PlanLimit(id: LimitID("keyed", "quota"), title: "Quota", unit: .count("requests"), used: used, cap: 100, resetsAt: nil, window: nil),
        ], fetchedAt: .now)
    }
}

/// Typed keys in memory, for tests.
private nonisolated final class AccountKeys: PlanKeyStore {
    private let values: Mutex<[String: String]>

    init(_ values: [String: String] = [:]) {
        self.values = Mutex(values)
    }

    func value(_ account: String) async -> String? {
        values.withLock { $0[account] }
    }

    func set(_ value: String, for account: String) {
        values.withLock { $0[account] = value.isEmpty ? nil : value }
    }
}
