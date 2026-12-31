import Foundation
import Testing
@testable import Gili

/// A probe whose answer the test sets, counting each time it is asked.
private final class FakeCaptureProbe: ScreenCaptureProbe {
    var captured: Bool
    private(set) var checks = 0

    init(captured: Bool) {
        self.captured = captured
    }

    func isScreenCaptured() -> Bool {
        checks += 1
        return captured
    }
}

struct PrivacyModeTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func storage() throws -> WidgetStorage {
        let defaults = try #require(UserDefaults(suiteName: "gili-privacy-\(UUID().uuidString)"))
        return WidgetStorage(widgetID: "aiusage", defaults: defaults)
    }

    private func service(_ storage: WidgetStorage, island: Island) -> AIUsageService {
        AIUsageService(storage: storage, island: island, t3URL: URL(filePath: "/nonexistent"), providers: [])
    }

    // MARK: Should blur

    @Test func blursOnlyWithTheSettingOnAndTheScreenCaptured() {
        #expect(PrivacyMode.blurs(enabled: true, captured: true))
        #expect(!PrivacyMode.blurs(enabled: true, captured: false))
        #expect(!PrivacyMode.blurs(enabled: false, captured: true))
        #expect(!PrivacyMode.blurs(enabled: false, captured: false))
    }

    @Test func privacyModeIsOnByDefaultAndSaved() throws {
        let storage = try storage()
        let first = service(storage, island: Island())
        #expect(first.privacyMode)
        first.privacyMode = false
        #expect(!service(storage, island: Island()).privacyMode)
    }

    @Test func thePageBlursWhileTheScreenIsShared() throws {
        let island = Island()
        let probe = FakeCaptureProbe(captured: true)
        island.captureProbe = probe
        let service = service(try storage(), island: island)
        #expect(!service.blursPrivate)

        island.open(tab: AIUsageWidget.widgetID)
        #expect(service.blursPrivate)

        // Turning it off stops the blur, and the island stops checking.
        service.privacyMode = false
        #expect(!service.blursPrivate)
        #expect(!island.privateTabs.contains(AIUsageWidget.widgetID))
    }

    // MARK: When the island checks

    @Test func checksOnlyWhileSomethingPrivateShows() {
        let island = Island()
        let probe = FakeCaptureProbe(captured: true)
        island.captureProbe = probe
        island.privateTabs = ["aiusage"]

        island.open(tab: "clock")
        #expect(probe.checks == 0)
        #expect(!island.isScreenCaptured)

        // Moving to the private tab checks right away, before the page draws.
        island.selectedTab = "aiusage"
        #expect(probe.checks == 1)
        #expect(island.isScreenCaptured)

        // The share stops: the next look sees it.
        island.close()
        probe.captured = false
        island.open(tab: "aiusage")
        #expect(!island.isScreenCaptured)
    }

    @Test func aPrivatePopChecksAndAPlainOneDoesNot() {
        let island = Island()
        let probe = FakeCaptureProbe(captured: true)
        island.captureProbe = probe

        island.pop(Pop(title: "Time for water", detail: "3 of 8 glasses"))
        #expect(probe.checks == 0)
        island.dismissPop()

        island.pop(PlanNotice.lowBalance(amount: 0.62).pop(tool: "OpenRouter"))
        #expect(probe.checks == 1)
        #expect(island.isScreenCaptured)
    }

    // MARK: What blurs

    @Test func moneyLimitsArePrivateAndPercentsAndCountsAreNot() {
        let extra = PlanLimit(id: LimitID("claude", "extra"), title: "Extra usage", unit: .dollars, used: 12, cap: 50, resetsAt: nil, window: nil)
        let euros = PlanLimit(id: LimitID("claude", "extra"), title: "Extra usage", unit: .money("EUR"), used: 12, cap: 50, resetsAt: nil, window: nil)
        let weekly = PlanLimit(id: LimitID("claude", "seven_day"), title: "Weekly", percent: 40, resetsAt: nil)
        let requests = PlanLimit(id: LimitID("openrouter", "free"), title: "Free requests", unit: .count("requests"), used: 18, cap: 50, resetsAt: nil, window: nil)
        #expect(extra.isPrivate)
        #expect(euros.isPrivate)
        #expect(!weekly.isPrivate)
        #expect(!requests.isPrivate)
    }

    @Test func moneyBalancesArePrivateAndCreditsAreNot() {
        let dollars = PlanBalance(id: LimitID("openrouter", "balance"), amount: 12.5, unit: .dollars)
        let credits = PlanBalance(id: LimitID("codex", "credits"), amount: 40, unit: .count("credits"))
        #expect(dollars.isPrivate)
        #expect(!credits.isPrivate)
    }

    @Test func historyCostsArePrivateAndTokensAreNot() {
        let priced = UsageHistoryRow(period: .today, cost: 7.84, tokens: 1_200_000)
        let tokens = UsageHistoryRow(period: .today, cost: nil, tokens: 1_200_000)
        #expect(priced.figureIsPrivate)
        #expect(!tokens.figureIsPrivate)
    }

    @Test func onlyTheMoneyNoticeHasAPrivateDetail() {
        let low = PlanNotice.lowBalance(amount: 0.62).pop(tool: "OpenRouter")
        let warning = PlanNotice.warning(limit: "Weekly", left: 29).pop(tool: "Claude")
        #expect(low.detailIsPrivate)
        #expect(!warning.detailIsPrivate)
    }

    @Test func noticesStayPlainWithPrivacyModeOff() throws {
        let island = Island()
        let service = service(try storage(), island: island)
        service.notices.lowBalance = true
        service.privacyMode = false
        let old = PlanUsage(plan: nil, limits: [], balances: [PlanBalance(id: LimitID("tool", "balance"), amount: 2, unit: .dollars)], fetchedAt: now)
        let new = PlanUsage(plan: nil, limits: [], balances: [PlanBalance(id: LimitID("tool", "balance"), amount: 0.5, unit: .dollars)], fetchedAt: now)
        service.popNotices(card: "tool", old: old, new: new, now: now)
        #expect(island.currentPop?.detail == "$0.50 left")
        #expect(island.currentPop?.detailIsPrivate == false)
    }
}
