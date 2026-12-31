import Foundation
import Testing
@testable import Gili

struct OpenRouterTests {
    @Test func balanceIsCreditsMinusUsage() throws {
        let data = Data(#"{"data":{"total_credits":100.5,"total_usage":25.75}}"#.utf8)
        let credits = try #require(OpenRouterCredits.parse(data, fetchedAt: .now))
        #expect(credits.balance == 74.75)
    }

    @Test func integersAlsoParse() throws {
        let data = Data(#"{"data":{"total_credits":20,"total_usage":0}}"#.utf8)
        #expect(try #require(OpenRouterCredits.parse(data, fetchedAt: .now)).balance == 20)
    }

    @Test func mapsToOneDollarBalance() throws {
        let data = Data(#"{"data":{"total_credits":100.5,"total_usage":25.75}}"#.utf8)
        let usage = try #require(OpenRouterCredits.parse(data, fetchedAt: Date(timeIntervalSince1970: 7))).usage
        #expect(usage.balances == [PlanBalance(id: LimitID("openrouter", "balance"), amount: 74.75, unit: .dollars, total: 100.5)])
        #expect(usage.limits.isEmpty)
        #expect(usage.history.isEmpty)
        #expect(usage.plan == nil)
        #expect(usage.fetchedAt == Date(timeIntervalSince1970: 7))
    }

    @Test func oldCacheStillLoads() throws {
        let defaults = try #require(UserDefaults(suiteName: "gili-openrouter-\(UUID().uuidString)"))
        defaults.set(Data(#"{"totalCredits":20,"totalUsage":7.5,"fetchedAt":800000000}"#.utf8), forKey: "aiusage.openRouterCredits")
        defaults.set(Data(#"{"monthUsd":42.18,"fetchedAt":800000000}"#.utf8), forKey: "aiusage.anthropicSpend")
        defaults.set(Data(#"{"plan":"Plus","limits":[{"id":"primary_window","title":"5-hour","percent":21}],"balance":{"amount":3,"isDollars":false},"fetchedAt":800000000}"#.utf8), forKey: "aiusage.plan.codex")
        let service = AIUsageService(storage: WidgetStorage(widgetID: "aiusage", defaults: defaults), island: Island(), t3URL: URL(filePath: "/nonexistent"))
        #expect(service.openRouter.value?.balances.first?.amount == 12.5)
        #expect(service.anthropic.value?.history(.thisMonth)?.cost == 42.18)
        let codex = try #require(service.plans["codex"]?.value)
        #expect(codex.plan == "Plus")
        #expect(codex.limits.map(\.id.description) == ["codex.primary_window"])
        #expect(codex.balances == [PlanBalance(id: LimitID("codex", "credits"), amount: 3, unit: .count("credits"))])
    }

    @Test func otherShapesAreNil() {
        #expect(OpenRouterCredits.parse(Data(#"{"error":{"code":403}}"#.utf8), fetchedAt: .now) == nil)
    }

    @Test func statusCodesMapToFailures() {
        #expect(APIRequest.failure(status: 401, service: "X") == .rejected)
        #expect(APIRequest.failure(status: 403, service: "X") == .rejected)
        #expect(APIRequest.failure(status: 429, service: "X") == .rateLimited)
        #expect(APIRequest.failure(status: 500, service: "X") == .failed("X answered 500."))
    }

    @Test func rejectedKeyNamesTheKeyKind() {
        #expect(AIUsageService.message(for: .rejected, keyKind: "management key") == "The key was refused. It must be a management key.")
    }
}
