import Foundation
import Synchronization
import Testing
@testable import Gili

/// The typed-key cards (#160), from saved answers with made-up numbers. The fixtures follow
/// each provider's documented shape where there is one (Vercel, GitHub, MiniMax), else the
/// shape OpenUsage reads. None was checked against a real key.
struct TypedKeyPlansTests {
    /// 20 December 2026, 12:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_797_768_000)
    /// 20 December 2026, 15:00 UTC.
    private let threePM = Date(timeIntervalSince1970: 1_797_778_800)
    /// 24 December 2026, 00:00 UTC.
    private let christmasEve = Date(timeIntervalSince1970: 1_798_070_400)
    /// 1 January 2027, 00:00 UTC.
    private let newYear = Date(timeIntervalSince1970: 1_798_761_600)
    private let fiveHours: TimeInterval = 5 * 3600
    private let week: TimeInterval = 7 * 86_400
    private let december: TimeInterval = 31 * 86_400

    private func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle(for: TypedKeyFixtureToken.self).url(forResource: name, withExtension: "json"))
        return try Data(contentsOf: url)
    }

    private func json(_ text: String) -> Data { Data(text.utf8) }

    // MARK: Ollama

    @Test func ollamaReadsItsWindowsMonthlyAllowanceAndCredits() throws {
        let usage = try OllamaPlan.parse(try fixture("ollama-balance"), now: now)
        let expected = [
            PlanLimit(id: LimitID("ollama", "session"), title: "Session", percent: 27.5, resetsAt: threePM, window: fiveHours),
            PlanLimit(id: LimitID("ollama", "weekly"), title: "Weekly", percent: 60, resetsAt: christmasEve, window: week),
            PlanLimit(id: LimitID("ollama", "monthly"), title: "Monthly", unit: .dollars, used: 7.5, cap: 20, resetsAt: newYear, window: december),
        ]
        let balances = [PlanBalance(id: LimitID("ollama", "credits"), amount: 3.25, unit: .dollars)]
        #expect(usage.limits == expected)
        #expect(usage.balances == balances)
    }

    @Test func ollamaHistoryAddsUpUTCDays() throws {
        let rows = try OllamaPlan.parseHistory(try fixture("ollama-usage"), now: now)
        let periods: [UsageHistoryRow.Period] = [.today, .yesterday, .last30Days]
        #expect(rows.map(\.period) == periods)
        let today = try #require(rows.first)
        let todayTokens: Int? = 15_000
        let todayModels = 2
        #expect(today.tokens == todayTokens)
        #expect(today.models?.count == todayModels)
        #expect(abs((today.cost ?? 0) - 0.42) < 0.0001)
        let month = try #require(rows.last)
        let monthTokens: Int? = 75_000
        #expect(month.tokens == monthTokens)
        #expect(abs((month.cost ?? 0) - 2.02) < 0.0001)
    }

    @Test func ollamaPlanTakesEitherSpelling() {
        let pro: String? = "Pro"
        let max: String? = "Max"
        #expect(OllamaPlan.plan(json(#"{"Plan":"pro","Email":"a@example.com"}"#)) == pro)
        #expect(OllamaPlan.plan(json(#"{"plan":"max"}"#)) == max)
        #expect(OllamaPlan.plan(json(#"{"Email":"a@example.com"}"#)) == nil)
    }

    // MARK: Vercel

    @Test func vercelReadsTheTokenPassWindowCreditAndBalance() throws {
        let usage = try VercelPlan.parse(try fixture("vercel-credits"), now: now)
        let expected = [
            PlanLimit(id: LimitID("vercel", "window"), title: "5-hour", unit: .dollars, used: 0.25, cap: 1, resetsAt: threePM, window: fiveHours),
            PlanLimit(id: LimitID("vercel", "token_pass"), title: "Token Pass", unit: .dollars, used: 1.25, cap: 5, resetsAt: newYear, window: nil),
        ]
        let balances = [PlanBalance(id: LimitID("vercel", "credits"), amount: 95.5, unit: .dollars, title: "Credits")]
        let plan: String? = "Token Pass"
        #expect(usage.limits == expected)
        #expect(usage.balances == balances)
        #expect(usage.plan == plan)
    }

    @Test func vercelWithoutAGrantShowsThePassAsABalance() throws {
        // The documented sample: no `granted`, and Token Pass Plus has no window.
        let data = json(#"{"balance":"95.50","token_pass":{"remaining":"12.34","resets_at":"2027-01-01T00:00:00.000Z","window":null},"total_used":"4.50"}"#)
        let usage = try VercelPlan.parse(data, now: now)
        let balances = [
            PlanBalance(id: LimitID("vercel", "token_pass"), amount: 12.34, unit: .dollars, title: "Token Pass"),
            PlanBalance(id: LimitID("vercel", "credits"), amount: 95.5, unit: .dollars, title: "Credits"),
        ]
        let plan: String? = "Token Pass Plus"
        #expect(usage.limits.isEmpty)
        #expect(usage.balances == balances)
        #expect(usage.plan == plan)
    }

    @Test func vercelWithoutATokenPassShowsOnlyTheBalance() throws {
        let usage = try VercelPlan.parse(json(#"{"balance":"3","token_pass":null,"total_used":"1"}"#), now: now)
        #expect(usage.plan == nil)
        #expect(usage.limits.isEmpty)
        #expect(usage.balances.map(\.id.key) == ["credits"])
    }

    // MARK: Capy

    @Test func capyReadsCreditsReviewsAndMinutes() throws {
        let usage = try CapyPlan.parse(try fixture("capy-balance"), now: now)
        let expected = [
            PlanLimit(id: LimitID("capy", "credits"), title: "Credits", unit: .dollars, used: 18.5, cap: 50, resetsAt: newYear, window: nil),
            PlanLimit(id: LimitID("capy", "reviews"), title: "Reviews", unit: .count("reviews"), used: 36, cap: 100, resetsAt: newYear, window: nil),
            PlanLimit(id: LimitID("capy", "minutes"), title: "Minutes", unit: .count("minutes"), used: 180, cap: 600, resetsAt: christmasEve, window: nil),
        ]
        #expect(usage.limits == expected)
        #expect(usage.balances.isEmpty)
    }

    @Test func capyUnlimitedHasNoCreditsRow() throws {
        let usage = try CapyPlan.parse(json(#"{"unlimited":true,"included":[]}"#), now: now)
        let plan: String? = "Unlimited"
        #expect(usage.plan == plan)
        #expect(usage.limits.isEmpty)
    }

    // MARK: Fireworks Nexus

    @Test func nexusReadsTheSessionAndMonthlyWindows() throws {
        let usage = try NexusPlan.parse(try fixture("nexus-usage"), now: now)
        let expected = [
            PlanLimit(id: LimitID("nexus", "session"), title: "5-hour", percent: 2.4, resetsAt: threePM, window: fiveHours),
            PlanLimit(id: LimitID("nexus", "monthly"), title: "Monthly", percent: 48.87, resetsAt: newYear, window: december),
        ]
        #expect(usage.limits == expected)
    }

    @Test func nexusPlanIsTheActiveLevelOrTier() {
        let max: String? = "Max"
        let team: String? = "Team"
        let plans: [String: Any] = ["nexusPlans": [["state": "EXPIRED", "tier": "PRO"], ["state": "ACTIVE", "tier": "PRO", "level": "MAX"]]]
        #expect(NexusPlan.plan(plans) == max)
        #expect(NexusPlan.plan(["nexusPlans": [["state": "CANCELING", "tier": "TEAMS", "level": "STANDARD"]]]) == team)
        #expect(NexusPlan.plan(["nexusPlans": [["state": "EXPIRED", "tier": "PRO"]]]) == nil)
    }

    @Test func nexusFindsTheKeysUserOncePerHour() async throws {
        let fake = FakeHTTP()
        fake.answer("verifyApiKey", json("{}"), headers: ["x-fireworks-account-id": "acme", "x-fireworks-developer-email": "dev+nexus@example.com"])
        fake.answer("/accounts/acme/users", json(#"{"users":[{"name":"accounts/acme/users/u1"}]}"#))
        fake.answer("/accounts/acme/users/u1/nexusPlanUsage", try fixture("nexus-usage"))
        let plan = NexusPlan(send: fake.send)
        let keys: PlanKeys = [NexusPlan.key.account: "k"]
        _ = try await plan.fetch(keys: keys)
        let usage = try await plan.fetch(keys: keys)
        #expect(usage.limits.count == 2)
        #expect(fake.count("verifyApiKey") == 1)
        // The + of the address is encoded, so it doesn't read as a space.
        let query = fake.asked.first { $0.path.hasSuffix("/users") }?.query ?? ""
        #expect(query.contains("dev%2Bnexus%40example.com"))
    }

    // MARK: Copilot organization

    @Test func copilotOrgAddsUpCopilotCreditsSpendAndTokens() throws {
        let usage = try CopilotOrgPlan.parse(try fixture("copilot-org-usage"), now: now)
        let expected = [PlanLimit(id: LimitID("copilot-org", "credits"), title: "AI credits", unit: .count("credits"),
                                  used: 1500, cap: nil, resetsAt: newYear, window: december)]
        #expect(usage.limits == expected)
        let month = try #require(usage.history(.thisMonth))
        let cost: Double? = 10
        let tokens: Int? = 1_200_000
        let models = ["claude-sonnet-5", "gpt-6"]
        #expect(month.cost == cost)
        #expect(month.tokens == tokens)
        #expect(month.models?.map(\.model).sorted() == models)
    }

    @Test func copilotOrgNamesAnOrganizationItCantRead() async throws {
        let fake = FakeHTTP(fallback: 404)
        let keys: PlanKeys = [CopilotOrgPlan.token.account: "t", CopilotOrgPlan.organization.account: "nope"]
        await #expect(throws: PlanFailure.failed("GitHub has no organization \u{201C}nope\u{201D} this token can read.")) {
            try await CopilotOrgPlan(send: fake.send).fetch(keys: keys)
        }
        let path = "/organizations/nope/settings/billing/ai_credit/usage"
        #expect(fake.asked.first?.path == path)
    }

    // MARK: Z.ai

    @Test func zaiReadsItsWindowsAndWebSearches() throws {
        let usage = try ZaiPlan.parse(try fixture("zai-quota"), now: now)
        let expected = [
            PlanLimit(id: LimitID("zai", "tokens_18000"), title: "5-hour", percent: 44, resetsAt: Date(timeIntervalSince1970: 1_797_773_400), window: fiveHours),
            PlanLimit(id: LimitID("zai", "tokens_604800"), title: "Weekly", percent: 63, resetsAt: christmasEve, window: week),
            PlanLimit(id: LimitID("zai", "web_searches"), title: "Web searches", unit: .count("searches"), used: 120, cap: 1000, resetsAt: newYear, window: nil),
        ]
        #expect(usage.limits == expected)
    }

    @Test func zaiCountsOnlyAvailableUnexpiredResets() throws {
        let resets = ZaiPlan.bankedResets(try fixture("zai-resets"), now: now)
        let expected = PlanBalance(id: LimitID("zai", "banked_resets"), amount: 2, unit: .count("banked resets"))
        #expect(resets == expected)
        #expect(ZaiPlan.bankedResets(json(#"{"success":true,"data":{"fiveHourResets":[],"weekResets":[]}}"#), now: now) == nil)
    }

    @Test func zaiShowsResetsButNeverSpendsOne() async throws {
        let fake = FakeHTTP()
        fake.answer("/quota/limit", try fixture("zai-quota"))
        fake.answer("/customer-package-reset/list", try fixture("zai-resets"))
        let usage = try await ZaiPlan(send: fake.send).fetch(keys: [ZaiPlan.key.account: "k"])
        #expect(usage.balances.map(\.id.key) == ["banked_resets"])
        #expect(!fake.asked.contains { $0.path.hasSuffix("/use") })
        #expect(fake.asked.allSatisfy { $0.method == "GET" })

        // A failed reset list leaves the count out and keeps the card.
        let broken = FakeHTTP()
        broken.answer("/quota/limit", try fixture("zai-quota"))
        let kept = try await ZaiPlan(send: broken.send).fetch(keys: [ZaiPlan.key.account: "k"])
        #expect(kept.limits.count == 3)
        #expect(kept.balances.isEmpty)
    }

    @Test func zaiNamesThePlanAndItsErrors() {
        let plan: String? = "GLM Coding Pro"
        #expect(ZaiPlan.plan(json(#"{"data":[{"productName":"GLM Coding Pro "}]}"#)) == plan)
        #expect(throws: PlanFailure.keyRefused(PlanHTTP.keyRefused)) {
            try ZaiPlan.parse(json(#"{"success":false,"code":401,"msg":"token expired"}"#))
        }
        #expect(throws: PlanFailure.failed("No active GLM Coding Plan on this key.")) {
            try ZaiPlan.parse(json(#"{"success":false,"code":500,"msg":"No active coding plan"}"#))
        }
    }

    // MARK: MiniMax

    @Test func miniMaxReadsItsFiveHourAndWeeklyWindows() throws {
        let usage = try MiniMaxPlan.parse(try fixture("minimax-remains"), now: now)
        let expected = [
            PlanLimit(id: LimitID("minimax", "five_hour"), title: "5-hour", percent: 8, resetsAt: threePM, window: fiveHours),
            PlanLimit(id: LimitID("minimax", "weekly"), title: "Weekly", percent: 19, resetsAt: Date(timeIntervalSince1970: 1_798_275_600), window: week),
        ]
        #expect(usage.limits == expected)
    }

    @Test func miniMaxRefusedKeyAndNoLimitWindow() {
        #expect(throws: PlanFailure.keyRefused(PlanHTTP.keyRefused)) {
            try MiniMaxPlan.parse(json(#"{"model_remains":[],"base_resp":{"status_code":1016,"status_msg":"invalid api key"}}"#))
        }
        let scale = json(#"{"model_remains":[{"model_name":"general","current_interval_status":3,"current_interval_used_percent":"0","current_weekly_status":1,"current_weekly_used_percent":"50","weekly_end_time":1798275600000}],"base_resp":{"status_code":0}}"#)
        #expect((try? MiniMaxPlan.parse(scale).limits.map(\.id.key)) == ["weekly"])
    }

    // MARK: Every typed-key card

    @Test func everyProviderSaysARefusedKeyIsRefused() async {
        let fake = FakeHTTP(fallback: 401)
        for provider in PlanProviders.typedKey(send: fake.send) {
            let keys = Dictionary(uniqueKeysWithValues: provider.keyFields.map { ($0.account, "k") })
            await #expect(throws: PlanFailure.keyRefused(PlanHTTP.keyRefused), "\(provider.id)") {
                try await provider.fetch(keys: keys)
            }
        }
    }

    @Test func typedKeysAreListedOnceAfterTheSignInTools() {
        let ids = PlanProviders.all.map(\.id)
        let expected = ["codex", "antigravity", "ollama", "vercel", "capy", "nexus", "copilot-org", "zai", "minimax"]
        #expect(ids == expected)
        let accounts = PlanProviders.all.flatMap(\.keyFields).map(\.account)
        #expect(Set(accounts).count == accounts.count)
    }

    // MARK: Service

    private func service(_ fake: FakeHTTP, keys: MemoryKeys) throws -> AIUsageService {
        let defaults = try #require(UserDefaults(suiteName: "gili-typed-keys-\(UUID().uuidString)"))
        return AIUsageService(
            storage: WidgetStorage(widgetID: "aiusage", defaults: defaults),
            island: Island(),
            t3URL: URL(filePath: "/nonexistent"),
            providers: PlanProviders.typedKey(send: fake.send),
            keyStore: keys
        )
    }

    private func allKeys() -> MemoryKeys {
        MemoryKeys(Dictionary(uniqueKeysWithValues: PlanProviders.typedKey().flatMap(\.keyFields).map { ($0.account, "k") }))
    }

    @Test func noKeyMeansNoCardAndNothingToFix() async throws {
        let fake = FakeHTTP(fallback: 401)
        let service = try service(fake, keys: MemoryKeys([CopilotOrgPlan.token.account: "only the token"]))
        await service.findTypedKeys()
        await service.refreshPlans(now: now)
        #expect(service.setUpPlans.isEmpty)
        #expect(fake.asked.isEmpty)
        #expect(service.problems.isEmpty)
        #expect(!service.priority(now: now).groups.contains(.needsAttention))
        #expect(!service.shownCards.contains("copilot-org"))
    }

    @Test func aRefusedKeyNeedsAttentionWithTypeKey() async throws {
        let fake = FakeHTTP(fallback: 403)
        let service = try service(fake, keys: allKeys())
        await service.findTypedKeys()
        await service.refreshPlans(now: now)
        let ids = PlanProviders.typedKey().map(\.id)
        #expect(service.setUpPlans.map(\.id) == ids)
        let board = service.priority(now: now)
        for id in ids {
            let expected = PriorityBoard.Attention(card: id, cardName: service.name(of: id), problem: .keyRefused, fix: .typeKey, message: PlanHTTP.keyRefused)
            #expect(board.needsAttention.contains(expected), "\(id)")
            #expect(service.signIn(of: id) == nil)
        }
        #expect(service.needsSignIn.isEmpty)
    }

    @Test func aGoodKeyReadsThePlanAndHistoryAtMostHourly() async throws {
        let fake = FakeHTTP(fallback: 401)
        fake.answer("/api/balance", try fixture("ollama-balance"))
        fake.answer("/api/usage", try fixture("ollama-usage"))
        fake.answer("/api/me", json(#"{"Plan":"pro"}"#))
        let service = try service(fake, keys: MemoryKeys([OllamaPlan.key.account: "k"]))
        await service.findTypedKeys()
        await service.refreshPlans(now: now)
        let first = try #require(service.plans["ollama"]?.value)
        let pro: String? = "Pro"
        #expect(first.plan == pro)
        #expect(first.history.count == 3)
        #expect(service.problems["ollama"] == nil)
        #expect(fake.asked.first { $0.path == "/api/me" }?.method == "POST")

        // Within the hour, only the balance is read again; the plan and history stay.
        await service.refreshPlans(now: now.addingTimeInterval(30 * 60), skippingBackoff: true)
        #expect(fake.count("/api/balance") == 2)
        #expect(fake.count("/api/me") == 1)
        #expect(service.plans["ollama"]?.value?.plan == pro)
        #expect(service.plans["ollama"]?.value?.history == first.history)

        // An hour on, failed second reads keep the last ones and leave the card alone.
        fake.answer("/api/me", json("{}"), status: 500)
        fake.answer("/api/usage", json("{}"), status: 500)
        await service.refreshPlans(now: now.addingTimeInterval(61 * 60), skippingBackoff: true)
        #expect(fake.count("/api/me") == 2)
        #expect(service.plans["ollama"]?.value?.plan == pro)
        #expect(service.plans["ollama"]?.value?.history == first.history)
        #expect(service.problems["ollama"] == nil)
    }

    @Test func removingAKeyRemovesTheCard() async throws {
        let fake = FakeHTTP()
        fake.answer("/token_plan/remains_percent", try fixture("minimax-remains"))
        let keys = MemoryKeys([MiniMaxPlan.key.account: "k"])
        let service = try service(fake, keys: keys)
        await service.findTypedKeys()
        await service.refreshPlans(now: now)
        #expect(service.plans["minimax"]?.value?.limits.count == 2)
        #expect(service.shownCards.contains("minimax"))

        service.setKey("", field: MiniMaxPlan.key, provider: "minimax")
        #expect(service.plans["minimax"] == nil)
        await service.findTypedKeys()
        #expect(!service.shownCards.contains("minimax"))
    }
}

/// Typed keys in memory, for tests.
private nonisolated final class MemoryKeys: PlanKeyStore {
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

/// Answers requests by the end of their path, and keeps what was asked.
private nonisolated final class FakeHTTP: Sendable {
    struct Asked: Sendable {
        var path: String
        var query: String?
        var method: String
    }

    private struct Answer {
        var data: Data
        var status: Int
        var headers: [String: String]
    }

    private struct State {
        var answers: [(suffix: String, answer: Answer)] = []
        var asked: [Asked] = []
    }

    private let state = Mutex(State())
    private let fallback: Int

    /// `fallback` is the status for a path with no answer.
    init(fallback: Int = 404) {
        self.fallback = fallback
    }

    func answer(_ suffix: String, _ data: Data, status: Int = 200, headers: [String: String] = [:]) {
        state.withLock { state in
            state.answers.removeAll { $0.suffix == suffix }
            state.answers.append((suffix, Answer(data: data, status: status, headers: headers)))
        }
    }

    var asked: [Asked] { state.withLock { $0.asked } }

    func count(_ suffix: String) -> Int { asked.filter { $0.path.hasSuffix(suffix) }.count }

    var send: PlanHTTP.Send {
        { [self] request in
            let url = request.url!
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let answer = state.withLock { state in
                state.asked.append(Asked(path: url.path, query: components?.percentEncodedQuery, method: request.httpMethod ?? "GET"))
                return state.answers.first { url.path.hasSuffix($0.suffix) }?.answer
            }
            let found = answer ?? Answer(data: Data("{}".utf8), status: fallback, headers: [:])
            let response = HTTPURLResponse(url: url, statusCode: found.status, httpVersion: nil, headerFields: found.headers)!
            return (found.data, response)
        }
    }
}

private final class TypedKeyFixtureToken {}
