import Foundation
import Testing
@testable import Gili

struct PlanUsageTests {
    @Test func parsesCodexUsage() throws {
        let json = """
        {"plan_type":"plus","rate_limit":{"allowed":true,"limit_reached":false,
          "primary_window":{"used_percent":18,"limit_window_seconds":18000,"reset_after_seconds":3600,"reset_at":1799303334},
          "secondary_window":{"used_percent":42.5,"limit_window_seconds":604800,"reset_after_seconds":86400}},
         "credits":{"has_credits":true,"unlimited":false,"balance":"12.5"}}
        """
        let now = Date(timeIntervalSince1970: 1_000)
        let usage = try CodexPlan.parse(Data(json.utf8), now: now)
        #expect(usage.plan == "Plus")
        #expect(usage.limits.map(\.title) == ["5-hour", "Weekly"])
        #expect(usage.limits.map(\.percent) == [18, 42.5])
        #expect(usage.limits[0].resetsAt == Date(timeIntervalSince1970: 1799303334))
        #expect(usage.limits[1].resetsAt == now.addingTimeInterval(86400))
        #expect(usage.balances == [PlanBalance(id: LimitID("codex", "credits"), amount: 12.5, unit: .count("credits"))])
        #expect(usage.balances.first?.label.hasSuffix(" credits") == true)
    }

    @Test func codexLimitsHaveStableIdsAndWindows() throws {
        let json = #"{"rate_limit":{"primary_window":{"used_percent":18,"limit_window_seconds":18000},"secondary_window":{"used_percent":40,"limit_window_seconds":604800}}}"#
        let usage = try CodexPlan.parse(Data(json.utf8))
        #expect(usage.limits.map(\.id.description) == ["codex.primary_window", "codex.secondary_window"])
        #expect(usage.limits.map(\.window) == [18000, 604800])
        #expect(usage.limits.allSatisfy { $0.unit == .percent && $0.cap == nil })
        #expect(usage.history.isEmpty)
    }

    @Test func codexWithoutCreditsOrSecondWindow() throws {
        let json = #"{"plan_type":"free","rate_limit":{"primary_window":{"used_percent":3,"limit_window_seconds":2592000,"reset_at":1}},"credits":{"has_credits":false,"balance":null}}"#
        let usage = try CodexPlan.parse(Data(json.utf8))
        #expect(usage.limits.map(\.title) == ["Monthly"])
        #expect(usage.balances.isEmpty)
    }

    @Test func readsCodexCredentials() {
        let json = #"{"tokens":{"access_token":"abc","account_id":"acct","refresh_token":"r"}}"#
        let credentials = CodexPlan.credentials(from: Data(json.utf8))
        #expect(credentials?.token == "abc")
        #expect(credentials?.account == "acct")
        #expect(CodexPlan.credentials(from: Data("{}".utf8)) == nil)
    }

    @Test func windowTitles() {
        #expect(PlanLimit.title(forWindow: 5 * 3600) == "5-hour")
        #expect(PlanLimit.title(forWindow: 7 * 86400) == "Weekly")
        #expect(PlanLimit.title(forWindow: 30 * 86400) == "Monthly")
        #expect(PlanLimit.title(forWindow: 3 * 86400) == "3-day")
    }

    @Test func findsTheAntigravityServer() {
        let ps = """
          101 /usr/libexec/something
          202 /Applications/Antigravity.app/Contents/Resources/app/extensions/antigravity/bin/language_server_macos_arm --csrf_token tok-123 --extension_server_port 5000
        """
        #expect(AntigravityPlan.server(fromProcessList: ps) == AntigravityPlan.Server(pid: 202, token: "tok-123"))
        #expect(AntigravityPlan.server(fromProcessList: "1 /sbin/launchd") == nil)
        let lsof = """
        COMMAND   PID USER   FD   TYPE DEVICE SIZE/OFF NODE NAME
        language_ 202 me   12u  IPv4 0x1      0t0  TCP 127.0.0.1:53111 (LISTEN)
        language_ 202 me   13u  IPv4 0x2      0t0  TCP 127.0.0.1:53112 (LISTEN)
        """
        #expect(AntigravityPlan.ports(fromLsof: lsof) == [53111, 53112])
    }

    @Test func parsesAntigravityQuotas() throws {
        let json = """
        {"userStatus":{"planStatus":{"planInfo":{"planName":"Pro"}},
         "cascadeModelConfigData":{"clientModelConfigs":[
           {"label":"Gemini 3 Pro","quotaInfo":{"remainingFraction":0.25,"resetTime":"2026-12-20T00:00:00Z"}},
           {"label":"No quota"}]}}}
        """
        let usage = try AntigravityPlan.parse(Data(json.utf8))
        #expect(usage.plan == "Pro")
        #expect(usage.limits.map(\.title) == ["Gemini 3 Pro"])
        #expect(usage.limits.first?.percent == 75)
        #expect(usage.limits.first?.resetsAt != nil)
        #expect(usage.limits.first?.id.description == "antigravity.Gemini 3 Pro")
        #expect(usage.limits.first?.window == nil)
    }

    // MARK: Shared model

    @Test func percentIsUsedOverCap() {
        let id = LimitID("x", "y")
        #expect(PlanLimit(id: id, title: "A", percent: 42.5).percent == 42.5)
        #expect(PlanLimit(id: id, title: "Extra", unit: .dollars, used: 25, cap: 100, resetsAt: nil, window: nil).percent == 25)
        #expect(PlanLimit(id: id, title: "Spend", unit: .dollars, used: 25, cap: nil, resetsAt: nil, window: nil).percent == nil)
        #expect(PlanLimit(id: id, title: "Credits", unit: .count("credits"), used: 3, cap: 0, resetsAt: nil, window: nil).percent == nil)
    }

