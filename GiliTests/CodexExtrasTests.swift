import Foundation
import Synchronization
import Testing
@testable import Gili

/// Codex Spark, credits, the credit limit, banked resets and token history (#158), from saved
/// responses with made-up numbers.
struct CodexExtrasTests {
    /// 31 December 2026, 07:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_798_700_400)

    /// `Fixtures/codex-usage.json` is the real usage response's shape with fake numbers. The
    /// live account had no Spark, credit limit or credits, so those blocks follow the field
    /// names OpenUsage reads. `Fixtures/codex-history.json` is the real daily report's shape.
    private func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle(for: CodexFixtureToken.self).url(forResource: name, withExtension: "json"))
        return try Data(contentsOf: url)
    }

    private func json(_ text: String) -> Data { Data(text.utf8) }

    // MARK: Limits and balances

    @Test func parsesEveryBlockOfASavedResponse() throws {
        let usage = try CodexPlan.parse(try fixture("codex-usage"), now: now)
        let ids = ["codex.primary_window", "codex.secondary_window", "codex.spark_primary_window", "codex.spark_secondary_window", "codex.credit_limit"]
        #expect(usage.limits.map(\.id.description) == ids)
        let titles = ["5-hour", "Weekly", "Spark 5-hour", "Spark weekly", "Credit limit"]
        #expect(usage.limits.map(\.title) == titles)
        let balances = ["codex.credits", "codex.banked_resets"]
        #expect(usage.balances.map(\.id.description) == balances)
        #expect(usage.plan == "Plus")
    }

    @Test func sparkWindowsComeFromTheSparkEntry() throws {
        let usage = try CodexPlan.parse(try fixture("codex-usage"), now: now)
        let session = try #require(usage.limits.first { $0.id.key == "spark_primary_window" })
        let weekly = try #require(usage.limits.first { $0.id.key == "spark_secondary_window" })
        let sessionPercent: Double? = 12
        let weeklyPercent: Double? = 41
        let sessionWindow: TimeInterval? = 5 * 3600
        let weeklyWindow: TimeInterval? = 7 * 86_400
        let sessionReset = Date(timeIntervalSince1970: 1_798_714_800)
        #expect(session.percent == sessionPercent)
        #expect(session.window == sessionWindow)
        #expect(session.resetsAt == sessionReset)
        #expect(weekly.percent == weeklyPercent)
        #expect(weekly.window == weeklyWindow)
    }

    @Test func sparkIsFoundByItsMeteredFeatureToo() throws {
        let usage = try CodexPlan.parse(json("""
        {"additional_rate_limits":[{"limit_name":"x","metered_feature":"codex_spark",
          "rate_limit":{"primary_window":{"used_percent":5,"limit_window_seconds":18000}}}]}
        """), now: now)
        let ids = ["codex.spark_primary_window"]
        #expect(usage.limits.map(\.id.description) == ids)
    }

    @Test func creditLimitIsACountWithItsReset() throws {
        let usage = try CodexPlan.parse(try fixture("codex-usage"), now: now)
        let limit = try #require(usage.limits.last)
        let used = 120.5
        let cap: Double? = 500
        let reset = Date(timeIntervalSince1970: 1_799_478_000)
        #expect(limit.unit == .count("credits"))
        #expect(limit.used == used)
        #expect(limit.cap == cap)
        #expect(limit.resetsAt == reset)
        #expect(limit.window == nil)
        #expect(limit.amountText(.left) == "379.5 of 500 credits left")
    }

    @Test func creditsAndBankedResetsAreBalances() throws {
        let usage = try CodexPlan.parse(try fixture("codex-usage"), now: now)
        let credits = try #require(usage.balances.first)
        let resets = try #require(usage.balances.last)
        let creditAmount = 380.0
        let resetCount = 2.0
        #expect(credits.amount == creditAmount)
        #expect(resets.amount == resetCount)
        #expect(resets.unit == .count("banked resets"))
        #expect(resets.amountText(.left) == "2 banked resets left")
    }

    @Test func missingBlocksLeaveTheirRowsOut() throws {
        let usage = try CodexPlan.parse(json("""
        {"plan_type":"free",
         "rate_limit":{"primary_window":{"used_percent":4,"limit_window_seconds":18000},"secondary_window":null},
         "additional_rate_limits":null,
         "credits":{"has_credits":false,"balance":null},
         "spend_control":{"reached":false,"individual_limit":null},
         "rate_limit_reset_credits":{"available_count":0,"applicable_available_count":0}}
        """), now: now)
        let ids = ["codex.primary_window"]
        #expect(usage.limits.map(\.id.description) == ids)
        #expect(usage.balances.isEmpty)
        #expect(usage.history.isEmpty)

        let bare = try CodexPlan.parse(json("{}"), now: now)
        #expect(bare.limits.isEmpty)
        #expect(bare.balances.isEmpty)
    }

    @Test func aBadCreditLimitOrNonSparkEntryIsSkipped() throws {
        let usage = try CodexPlan.parse(json("""
        {"additional_rate_limits":[{"limit_name":"codex_other","rate_limit":{"primary_window":{"used_percent":9}}}],
         "spend_control":{"individual_limit":{"used":"-1","limit":"500"}}}
        """), now: now)
        #expect(usage.limits.isEmpty)
    }

    // MARK: History

    @Test func historyAsksForThe30UTCDaysUpToToday() throws {
        let url = CodexPlan.historyURL(now: now)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        let expected = ["start_date": "2026-12-02", "end_date": "2026-12-31", "group_by": "day", "workspace_user": "true"]
        #expect(query == expected)
        #expect(url.path() == "/backend-api/wham/analytics/daily-workspace-usage-counts")
    }

    @Test func historyAddsUpTodayYesterdayAnd30Days() throws {
        let rows = try CodexPlan.parseHistory(try fixture("codex-history"), now: now)
        let periods: [UsageHistoryRow.Period] = [.today, .yesterday, .last30Days]
        #expect(rows.map(\.period) == periods)
        // 1 December is before the window, so it's left out of the 30 days.
        let tokens: [Int?] = [50_000, 400_000, 950_000]
        #expect(rows.map(\.tokens) == tokens)
        #expect(rows.allSatisfy { $0.cost == nil })
    }

    @Test func historyMergesEachModelsTurnsAcrossDays() throws {
        let rows = try CodexPlan.parseHistory(try fixture("codex-history"), now: now)
        let month = try #require(rows.last)
        #expect(month.rankedBy == .turns)
        let top = month.topModels()
        let names = ["gpt-6-codex", "gpt-6-codex-spark", "gpt-6-mini"]
        let turns: [Int?] = [60, 22, 8]
        #expect(top.map(\.model) == names)
        #expect(top.map(\.turns) == turns)
        let codexShare = try #require(month.share(of: top[0]))
        let expectedShare = 60.0 / 90.0
        #expect(abs(codexShare - expectedShare) < 0.0001)

        // Today has tokens but names no models.
        let today = try #require(rows.first)
        #expect(today.topModels().isEmpty)
    }

    @Test func aQuietDayReadsZero() throws {
        let rows = try CodexPlan.parseHistory(json(#"{"data":[]}"#), now: now)
        let tokens: [Int?] = [0, 0, 0]
        #expect(rows.map(\.tokens) == tokens)
        #expect(rows.allSatisfy { $0.models == nil })
    }

    @Test func aChangedHistoryFormatFails() {
        #expect(throws: PlanFailure.failed("Codex history format changed")) {
            try CodexPlan.parseHistory(json(#"{"rows":[]}"#), now: now)
        }
    }

    // MARK: Details

    @Test func detailsShowTheTopFiveModelsAndOther() {
        let models = [("a", 50), ("b", 40), ("c", 30), ("d", 20), ("e", 10), ("f", 5), ("g", 3)].map {
            ModelUsage(model: $0.0, cost: Double($0.1), tokens: $0.1 * 1000, turns: nil)
        }
        let row = UsageHistoryRow(period: .last30Days, cost: 158, tokens: 158_000, models: models.shuffled())
        let top = row.topModels()
        let names = ["a", "b", "c", "d", "e", UsageHistoryRow.otherModel]
        #expect(top.map(\.model) == names)
        let other = top.last
        let otherCost: Double? = 8
        let otherTokens: Int? = 8000
        #expect(other?.cost == otherCost)
        #expect(other?.tokens == otherTokens)
        #expect(other?.turns == nil)
    }

    @Test func fiveModelsOrFewerHaveNoOther() {
        let models = (1...5).map { ModelUsage(model: "m\($0)", cost: nil, tokens: $0 * 10, turns: nil) }
        let row = UsageHistoryRow(period: .today, tokens: 150, models: models)
        #expect(row.rankedBy == .tokens)
        let names = ["m5", "m4", "m3", "m2", "m1"]
        #expect(row.topModels().map(\.model) == names)
    }

    @Test func costRanksBeforeTokensAndTiesSortByName() {
        let row = UsageHistoryRow(period: .today, models: [
            ModelUsage(model: "zeta", cost: 2, tokens: 10, turns: nil),
            ModelUsage(model: "alpha", cost: 2, tokens: 99, turns: nil),
            ModelUsage(model: "mid", cost: 1, tokens: 500, turns: nil),
        ])
        let names = ["alpha", "zeta", "mid"]
        #expect(row.topModels().map(\.model) == names)
    }

    @Test func historyRowsSurviveTheCache() throws {
        let usage = PlanUsage(plan: nil, limits: [], history: [
            UsageHistoryRow(period: .today, tokens: 5, models: [ModelUsage(model: "m", cost: nil, tokens: nil, turns: 3)]),
        ], fetchedAt: now)
        let decoded = try JSONDecoder().decode(PlanUsage.self, from: try JSONEncoder().encode(usage))
        #expect(decoded == usage)
        // A row saved before #158 has no models.
        let old = try JSONDecoder().decode(UsageHistoryRow.self, from: json(#"{"period":"thisMonth","cost":4.5}"#))
        #expect(old.models == nil)
    }

    // MARK: Hourly history read

    private func storage() throws -> WidgetStorage {
        let defaults = try #require(UserDefaults(suiteName: "gili-codex-extras-\(UUID().uuidString)"))
        return WidgetStorage(widgetID: "aiusage", defaults: defaults)
    }

    private func service(_ storage: WidgetStorage, _ plan: HistoryPlan) -> AIUsageService {
        AIUsageService(storage: storage, island: Island(), t3URL: URL(filePath: "/nonexistent"), providers: [plan])
    }

    private static let rows = [UsageHistoryRow(period: .today, tokens: 42)]

    @Test func historyIsReadAfterAGoodReadThenAtMostHourly() async throws {
        let plan = HistoryPlan(history: .success(Self.rows))
        let service = service(try storage(), plan)
        await service.refreshPlans(now: now)
        #expect(plan.historyReads == 1)
        #expect(service.plans["fake"]?.value?.history == Self.rows)

        // The next minutes keep the rows from the last read.
        await service.refreshPlans(now: now.addingTimeInterval(60))
        await service.refreshPlans(now: now.addingTimeInterval(30 * 60), skippingBackoff: true)
        #expect(plan.fetches == 3)
        #expect(plan.historyReads == 1)
        #expect(service.plans["fake"]?.value?.history == Self.rows)

        await service.refreshPlans(now: now.addingTimeInterval(61 * 60))
        #expect(plan.historyReads == 2)
    }

    @Test func aFailingHistoryReadNeverBreaksTheCard() async throws {
        let plan = HistoryPlan(history: .success(Self.rows))
        let service = service(try storage(), plan)
        await service.refreshPlans(now: now)

        plan.history = .failure(.rateLimited(retryAfter: 600))
        await service.refreshPlans(now: now.addingTimeInterval(61 * 60))
        #expect(plan.historyReads == 2)
        #expect(service.plans["fake"]?.value?.history == Self.rows)
        #expect(service.problems["fake"] == nil)
        #expect(service.planNotes["fake"] == nil)
        #expect(service.backoff.mayRead("plan.fake", now: now.addingTimeInterval(62 * 60)))

        // A failed try still waits an hour.
        await service.refreshPlans(now: now.addingTimeInterval(62 * 60))
        #expect(plan.historyReads == 2)
    }

    @Test func aFailedFirstHistoryReadLeavesTheRowsOut() async throws {
        let plan = HistoryPlan(history: .failure(.failed("The service answered 500")))
        let service = service(try storage(), plan)
        await service.refreshPlans(now: now)
        #expect(service.plans["fake"]?.value?.limits.count == 1)
        #expect(service.plans["fake"]?.value?.history.isEmpty == true)
        #expect(service.problems["fake"] == nil)
    }

    @Test func historyIsNotReadWhenTheMainReadFails() async throws {
        let plan = HistoryPlan(history: .success(Self.rows))
        plan.main = .failure(.failed("The service answered 500"))
        let service = service(try storage(), plan)
        await service.refreshPlans(now: now)
        #expect(plan.historyReads == 0)
    }

    @Test func aRelaunchWithinTheHourDoesntReadHistoryAgain() async throws {
        let storage = try storage()
        let plan = HistoryPlan(history: .success(Self.rows))
        await service(storage, plan).refreshPlans(now: now)

        let relaunched = service(storage, plan)
        await relaunched.refreshPlans(now: now.addingTimeInterval(10 * 60))
        #expect(plan.historyReads == 1)
        // The cached reading brought its rows along.
        #expect(relaunched.plans["fake"]?.value?.history == Self.rows)
    }

    @Test func theScheduleIsDueAfterAnHour() throws {
        let reads = SecondaryReads(storage: try storage())
        #expect(reads.isDue("plan.codex", now: now))
        reads.record("plan.codex", now: now)
        #expect(!reads.isDue("plan.codex", now: now.addingTimeInterval(59 * 60)))
        #expect(reads.isDue("plan.codex", now: now.addingTimeInterval(60 * 60)))
        #expect(reads.isDue("plan.other", now: now))
        // A clock that went back doesn't block reads.
        #expect(reads.isDue("plan.codex", now: now.addingTimeInterval(-60)))
    }
}

/// A plan card with a history read, whose results the test sets, and counts.
private nonisolated final class HistoryPlan: SignInPlanProvider, Sendable {
    private struct State {
        var main: Result<PlanUsage, PlanFailure>
        var history: Result<[UsageHistoryRow]?, PlanFailure>
        var fetches = 0
        var historyReads = 0
    }

    let id = "fake"
    let title = "Fake"
    let signIn = SignIn.command("fake login")
    private let state: Mutex<State>

    init(history: Result<[UsageHistoryRow]?, PlanFailure>) {
        let usage = PlanUsage(plan: "Plus", limits: [PlanLimit(id: LimitID("fake", "primary_window"), title: "5-hour", percent: 10)], fetchedAt: .now)
        state = Mutex(State(main: .success(usage), history: history))
    }

    var fetches: Int { state.withLock { $0.fetches } }
    var historyReads: Int { state.withLock { $0.historyReads } }

    var main: Result<PlanUsage, PlanFailure> {
        get { state.withLock { $0.main } }
        set { state.withLock { $0.main = newValue } }
    }

    var history: Result<[UsageHistoryRow]?, PlanFailure> {
        get { state.withLock { $0.history } }
        set { state.withLock { $0.history = newValue } }
    }

    func isSetUp() -> Bool { true }

    func fetch() async throws(PlanFailure) -> PlanUsage {
        try state.withLock { state in
            state.fetches += 1
            return state.main
        }.get()
    }

    func fetchHistory(now: Date) async throws(PlanFailure) -> [UsageHistoryRow]? {
        try state.withLock { state in
            state.historyReads += 1
            return state.history
        }.get()
    }
}

private final class CodexFixtureToken {}
