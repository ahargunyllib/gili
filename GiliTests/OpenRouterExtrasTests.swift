import Foundation
import Synchronization
import Testing
@testable import Gili

/// OpenRouter's spend history, key limit, budget and free requests (#159), from saved answers
/// with made-up numbers. The fixtures follow the shapes in OpenRouter's API reference.
struct OpenRouterExtrasTests {
    /// 31 December 2026, 07:00 UTC, a Thursday.
    private let now = Date(timeIntervalSince1970: 1_798_700_400)
    /// 1 January 2027, 00:00 UTC.
    private let newYear = Date(timeIntervalSince1970: 1_798_761_600)
    /// Monday 4 January 2027, 00:00 UTC.
    private let nextMonday = Date(timeIntervalSince1970: 1_799_020_800)

    private func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle(for: OpenRouterFixtureToken.self).url(forResource: name, withExtension: "json"))
        return try Data(contentsOf: url)
    }

    private func json(_ text: String) -> Data { Data(text.utf8) }

    // MARK: /key

    @Test func aStandardKeyHasItsLimitFreeRequestsAndOwnSpend() throws {
        let key = try #require(OpenRouterKey.parse(try fixture("openrouter-key-standard"), now: now))
        #expect(!key.isManagement)
        // The effective budget is the key's own limit, so it isn't shown twice.
        let ids = ["openrouter.key_limit", "openrouter.free_requests"]
        #expect(key.limits.map(\.id.description) == ids)
        let periods: [UsageHistoryRow.Period] = [.today, .thisWeek, .thisMonth]
        let costs: [Double?] = [1.25, 93.5, 210.75]
        #expect(key.spend.map(\.period) == periods)
        #expect(key.spend.map(\.cost) == costs)
        #expect(key.spend.allSatisfy { $0.models == nil && $0.tokens == nil })
    }

    @Test func theKeyLimitIsMoneyWithItsWeeklyReset() throws {
        let key = try #require(OpenRouterKey.parse(try fixture("openrouter-key-standard"), now: now))
        let limit = try #require(key.limits.first)
        let used = 93.5
        let cap: Double? = 500
        let window: TimeInterval? = 7 * 86_400
        #expect(limit.title == "Key limit")
        #expect(limit.unit == .dollars)
        #expect(limit.used == used)
        #expect(limit.cap == cap)
        #expect(limit.resetsAt == nextMonday)
        #expect(limit.window == window)
        #expect(limit.amountText(.left) == "$406.50 of $500.00 left")
    }

    @Test func freeRequestsAreACountThatResetsAtUTCMidnight() throws {
        let key = try #require(OpenRouterKey.parse(try fixture("openrouter-key-standard"), now: now))
        let free = try #require(key.limits.last)
        let used = 12.0
        let cap: Double? = 50
        let window: TimeInterval? = 86_400
        #expect(free.id == OpenRouterKey.freeRequestsID)
        #expect(free.unit == .count("requests"))
        #expect(free.used == used)
        #expect(free.cap == cap)
        #expect(free.resetsAt == newYear)
        #expect(free.window == window)
        #expect(free.amountText(.left) == "38 of 50 requests left")
    }

    @Test func freeRequestsResetAtTheNextUTCMidnightWhateverTheHour() throws {
        let body = #"{"data":{"free_model_daily_requests":{"used":50,"limit":50}}}"#
        let lastMinute = Date(timeIntervalSince1970: 1_798_761_540) // 23:59 UTC on 31 December
        let justAfter = Date(timeIntervalSince1970: 1_798_761_601) // 00:00:01 UTC on 1 January
        let nextDay = Date(timeIntervalSince1970: 1_798_848_000) // 00:00 UTC on 2 January
        let before = try #require(OpenRouterKey.parse(json(body), now: lastMinute)?.limits.first)
        let after = try #require(OpenRouterKey.parse(json(body), now: justAfter)?.limits.first)
        #expect(before.resetsAt == newYear)
        #expect(after.resetsAt == nextDay)
    }

    @Test func freeRequestsCanComeFromWhatsLeft() throws {
        let body = #"{"data":{"free_model_daily_requests":{"limit":50,"remaining":45}}}"#
        let free = try #require(OpenRouterKey.parse(json(body), now: now)?.limits.first)
        let used = 5.0
        #expect(free.used == used)
    }

    @Test func aManagementKeyHasTheBudgetAndNoOwnSpend() throws {
        let key = try #require(OpenRouterKey.parse(try fixture("openrouter-key-management"), now: now))
        #expect(key.isManagement)
        #expect(key.spend.isEmpty)
        let ids = ["openrouter.budget", "openrouter.free_requests"]
        #expect(key.limits.map(\.id.description) == ids)
        let budget = try #require(key.limits.first)
        let used = 40.0
        let cap: Double? = 100
        let december: TimeInterval? = 31 * 86_400
        #expect(budget.title == "Budget")
        #expect(budget.unit == .dollars)
        #expect(budget.used == used)
        #expect(budget.cap == cap)
        #expect(budget.resetsAt == newYear)
        #expect(budget.window == december)
    }

    @Test func theOlderManagementKeyNameCountsToo() throws {
        let key = try #require(OpenRouterKey.parse(json(#"{"data":{"is_provisioning_key":true,"usage_daily":0}}"#), now: now))
        #expect(key.isManagement)
        #expect(key.spend.isEmpty)
    }

    @Test func aBudgetWithoutAResetTimeUsesItsInterval() throws {
        let body = #"{"data":{"effective_budget":{"scope":"workspace","limit_usd":10,"spend_usd":2.5,"reset_interval":"weekly"}}}"#
        let budget = try #require(OpenRouterKey.parse(json(body), now: now)?.limits.first)
        #expect(budget.resetsAt == nextMonday)
    }

    @Test func missingOrZeroBlocksLeaveTheirRowsOut() throws {
        let body = #"{"data":{"limit":null,"limit_remaining":null,"effective_budget":null,"free_model_daily_requests":{"used":0,"limit":0}}}"#
        let key = try #require(OpenRouterKey.parse(json(body), now: now))
        #expect(key.limits.isEmpty)
        #expect(key.spend.isEmpty)
        #expect(!key.isManagement)
        // A limit that never resets has no reset and no pace.
        let never = try #require(OpenRouterKey.parse(json(#"{"data":{"limit":20,"limit_remaining":15}}"#), now: now)?.limits.first)
        #expect(never.resetsAt == nil)
        #expect(never.window == nil)
    }

    @Test func otherShapesAreNil() {
        #expect(OpenRouterKey.parse(json(#"{"error":{"code":401}}"#), now: now) == nil)
        #expect(OpenRouterSpend.keysPage(json(#"{"error":{"code":403}}"#)) == nil)
        #expect(OpenRouterSpend.activityRows(json(#"{"error":{"code":403}}"#), now: now) == nil)
    }

    @Test func weeksStartOnMondayInUTC() throws {
        let sunday = Date(timeIntervalSince1970: 1_799_006_400) // 3 January 2027, 20:00 UTC
        let week = try #require(OpenRouterPeriod.weekly.interval(at: sunday))
        #expect(week.end == nextMonday)
    }

    // MARK: /keys and /activity

    @Test func aManagementKeyAddsUpEveryListedKey() throws {
        let keys = try #require(OpenRouterSpend.keysPage(try fixture("openrouter-keys")))
        let rows = OpenRouterSpend.rows(summing: keys)
        let periods: [UsageHistoryRow.Period] = [.today, .thisWeek, .thisMonth]
        // The disabled key's spend this month still counts.
        let costs: [Double?] = [1.75, 7, 36.5]
        #expect(rows.map(\.period) == periods)
        #expect(rows.map(\.cost) == costs)
    }

    @Test func activityAddsUpYesterdayAndThe30DaysBefore() throws {
        let rows = try #require(OpenRouterSpend.activityRows(try fixture("openrouter-activity"), now: now))
        let periods: [UsageHistoryRow.Period] = [.yesterday, .last30Days]
        #expect(rows.map(\.period) == periods)
        let yesterday = try #require(rows.first)
        let month = try #require(rows.last)
        let yesterdayCost: Double? = 2.25
        let yesterdayTokens: Int? = 585_000
        // 30 November is the 31st day back, so it's left out.
        let monthCost: Double? = 4.25
        let monthTokens: Int? = 935_000
        #expect(yesterday.cost == yesterdayCost)
        #expect(yesterday.tokens == yesterdayTokens)
        #expect(month.cost == monthCost)
        #expect(month.tokens == monthTokens)
    }

    @Test func activityMergesEachModelAcrossEndpointsAndDays() throws {
        let rows = try #require(OpenRouterSpend.activityRows(try fixture("openrouter-activity"), now: now))
        let month = try #require(rows.last)
        let top = month.topModels()
        let names = ["google/gemini-3-pro", "anthropic/claude-sonnet-5.5", "meta-llama/llama-5-70b:free"]
        let costs: [Double?] = [2.25, 2, 0]
        let tokens: [Int?] = [400_000, 525_000, 10_000]
        #expect(top.map(\.model) == names)
        #expect(top.map(\.cost) == costs)
        #expect(top.map(\.tokens) == tokens)
        #expect(month.rankedBy == .cost)
    }

    @Test func todayIsNeverInTheActivityRows() throws {
        let body = #"{"data":[{"date":"2026-12-31","model":"m","usage":9,"prompt_tokens":1,"completion_tokens":1}]}"#
        let rows = try #require(OpenRouterSpend.activityRows(json(body), now: now))
        let zero: Int? = 0
        #expect(rows.allSatisfy { $0.cost == nil && $0.tokens == zero })
    }

    @Test func aRowWithoutADateOrModelIsAChangedFormat() {
        #expect(OpenRouterSpend.activityRows(json(#"{"data":[{"model":"m","usage":1}]}"#), now: now) == nil)
        #expect(OpenRouterSpend.activityRows(json(#"{"data":[{"date":"2026-12-30","usage":1}]}"#), now: now) == nil)
    }

    // MARK: Client

    @Test func aStandardKeyShowsWhatItCanWhenTheCreditsAreRefused() async throws {
        let fake = try FakeOpenRouter(key: fixture("openrouter-key-standard"))
        fake.answer("credits", json(#"{"error":{"code":403,"message":"Only management keys can perform this operation."}}"#), status: 403)
        let reading = try await OpenRouterClient(send: fake.send).fetch(key: "k", now: now)
        #expect(!reading.isManagement)
        #expect(reading.usage.balances.isEmpty)
        #expect(reading.usage.limits.count == 2)
        #expect(reading.usage.history.count == 3)
        let asked = ["key", "credits"]
        #expect(fake.asked == asked)
    }

    @Test func aManagementKeyReadsTheBalanceThenTheWholeHistory() async throws {
        let fake = try FakeOpenRouter(key: fixture("openrouter-key-management"))
        fake.answer("credits", try fixture("openrouter-credits"))
        fake.answer("keys@0", try fixture("openrouter-keys"))
        fake.answer("keys@3", json(#"{"data":[]}"#))
        fake.answer("activity", try fixture("openrouter-activity"))
        let client = OpenRouterClient(send: fake.send)
        let reading = try await client.fetch(key: "k", now: now)
        #expect(reading.isManagement)
        let balance = PlanBalance(id: LimitID("openrouter", "balance"), amount: 12.65, unit: .dollars, total: 20)
        #expect(reading.usage.balances.map(\.id) == [balance.id])
        #expect(reading.usage.history.isEmpty)

        let history = try await client.fetchHistory(key: "k", now: now)
        let periods: [UsageHistoryRow.Period] = [.today, .yesterday, .thisWeek, .thisMonth, .last30Days]
        #expect(history.map(\.period) == periods)
        let asked = ["key", "credits", "keys@0", "keys@3", "activity"]
        #expect(fake.asked == asked)
    }

    @Test func aRefusedKeyIsRefused() async throws {
        let fake = FakeOpenRouter()
        fake.answer("key", json(#"{"error":{"code":401}}"#), status: 401)
        await #expect(throws: APIFailure.rejected) {
            try await OpenRouterClient(send: fake.send).fetch(key: "k", now: now)
        }
    }

    @Test func aBrokenCreditsReadStillFailsTheCard() async throws {
        let fake = try FakeOpenRouter(key: fixture("openrouter-key-management"))
        fake.answer("credits", json("{}"), status: 500)
        await #expect(throws: APIFailure.failed("OpenRouter answered 500.")) {
            try await OpenRouterClient(send: fake.send).fetch(key: "k", now: now)
        }
    }

    @Test func aStandardKeyCantReadTheHistory() async throws {
        let fake = FakeOpenRouter()
        fake.answer("keys@0", json(#"{"error":{"code":403}}"#), status: 403)
        await #expect(throws: APIFailure.rejected) {
            try await OpenRouterClient(send: fake.send).fetchHistory(key: "k", now: now)
        }
    }

    // MARK: Service

    private func service(_ fake: FakeOpenRouter) throws -> AIUsageService {
        let defaults = try #require(UserDefaults(suiteName: "gili-openrouter-extras-\(UUID().uuidString)"))
        return AIUsageService(
            storage: WidgetStorage(widgetID: "aiusage", defaults: defaults),
            island: Island(),
            t3URL: URL(filePath: "/nonexistent"),
            providers: [],
            openRouterClient: OpenRouterClient(send: fake.send)
        )
    }

    @Test func aStandardKeyCardHasNoProblemAndNeverAsksForHistory() async throws {
        let fake = try FakeOpenRouter(key: fixture("openrouter-key-standard"))
        fake.answer("credits", json("{}"), status: 403)
        let service = try service(fake)
        await service.readOpenRouter(key: "k", now: now)
        let usage = try #require(service.openRouter.value)
        #expect(usage.limits.count == 2)
        #expect(usage.balances.isEmpty)
        let periods: [UsageHistoryRow.Period] = [.today, .thisWeek, .thisMonth]
        #expect(usage.history.map(\.period) == periods)
        #expect(service.problems["openrouter"] == nil)
        #expect(service.openRouterNote == nil)
        #expect(!service.priority(now: now).groups.contains(.needsAttention))
        let asked = ["key", "credits"]
        #expect(fake.asked == asked)
    }

    @Test func aManagementKeyReadsHistoryAtMostHourlyAndKeepsItOnFailure() async throws {
        let fake = try FakeOpenRouter(key: fixture("openrouter-key-management"))
        fake.answer("credits", try fixture("openrouter-credits"))
        fake.answer("keys@0", try fixture("openrouter-keys"))
        fake.answer("keys@3", json(#"{"data":[]}"#))
        fake.answer("activity", try fixture("openrouter-activity"))
        let service = try service(fake)
        await service.readOpenRouter(key: "k", now: now)
        let first = try #require(service.openRouter.value?.history)
        #expect(first.count == 5)
        #expect(fake.count("activity") == 1)

        // Within the hour, the card reads again but keeps the rows.
        await service.readOpenRouter(key: "k", now: now.addingTimeInterval(30 * 60), skippingBackoff: true)
        #expect(fake.count("activity") == 1)
        #expect(fake.count("key") == 2)
        #expect(service.openRouter.value?.history == first)

        // An hour on, a failing history read keeps the last rows and leaves the card alone.
        fake.answer("activity", json(#"{"error":{"code":429}}"#), status: 429)
        await service.readOpenRouter(key: "k", now: now.addingTimeInterval(61 * 60))
        #expect(fake.count("activity") == 2)
        #expect(service.openRouter.value?.history == first)
        #expect(service.problems["openrouter"] == nil)
        #expect(service.openRouterNote == nil)
    }

    @Test func theDetailsFindTheOpenRouterRows() async throws {
        let fake = try FakeOpenRouter(key: fixture("openrouter-key-management"))
        fake.answer("credits", try fixture("openrouter-credits"))
        fake.answer("keys@0", json(#"{"data":[]}"#))
        fake.answer("activity", try fixture("openrouter-activity"))
        let service = try service(fake)
        await service.readOpenRouter(key: "k", now: now)
        let row = try #require(service.historyRow(of: "openrouter", .last30Days))
        #expect(row.models?.count == 3)
        #expect(service.historyNote(of: "openrouter") == AIUsageService.openRouterHistoryNote)
    }

    @Test func aRefusedKeyNeedsAttention() async throws {
        let fake = FakeOpenRouter()
        fake.answer("key", json("{}"), status: 401)
        let service = try service(fake)
        await service.readOpenRouter(key: "k", now: now)
        #expect(service.problems["openrouter"] == .keyRefused)
        #expect(service.problemMessage(of: "openrouter") == "The key was refused. It must be a key from openrouter.ai.")
    }

    @Test func openRouterHasItsOwnColumn() {
        let columns = UsageColumn.columns(AIUsageService.Card.fixed, small: AIUsageService.Card.small, sharesColumn: AIUsageService.Card.sharesColumn)
        let expected = [UsageColumn(main: "t3"), UsageColumn(main: "claude", small: ["anthropic"]), UsageColumn(main: "openrouter")]
        #expect(columns == expected)
        // A saved order with Anthropic after OpenRouter gives Anthropic a column of its own.
        let after = UsageColumn.columns(["claude", "openrouter", "anthropic"], small: AIUsageService.Card.small, sharesColumn: AIUsageService.Card.sharesColumn)
        let expectedAfter = [UsageColumn(main: "claude"), UsageColumn(main: "openrouter"), UsageColumn(main: nil, small: ["anthropic"])]
        #expect(after == expectedAfter)
    }
}

/// Saved answers by endpoint, with a log of what was asked. `/keys` pages are named by
/// their offset, like `keys@0`. Anything else answers 404.
private final class FakeOpenRouter: Sendable {
    private struct State {
        var answers: [String: (Data, Int)] = [:]
        var asked: [String] = []
    }

    private let state = Mutex(State())

    init() {}

    convenience init(key: Data) {
        self.init()
        answer("key", key)
    }

    func answer(_ name: String, _ data: Data, status: Int = 200) {
        state.withLock { $0.answers[name] = (data, status) }
    }

    var asked: [String] { state.withLock { $0.asked } }

    func count(_ name: String) -> Int { asked.filter { $0 == name }.count }

    var send: OpenRouterClient.Send {
        { [self] (request: URLRequest) async throws(APIFailure) -> (Data, Int) in
            let url = request.url!
            var name = url.lastPathComponent
            if name == "keys" {
                let offset = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "offset" }?.value ?? "?"
                name += "@\(offset)"
            }
            return state.withLock { state in
                state.asked.append(name)
                return state.answers[name] ?? (Data("{}".utf8), 404)
            }
        }
    }
}

private final class OpenRouterFixtureToken {}