    @Test func limitIdsReadProviderDotKey() {
        #expect(LimitID("claude", "five_hour").description == "claude.five_hour")
        #expect(LimitID("claude", "five_hour") == LimitID("claude", "five_hour"))
        #expect(LimitID("claude", "five_hour") != LimitID("codex", "five_hour"))
    }

    @Test func usageSurvivesSaving() throws {
        let usage = PlanUsage(
            plan: "Plus",
            limits: [PlanLimit(id: LimitID("codex", "primary_window"), title: "5-hour", percent: 18, resetsAt: Date(timeIntervalSince1970: 5), window: 18000)],
            balances: [PlanBalance(id: LimitID("codex", "credits"), amount: 2, unit: .count("credits"))],
            history: [UsageHistoryRow(period: .thisMonth, cost: 4.5, tokens: 1200)],
            fetchedAt: Date(timeIntervalSince1970: 10)
        )
        let again = try JSONDecoder().decode(PlanUsage.self, from: JSONEncoder().encode(usage))
        #expect(again == usage)
    }

    // MARK: Notices

    private func limit(_ percent: Double, id: String = "week") -> PlanLimit {
        PlanLimit(id: LimitID("tool", id), title: "Weekly", percent: percent)
    }

    private func read(_ limits: [PlanLimit] = [], _ balances: [PlanBalance] = []) -> PlanUsage {
        PlanUsage(plan: nil, limits: limits, balances: balances, fetchedAt: .now)
    }

    @Test func noticesAreOffByDefault() {
        let notices = PlanNotice.notices(from: read([limit(70)]), to: read([limit(100)]), settings: PlanNoticeSettings())
        #expect(notices.isEmpty)
    }

    @Test func nearlyUsedPopsOnceWhenTheLineIsCrossed() {
        var settings = PlanNoticeSettings()
        settings.nearlyUsed = true
        settings.threshold = 80
        #expect(PlanNotice.notices(from: read([limit(79)]), to: read([limit(81)]), settings: settings) == [.nearlyUsed(limit: "Weekly", percent: 81)])
        #expect(PlanNotice.notices(from: read([limit(81)]), to: read([limit(85)]), settings: settings).isEmpty)
        #expect(PlanNotice.notices(from: nil, to: read([limit(90)]), settings: settings).isEmpty)
    }

    @Test func ranOutAndBack() {
        var settings = PlanNoticeSettings()
        settings.nearlyUsed = true
        settings.ranOut = true
        settings.backAfterReset = true
        // Running out wins over "nearly used" on a jump past both lines.
        #expect(PlanNotice.notices(from: read([limit(50)]), to: read([limit(100)]), settings: settings) == [.ranOut(limit: "Weekly")])
        #expect(PlanNotice.notices(from: read([limit(100)]), to: read([limit(0)]), settings: settings) == [.back(limit: "Weekly")])
    }

    @Test func lowBalanceOnlyForDollars() {
        var settings = PlanNoticeSettings()
        settings.lowBalance = true
        let dollars = { PlanBalance(id: LimitID("openrouter", "balance"), amount: $0, unit: .dollars) }
        #expect(PlanNotice.notices(from: read([], [dollars(1.5)]), to: read([], [dollars(0.8)]), settings: settings) == [.lowBalance(amount: 0.8)])
        #expect(PlanNotice.notices(from: read([], [dollars(0.8)]), to: read([], [dollars(0.5)]), settings: settings).isEmpty)
        let credits = { PlanBalance(id: LimitID("codex", "credits"), amount: $0, unit: .count("credits")) }
        #expect(PlanNotice.notices(from: read([], [credits(3)]), to: read([], [credits(0.5)]), settings: settings).isEmpty)
    }

    @Test func limitsWithoutAPercentNeverPop() {
        var settings = PlanNoticeSettings()
        settings.ranOut = true
        let spend = { PlanLimit(id: LimitID("x", "spend"), title: "Spend", unit: .dollars, used: $0, cap: nil, resetsAt: nil, window: nil) }
        #expect(PlanNotice.notices(from: read([spend(50)]), to: read([spend(500)]), settings: settings).isEmpty)
    }

    @Test func noticesMatchLimitsById() {
        var settings = PlanNoticeSettings()
        settings.ranOut = true
        // A limit the old read didn't have never pops, even at 100%.
        #expect(PlanNotice.notices(from: read([limit(50, id: "a")]), to: read([limit(100, id: "b")]), settings: settings).isEmpty)
    }

    @Test func noticeSettingsAreSaved() throws {
        let defaults = try #require(UserDefaults(suiteName: "gili-plan-\(UUID().uuidString)"))
        let storage = WidgetStorage(widgetID: "aiusage", defaults: defaults)
        let service = AIUsageService(storage: storage, island: Island(), t3URL: URL(filePath: "/nonexistent"))
        #expect(!service.notices.anyOn)
        service.notices.ranOut = true
        service.setShowsCard(false, "codex")
        let again = AIUsageService(storage: storage, island: Island(), t3URL: URL(filePath: "/nonexistent"))
        #expect(again.notices.ranOut)
        let hidden: Set<String> = ["codex"]
        #expect(again.layout.hiddenCards == hidden)
    }
}
