import Foundation
import Testing
@testable import Gili

struct UsageLayoutTests {
    private func limit(_ key: String, _ percent: Double = 50, provider: String = "codex") -> PlanLimit {
        PlanLimit(id: LimitID(provider, key), title: key, percent: percent)
    }

    private func read(_ limits: [PlanLimit], _ balances: [PlanBalance] = []) -> PlanUsage {
        PlanUsage(plan: nil, limits: limits, balances: balances, fetchedAt: Date(timeIntervalSince1970: 0))
    }

    private func keys(_ usage: PlanUsage) -> [String] {
        usage.limits.map(\.id.key)
    }

    private func storage() throws -> WidgetStorage {
        let defaults = try #require(UserDefaults(suiteName: "gili-layout-\(UUID().uuidString)"))
        return WidgetStorage(widgetID: "aiusage", defaults: defaults)
    }

    // MARK: Apply

    @Test func hiddenLimitsLeaveTheCard() {
        var layout = UsageLayout()
        layout.setShowsLimit(false, LimitID("codex", "weekly"))
        let shown = layout.apply(to: read([limit("five_hour"), limit("weekly")]), card: "codex")
        let expected = ["five_hour"]
        #expect(keys(shown) == expected)
        #expect(!layout.isVisible(LimitID("codex", "weekly")))
        #expect(layout.isVisible(LimitID("codex", "five_hour")))
    }

    @Test func aHiddenCardHidesItsLimitsAndBalances() {
        var layout = UsageLayout()
        layout.setShowsCard(false, "codex")
        let usage = read([limit("five_hour")], [PlanBalance(id: LimitID("codex", "credits"), amount: 3, unit: .count("credits"))])
        let shown = layout.apply(to: usage, card: "codex")
        #expect(shown.limits.isEmpty)
        #expect(shown.balances.isEmpty)
        #expect(!layout.isVisible(LimitID("codex", "five_hour")))
        #expect(layout.isVisible(LimitID("claude", "five_hour")))
    }

    @Test func limitsFollowMyOrderWithNewOnesAtTheBottom() {
        var layout = UsageLayout()
        layout.limitOrder["codex"] = [LimitID("codex", "weekly"), LimitID("codex", "five_hour")]
        let usage = read([limit("five_hour"), limit("spark"), limit("weekly"), limit("credits")])
        let expected = ["weekly", "five_hour", "spark", "credits"]
        #expect(keys(layout.apply(to: usage, card: "codex")) == expected)
    }

    @Test func unknownIDsAreIgnored() {
        var layout = UsageLayout()
        layout.cardOrder = ["gone", "codex", "claude"]
        layout.limitOrder["codex"] = [LimitID("codex", "gone"), LimitID("codex", "weekly")]
        layout.setShowsLimit(false, LimitID("codex", "gone"))
        let cards = ["t3", "claude", "codex"]
        let expectedCards = ["codex", "claude", "t3"]
        #expect(layout.shownCards(cards) == expectedCards)
        let expectedLimits = ["weekly", "five_hour"]
        #expect(keys(layout.apply(to: read([limit("five_hour"), limit("weekly")]), card: "codex")) == expectedLimits)
    }

    @Test func nothingIsSortedOnItsOwn() {
        let layout = UsageLayout()
        let cards = ["t3", "claude", "openrouter", "anthropic", "codex"]
        #expect(layout.shownCards(cards) == cards)
        let expected = ["zeta", "alpha"]
        #expect(keys(layout.apply(to: read([limit("zeta"), limit("alpha")]), card: "codex")) == expected)
    }

    // MARK: Moving

    @Test func movingACardSkipsHiddenOnesAndKeepsTheirPlace() {
        var layout = UsageLayout()
        let cards = ["t3", "claude", "openrouter", "codex"]
        layout.setShowsCard(false, "openrouter")
        layout.moveCard("codex", by: -1, in: cards)
        let expectedAll = ["t3", "codex", "openrouter", "claude"]
        let expectedShown = ["t3", "codex", "claude"]
        #expect(layout.orderedCards(cards) == expectedAll)
        #expect(layout.shownCards(cards) == expectedShown)
        // The first card can't move further left.
        layout.moveCard("t3", by: -1, in: cards)
        #expect(layout.orderedCards(cards) == expectedAll)
    }

