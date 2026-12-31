import Foundation
import Synchronization
import Testing
@testable import Gili

struct RefreshBackoffTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private let minute: TimeInterval = 60

    private func storage() throws -> WidgetStorage {
        let defaults = try #require(UserDefaults(suiteName: "gili-backoff-\(UUID().uuidString)"))
        return WidgetStorage(widgetID: "aiusage", defaults: defaults)
    }

    @Test func errorsWaitFiveMinutesDoublingToAnHour() throws {
        let expected: [TimeInterval] = [5, 10, 20, 40, 60, 60]
        let waits: [TimeInterval] = (1...6).map { RefreshBackoff.errorWait(after: $0) / 60 }
        #expect(waits == expected)

        let backoff = RefreshBackoff(storage: try storage())
        let nexts: [TimeInterval] = (1...6).map { _ in backoff.failed("openRouter", now: now).timeIntervalSince(now) / 60 }
        #expect(nexts == expected)
    }

    @Test func anErrorSkipsPollsUntilItsWaitEnds() throws {
        let backoff = RefreshBackoff(storage: try storage())
        backoff.failed("claude", now: now)
        backoff.failed("claude", now: now)
        let early = now.addingTimeInterval(9 * minute)
        let due = now.addingTimeInterval(10 * minute)
        #expect(!backoff.mayRead("claude", now: early))
        #expect(backoff.mayRead("claude", now: due))
        // Each card waits on its own.
        #expect(backoff.mayRead("anthropic", now: early))
    }

    @Test func aGoodReadResetsTheWait() throws {
        let backoff = RefreshBackoff(storage: try storage())
        for _ in 0..<4 { backoff.failed("claude", now: now) }
        backoff.succeeded("claude")
        #expect(backoff.mayRead("claude", now: now))
        let next = backoff.failed("claude", now: now)
        #expect(next == now.addingTimeInterval(5 * minute))
    }

    @Test func offlineAddsNoWait() throws {
        let backoff = RefreshBackoff(storage: try storage())
        backoff.noNewWait("claude")
        #expect(backoff.mayRead("claude", now: now))
        // Offline between errors keeps the count: the next error still doubles.
        backoff.failed("claude", now: now)
        backoff.noNewWait("claude")
        let next = backoff.failed("claude", now: now)
        #expect(next == now.addingTimeInterval(10 * minute))
    }

    @Test func refreshNowSkipsTheErrorWaitButNotA429() throws {
        let backoff = RefreshBackoff(storage: try storage())
        backoff.failed("claude", now: now)
        #expect(!backoff.mayRead("claude", now: now))
        #expect(backoff.mayRead("claude", now: now, skippingBackoff: true))

        backoff.rateLimited("claude", retryAfter: 120, now: now)
        #expect(!backoff.mayRead("claude", now: now, skippingBackoff: true))
    }

    @Test func claude429KeepsItsPolicy() throws {
        let backoff = RefreshBackoff(storage: try storage())
        // The first 429 doubles the 5-minute poll, a second doubles again.
        let first = backoff.rateLimited("claude", retryAfter: nil, firstDelay: ClaudeLimitsPolicy.interval, now: now)
        #expect(first == now.addingTimeInterval(10 * minute))
        let second = backoff.rateLimited("claude", retryAfter: nil, firstDelay: ClaudeLimitsPolicy.interval, now: now)
        #expect(second == now.addingTimeInterval(20 * minute))
        // A longer Retry-After wins.
        let third = backoff.rateLimited("claude", retryAfter: 50 * minute, firstDelay: ClaudeLimitsPolicy.interval, now: now)
        #expect(third == now.addingTimeInterval(50 * minute))
        #expect(backoff.rateLimitedUntil("claude", now: now) == third)
        let after = now.addingTimeInterval(51 * minute)
        #expect(backoff.rateLimitedUntil("claude", now: after) == nil)
        #expect(backoff.mayRead("claude", now: after))
    }

    @Test func the429WaitIsSaved() throws {
        let storage = try storage()
        let until = RefreshBackoff(storage: storage).rateLimited("claude", retryAfter: 30 * minute, now: now)
        let early = now.addingTimeInterval(29 * minute)

        let relaunched = RefreshBackoff(storage: storage)
        #expect(relaunched.rateLimitedUntil("claude", now: early) == until)
        #expect(!relaunched.mayRead("claude", now: early, skippingBackoff: true))

        let service = AIUsageService(storage: storage, island: Island(), t3URL: URL(filePath: "/nonexistent"), providers: [])
        #expect(service.backoff.rateLimitedUntil("claude", now: early) == until)
    }

    // MARK: Through the service

    private func service(_ storage: WidgetStorage, _ plan: FakePlan) -> AIUsageService {
        AIUsageService(storage: storage, island: Island(), t3URL: URL(filePath: "/nonexistent"), providers: [plan])
    }

    @Test func aFailingPlanCardWaitsAndRefreshNowReadsIt() async throws {
        let plan = FakePlan(.failure(.failed("The service answered 500")))
        let service = service(try storage(), plan)
        await service.refreshPlans(now: now)
        await service.refreshPlans(now: now.addingTimeInterval(minute))
        #expect(plan.fetches == 1)
        await service.refreshPlans(now: now.addingTimeInterval(minute), skippingBackoff: true)
        #expect(plan.fetches == 2)
    }

    @Test func anOfflinePlanCardTriesAtTheNextRefresh() async throws {
        let plan = FakePlan(.failure(.offline("Offline")))
        let service = service(try storage(), plan)
        await service.refreshPlans(now: now)
        await service.refreshPlans(now: now.addingTimeInterval(minute))
        #expect(plan.fetches == 2)
        #expect(service.plans["fake"] == .unavailable("Offline"))
    }

    @Test func aRateLimitedPlanCardWaitsEvenAfterARelaunch() async throws {
        let storage = try storage()
        let plan = FakePlan(.failure(.rateLimited(retryAfter: 30 * 60)))
        let first = service(storage, plan)
        await first.refreshPlans(now: now)
        await first.refreshPlans(now: now.addingTimeInterval(minute), skippingBackoff: true)
        #expect(plan.fetches == 1)

        let relaunched = service(storage, plan)
        await relaunched.refreshPlans(now: now.addingTimeInterval(10 * minute), skippingBackoff: true)
        #expect(plan.fetches == 1)
        #expect(relaunched.plans["fake"]?.value == nil)
        await relaunched.refreshPlans(now: now.addingTimeInterval(31 * minute))
        #expect(plan.fetches == 2)
    }

    @Test func aGoodPlanReadClearsTheWait() async throws {
        let plan = FakePlan(.failure(.failed("The service answered 500")))
        let service = service(try storage(), plan)
        await service.refreshPlans(now: now)
        plan.result = .success(PlanUsage(plan: "Plus", limits: [], fetchedAt: now))
        await service.refreshPlans(now: now, skippingBackoff: true)
        await service.refreshPlans(now: now.addingTimeInterval(minute))
        #expect(plan.fetches == 3)
        #expect(service.planNotes["fake"] == nil)
    }
}

/// A plan card whose reads return what the test sets, and count.
private nonisolated final class FakePlan: SignInPlanProvider, Sendable {
    private struct State {
        var result: Result<PlanUsage, PlanFailure>
        var fetches = 0
    }

    let id = "fake"
    let title = "Fake"
    let signIn = SignIn.command("fake login")
    private let state: Mutex<State>

    init(_ result: Result<PlanUsage, PlanFailure>) {
        state = Mutex(State(result: result))
    }

    var fetches: Int { state.withLock { $0.fetches } }

    var result: Result<PlanUsage, PlanFailure> {
        get { state.withLock { $0.result } }
        set { state.withLock { $0.result = newValue } }
    }

    func isSetUp() -> Bool { true }

    func fetch() async throws(PlanFailure) -> PlanUsage {
        let result = state.withLock { state in
            state.fetches += 1
            return state.result
        }
        return try result.get()
    }
}
