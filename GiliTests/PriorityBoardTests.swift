import Foundation
import Synchronization
import Testing
@testable import Gili

struct PriorityBoardTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private static let hour: TimeInterval = 3600
    private static let day: TimeInterval = 86_400
    private static let warning: Double = 30

    /// A 5-hour percent limit, halfway through its window unless told otherwise.
    private func limit(_ percent: Double, id: String = "five_hour", card: String = "tool", resetsIn: TimeInterval = 2.5 * hour, window: TimeInterval? = 5 * hour) -> PlanLimit {
        PlanLimit(id: LimitID(card, id), title: id, percent: percent, resetsAt: now.addingTimeInterval(resetsIn), window: window)
    }

    /// A weekly limit that resets in `resetsIn`.
    private func weekly(_ percent: Double, card: String = "tool", resetsIn: TimeInterval) -> PlanLimit {
        limit(percent, id: "weekly", card: card, resetsIn: resetsIn, window: 7 * Self.day)
    }

    private func group(_ limit: PlanLimit) -> PriorityBoard.Group {
        PriorityBoard.group(of: limit, warningLevel: Self.warning, now: now)
    }

    private func card(_ id: String = "tool", _ limits: [PlanLimit] = [], problem: UsageProblem? = nil, signIn: SignIn? = nil, typedKey: Bool = false) -> PriorityBoard.Card {
        PriorityBoard.Card(id: id, name: id.capitalized, limits: limits, problem: problem, signIn: signIn, typedKey: typedKey)
    }

    private func board(_ cards: [PriorityBoard.Card]) -> PriorityBoard {
        PriorityBoard(cards: cards, warningLevel: Self.warning, now: now)
    }

    // MARK: Each group's rule

    @Test func atOrUnderTheWarningLevelIsRunningOut() {
        // 70% used is 30% left: at the level.
        // Near the end of the window, so none of them burns fast.
        let atLevel = limit(70, resetsIn: 0.5 * Self.hour)
        let under = limit(90, resetsIn: 0.5 * Self.hour)
        let above = limit(69, resetsIn: 0.5 * Self.hour)
        #expect(group(atLevel) == .runningOut)
        #expect(group(under) == .runningOut)
        #expect(group(above) == .allClear)
    }

    @Test func burningFastIsRunningOutAndSaysWhen() throws {
        // 60% used halfway through: 40% left, above the warning, but it runs out before the reset.
        let burning = limit(60)
        #expect(group(burning) == .runningOut)
        let entry = try #require(board([card("tool", [burning])]).runningOut.first)
        let runsOutAt = try #require(entry.runsOutAt)
        let reset = now.addingTimeInterval(2.5 * Self.hour)
        #expect(runsOutAt < reset)
    }

    @Test func tooEarlyInTheWindowIsNeverBurningFast() {
        // 3 minutes into a 5-hour window: no projection yet.
        let early = limit(20, resetsIn: 5 * Self.hour - 180)
        #expect(group(early) == .allClear)
    }

    @Test func useItOrLoseItFollowsTheNoticeRule() {
        let loseIt = weekly(30, resetsIn: 20 * Self.hour)
        let farReset = weekly(30, resetsIn: 30 * Self.hour)
        let halfUsed = weekly(50, resetsIn: 20 * Self.hour)
        // A 5-hour window is never longer than a day.
        let shortWindow = limit(10, resetsIn: 1 * Self.hour)
        #expect(group(loseIt) == .useItOrLoseIt)
        #expect(group(farReset) == .allClear)
        #expect(group(halfUsed) == .allClear)
        #expect(group(shortWindow) == .allClear)
        // The same function the notice uses decides it.
        for item in [loseIt, farReset, halfUsed, shortWindow] {
            let isLoseIt = group(item) == .useItOrLoseIt
            #expect(isLoseIt == PlanNotice.isUseItOrLoseIt(item, now: now))
        }
    }

    @Test func dollarCapsAreNeverUseItOrLoseIt() {
        let cap = PlanLimit(id: LimitID("tool", "spend"), title: "Spend", unit: .dollars, used: 2, cap: 100, resetsAt: now.addingTimeInterval(20 * Self.hour), window: 30 * Self.day)
        let credits = PlanLimit(id: LimitID("tool", "credits"), title: "Credits", unit: .count("credits"), used: 2, cap: 100, resetsAt: now.addingTimeInterval(20 * Self.hour), window: 30 * Self.day)
        #expect(group(cap) == .allClear)
        #expect(group(credits) == .useItOrLoseIt)
    }

    @Test func fullyUsedIsUsedUp() {
        let full = limit(100)
        let over = limit(104)
        #expect(group(full) == .usedUp)
        #expect(group(over) == .usedUp)
    }

    @Test func aLimitWithNoPercentIsAllClear() {
        let uncapped = PlanLimit(id: LimitID("tool", "requests"), title: "Requests", unit: .count("requests"), used: 12, cap: nil, resetsAt: nil, window: nil)
        #expect(group(uncapped) == .allClear)
    }

    // MARK: Precedence

    @Test func usedUpBeatsRunningOut() {
        // Used up is also at or under every warning level.
        let full = limit(100, resetsIn: 4.5 * Self.hour)
        #expect(group(full) == .usedUp)
    }

    @Test func runningOutBeatsUseItOrLoseIt() {
        // 45% used near the end of a week: more than half left and a reset under a day away,
        // so use it or lose it, but a warning level of 60% left also calls it running out.
        let both = weekly(45, resetsIn: 20 * Self.hour)
        #expect(PlanNotice.isUseItOrLoseIt(both, now: now))
        let highWarning = PriorityBoard.group(of: both, warningLevel: 60, now: now)
        #expect(highWarning == .runningOut)
        #expect(group(both) == .useItOrLoseIt)
    }

    @Test func everyLimitLandsInExactlyOneGroup() {
        let limits = [limit(100, id: "a"), limit(60, id: "b"), weekly(30, resetsIn: 20 * Self.hour), limit(5, id: "d", resetsIn: 4.5 * Self.hour)]
        let sorted = board([card("tool", limits)])
        let ids = (sorted.usedUp + sorted.runningOut + sorted.useItOrLoseIt + sorted.allClear).map(\.id)
        let expected = limits.map(\.id)
        #expect(Set(ids) == Set(expected))
        #expect(ids.count == expected.count)
        #expect(sorted.groups == [.runningOut, .useItOrLoseIt, .usedUp, .allClear])
    }

    @Test func entriesKeepThePageOrder() {
        let first = card("claude", [limit(80, card: "claude"), limit(90, id: "weekly", card: "claude", resetsIn: 4.5 * Self.hour)])
        let second = card("codex", [limit(75, card: "codex", resetsIn: 4.5 * Self.hour)])
        let names = board([first, second]).runningOut.map { "\($0.cardName) \($0.limit.title)" }
        let expected = ["Claude five_hour", "Claude weekly", "Codex five_hour"]
        #expect(names == expected)
    }

    // MARK: Needs attention

    @Test func oneEntryPerCardThatCantRead() {
        let sorted = board([
            card("codex", [limit(5, card: "codex", resetsIn: 4.5 * Self.hour)], problem: .signedOut, signIn: .command("codex login")),
            card("claude", problem: .expired, signIn: .command("claude")),
            card("anthropic", problem: .keyRefused, typedKey: true),
            card("t3", problem: .formatChanged),
        ])
        let expected: [PriorityBoard.Attention] = [
            .init(card: "codex", cardName: "Codex", problem: .signedOut, fix: .signIn(.command("codex login"))),
            .init(card: "claude", cardName: "Claude", problem: .expired, fix: .signIn(.command("claude"))),
            .init(card: "anthropic", cardName: "Anthropic", problem: .keyRefused, fix: .typeKey),
            .init(card: "t3", cardName: "T3", problem: .formatChanged, fix: nil),
        ]
        #expect(sorted.needsAttention == expected)
        // A failing card keeps its last good limits in their groups.
        #expect(sorted.allClear.count == 1)
    }

    @Test func aFailedReadOffersTheCardsOwnFix() {
        let tool = card("codex", problem: .failed, signIn: .command("codex login"))
        let keyed = card("openrouter", problem: .failed, typedKey: true)
        let neither = card("t3", problem: .failed)
        #expect(PriorityBoard.fix(for: .failed, card: tool) == .signIn(.command("codex login")))
        #expect(PriorityBoard.fix(for: .failed, card: keyed) == .typeKey)
        #expect(PriorityBoard.fix(for: .failed, card: neither) == nil)
    }

    @Test func rateLimitedAndOfflineDontNeedAttention() {
        let sorted = board([
            card("claude", [limit(5, card: "claude", resetsIn: 4.5 * Self.hour)], problem: .rateLimited, signIn: .command("claude")),
            card("codex", problem: .offline, signIn: .command("codex login")),
        ])
        #expect(sorted.needsAttention.isEmpty)
        #expect(sorted.isAllClear)
    }

    // MARK: Showing

    @Test func emptyGroupsDontShow() {
        let sorted = board([card("tool", [limit(80)])])
        #expect(sorted.groups == [.runningOut])
        #expect(!sorted.isAllClear)
    }

    @Test func allClearOnlyWhenNothingElseShows() {
        let fine = card("tool", [limit(5, resetsIn: 4.5 * Self.hour)])
        #expect(board([fine]).isAllClear)
        let broken = card("other", problem: .signedOut)
        #expect(!board([fine, broken]).isAllClear)
        #expect(board([]).isEmpty)
        #expect(board([card("t3")]).isEmpty)
    }

    @Test func usedUpAndAllClearStartFolded() {
        let folded = PriorityBoard.Group.allCases.filter(\.isFolded)
        let expected: [PriorityBoard.Group] = [.usedUp, .allClear]
        #expect(folded == expected)
    }

    // MARK: Through the service

    private func storage() throws -> WidgetStorage {
        let defaults = try #require(UserDefaults(suiteName: "gili-priority-\(UUID().uuidString)"))
        return WidgetStorage(widgetID: "aiusage", defaults: defaults)
    }

    private func service(_ plan: PriorityFakePlan) throws -> AIUsageService {
        AIUsageService(storage: try storage(), island: Island(), t3URL: URL(filePath: "/nonexistent"), providers: [plan])
    }

    @Test func aSignedOutToolNeedsASignIn() async throws {
        let plan = PriorityFakePlan(.failure(.signedOut("Sign in to Fake.")))
        let service = try service(plan)
        await service.refreshPlans(now: now)
        let attention = service.priority(now: now).needsAttention.first { $0.card == "fake" }
        let expected = PriorityBoard.Attention(card: "fake", cardName: "Fake", problem: .signedOut, fix: .signIn(.command("fake login")), message: "Sign in to Fake.")
        #expect(attention == expected)

        // The next good read clears it.
        plan.result = .success(PlanUsage(plan: nil, limits: [limit(5, card: "fake", resetsIn: 4.5 * Self.hour)], fetchedAt: now))
        await service.refreshPlans(now: now, skippingBackoff: true)
        #expect(service.problems["fake"] == nil)
        #expect(!service.priority(now: now).needsAttention.contains { $0.card == "fake" })
    }

    @Test func aRateLimitedToolDoesntNeedAttention() async throws {
        let plan = PriorityFakePlan(.failure(.rateLimited(retryAfter: 60)))
        let service = try service(plan)
        await service.refreshPlans(now: now)
        #expect(service.problems["fake"] == .rateLimited)
        #expect(!service.priority(now: now).needsAttention.contains { $0.card == "fake" })
    }

    @Test func hiddenLimitsAndCardsLeaveTheBoard() async throws {
        let shown = limit(80, card: "fake")
        let hidden = limit(90, id: "weekly", card: "fake", resetsIn: 4.5 * Self.hour)
        let plan = PriorityFakePlan(.success(PlanUsage(plan: nil, limits: [shown, hidden], fetchedAt: now)))
        let service = try service(plan)
        await service.refreshPlans(now: now)
        service.setShowsLimit(false, hidden.id)
        let ids = service.priority(now: now).runningOut.map(\.id)
        let expected = [shown.id]
        #expect(ids == expected)

        // A hidden card is gone too, even when it can't read.
        plan.result = .failure(.signedOut("Sign in to Fake."))
        await service.refreshPlans(now: now, skippingBackoff: true)
        service.setShowsCard(false, "fake")
        let board = service.priority(now: now)
        #expect(!board.runningOut.contains { $0.card == "fake" })
        #expect(!board.needsAttention.contains { $0.card == "fake" })
    }

    @Test func theServiceUsesTheWarningLevel() async throws {
        let plan = PriorityFakePlan(.success(PlanUsage(plan: nil, limits: [limit(55, card: "fake", resetsIn: 0.5 * Self.hour)], fetchedAt: now)))
        let service = try service(plan)
        await service.refreshPlans(now: now)
        #expect(service.priority(now: now).runningOut.isEmpty)
        service.notices.warningLevel = 50
        #expect(service.priority(now: now).runningOut.count == 1)
    }
}

/// A plan card whose reads return what the test sets.
private nonisolated final class PriorityFakePlan: SignInPlanProvider, Sendable {
    let id = "fake"
    let title = "Fake"
    let signIn = SignIn.command("fake login")
    private let state: Mutex<Result<PlanUsage, PlanFailure>>

    init(_ result: Result<PlanUsage, PlanFailure>) {
        state = Mutex(result)
    }

    var result: Result<PlanUsage, PlanFailure> {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }

    func isSetUp() -> Bool { true }

    func fetch() async throws(PlanFailure) -> PlanUsage {
        try state.withLock { $0 }.get()
    }
}