    @Test func movingInAListKeepsCardsThatArentSetUpNow() {
        var layout = UsageLayout()
        layout.cardOrder = ["antigravity", "t3", "claude"]
        // Antigravity isn't set up now; it keeps a place for when it's back.
        layout.moveCards(["t3", "claude"], fromOffsets: IndexSet(integer: 1), toOffset: 0)
        let expected = ["claude", "t3", "antigravity"]
        #expect(layout.cardOrder == expected)
    }

    @Test func movingALimitSavesTheCardsOrder() {
        var layout = UsageLayout()
        let ids = [LimitID("codex", "five_hour"), LimitID("codex", "weekly"), LimitID("codex", "spark")]
        layout.moveLimit(LimitID("codex", "spark"), by: -1, in: ids)
        layout.moveLimits(ids, card: "codex", fromOffsets: IndexSet(integer: 0), toOffset: 3)
        let expected = ["spark", "weekly", "five_hour"]
        #expect(layout.limitOrder["codex"]?.map(\.key) == expected)
    }

    // MARK: Names

    @Test func renameAndBack() {
        var layout = UsageLayout()
        layout.rename("claude", to: "  Work Claude ", default: "Claude")
        #expect(layout.name(of: "claude", default: "Claude") == "Work Claude")
        layout.rename("claude", to: "", default: "Claude")
        #expect(layout.name(of: "claude", default: "Claude") == "Claude")
        layout.rename("claude", to: "Claude", default: "Claude")
        #expect(layout.names.isEmpty)
    }

    // MARK: Page columns

    @Test func smallCardsShareTheRowUnderTheLimitCardBefore() {
        let small: Set<String> = ["openrouter", "anthropic"]
        let notT3: (String) -> Bool = { $0 != "t3" }
        let standard = UsageColumn.columns(["t3", "claude", "openrouter", "anthropic", "codex"], small: small, sharesColumn: notT3)
        let expected = [UsageColumn(main: "t3"), UsageColumn(main: "claude", small: ["openrouter", "anthropic"]), UsageColumn(main: "codex")]
        #expect(standard == expected)

        let first = UsageColumn.columns(["openrouter", "t3", "anthropic"], small: small, sharesColumn: notT3)
        let expectedFirst = [UsageColumn(main: nil, small: ["openrouter"]), UsageColumn(main: "t3"), UsageColumn(main: nil, small: ["anthropic"])]
        #expect(first == expectedFirst)
    }

    // MARK: Through the service

    private func service(_ storage: WidgetStorage) -> AIUsageService {
        AIUsageService(storage: storage, island: Island(), t3URL: URL(filePath: "/nonexistent"), providers: [])
    }

    @Test func aHiddenLimitANewOrderAndANameSurviveARelaunch() throws {
        let storage = try storage()
        let first = service(storage)
        first.setShowsLimit(false, LimitID("claude", "seven_day_opus"))
        first.moveCard("openrouter", by: -1)
        first.rename("claude", to: "Work")
        first.setShowsCard(false, "t3")

        let again = service(storage)
        #expect(!again.layout.isVisible(LimitID("claude", "seven_day_opus")))
        let expected = ["claude", "openrouter", "anthropic"]
        #expect(again.shownCards == expected)
        #expect(again.name(of: "claude") == "Work")
        #expect(again.name(of: "openrouter") == "OpenRouter")
    }

    @Test func toolCardsHiddenBeforeTheLayoutStayHidden() throws {
        let storage = try storage()
        storage.encode(["codex"], for: "hiddenPlans")
        #expect(!service(storage).layout.showsCard("codex"))
    }

    // MARK: Notices

    @Test func hiddenLimitsNeverPop() {
        var settings = PlanNoticeSettings()
        settings.ranOut = true
        settings.lowBalance = true
        var layout = UsageLayout()
        layout.setShowsLimit(false, LimitID("codex", "weekly"))
        let old = read([limit("five_hour", 50), limit("weekly", 50)])
        let new = read([limit("five_hour", 100), limit("weekly", 100)])
        let expected: [PlanNotice] = [.ranOut(limit: "five_hour")]
        var memory = NoticeMemory()
        #expect(PlanNotice.notices(from: old, to: new, settings: settings, layout: layout, memory: &memory) == expected)

        layout.setShowsCard(false, "openrouter")
        let dollars = { PlanBalance(id: LimitID("openrouter", "balance"), amount: $0, unit: .dollars) }
        #expect(PlanNotice.notices(from: read([], [dollars(2)]), to: read([], [dollars(0.5)]), settings: settings, layout: layout, memory: &memory).isEmpty)
    }
}
