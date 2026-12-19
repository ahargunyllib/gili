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
        #expect(usage.balance == PlanBalance(amount: 12.5, isDollars: false))
    }

    @Test func codexWithoutCreditsOrSecondWindow() throws {
        let json = #"{"plan_type":"free","rate_limit":{"primary_window":{"used_percent":3,"limit_window_seconds":2592000,"reset_at":1}},"credits":{"has_credits":false,"balance":null}}"#
        let usage = try CodexPlan.parse(Data(json.utf8))
        #expect(usage.limits.map(\.title) == ["Monthly"])
        #expect(usage.balance == nil)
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
    }

    // MARK: Notices

    private func limit(_ percent: Double, id: String = "week") -> PlanLimit {
        PlanLimit(id: id, title: "Weekly", percent: percent)
    }

    @Test func noticesAreOffByDefault() {
        let notices = PlanNotice.notices(from: ([limit(70)], nil), to: ([limit(100)], nil), settings: PlanNoticeSettings())
        #expect(notices.isEmpty)
    }

    @Test func nearlyUsedPopsOnceWhenTheLineIsCrossed() {
        var settings = PlanNoticeSettings()
        settings.nearlyUsed = true
        settings.threshold = 80
        #expect(PlanNotice.notices(from: ([limit(79)], nil), to: ([limit(81)], nil), settings: settings) == [.nearlyUsed(limit: "Weekly", percent: 81)])
        #expect(PlanNotice.notices(from: ([limit(81)], nil), to: ([limit(85)], nil), settings: settings).isEmpty)
        #expect(PlanNotice.notices(from: nil, to: ([limit(90)], nil), settings: settings).isEmpty)
    }

    @Test func ranOutAndBack() {
        var settings = PlanNoticeSettings()
        settings.nearlyUsed = true
        settings.ranOut = true
        settings.backAfterReset = true
        // Running out wins over "nearly used" on a jump past both lines.
        #expect(PlanNotice.notices(from: ([limit(50)], nil), to: ([limit(100)], nil), settings: settings) == [.ranOut(limit: "Weekly")])
        #expect(PlanNotice.notices(from: ([limit(100)], nil), to: ([limit(0)], nil), settings: settings) == [.back(limit: "Weekly")])
    }

    @Test func lowBalanceOnlyForDollars() {
        var settings = PlanNoticeSettings()
        settings.lowBalance = true
        let dollars = { PlanBalance(amount: $0, isDollars: true) }
        #expect(PlanNotice.notices(from: ([], dollars(1.5)), to: ([], dollars(0.8)), settings: settings) == [.lowBalance(amount: 0.8)])
        #expect(PlanNotice.notices(from: ([], dollars(0.8)), to: ([], dollars(0.5)), settings: settings).isEmpty)
        let credits = PlanBalance(amount: 0.5, isDollars: false)
        #expect(PlanNotice.notices(from: ([], PlanBalance(amount: 3, isDollars: false)), to: ([], credits), settings: settings).isEmpty)
    }

    @Test func noticeSettingsAreSaved() throws {
        let defaults = try #require(UserDefaults(suiteName: "gili-plan-\(UUID().uuidString)"))
        let storage = WidgetStorage(widgetID: "aiusage", defaults: defaults)
        let service = AIUsageService(storage: storage, island: Island(), t3URL: URL(filePath: "/nonexistent"))
        #expect(!service.notices.anyOn)
        service.notices.ranOut = true
        service.setShowsPlan(false, id: "codex")
        let again = AIUsageService(storage: storage, island: Island(), t3URL: URL(filePath: "/nonexistent"))
        #expect(again.notices.ranOut)
        #expect(again.hiddenPlans == ["codex"])
    }
}
