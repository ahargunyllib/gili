import Foundation
import Testing
@testable import Gili

struct AnthropicSpendTests {
    @Test func sumsCentsAcrossDays() throws {
        let data = Data("""
        {"data":[
          {"starting_at":"2026-12-01T00:00:00Z","ending_at":"2026-12-02T00:00:00Z","results":[{"amount":"123.45","currency":"USD"},{"amount":"76.55","currency":"USD"}]},
          {"starting_at":"2026-12-02T00:00:00Z","ending_at":"2026-12-03T00:00:00Z","results":[{"amount":"1000","currency":"USD"}]},
          {"starting_at":"2026-12-03T00:00:00Z","ending_at":"2026-12-04T00:00:00Z","results":[]}
        ],"has_more":false,"next_page":null}
        """.utf8)
        let spend = try #require(AnthropicSpend.parse(data, fetchedAt: .now))
        #expect(abs(spend.monthUsd - 12) < 0.0001)
        #expect(spend.through == ISO8601DateFormatter().date(from: "2026-12-03T00:00:00Z"))
    }

    @Test func mapsToThisMonthsHistoryRow() throws {
        let spend = AnthropicSpend(monthUsd: 12, through: Date(timeIntervalSince1970: 3), fetchedAt: Date(timeIntervalSince1970: 7))
        let usage = spend.usage
        #expect(usage.history == [UsageHistoryRow(period: .thisMonth, cost: 12, through: Date(timeIntervalSince1970: 3))])
        #expect(usage.history(.thisMonth)?.cost == 12)
        #expect(usage.history(.today) == nil)
        // Spend has no cap and no reset, so it is no limit, and it never pops.
        #expect(usage.limits.isEmpty)
        #expect(usage.balances.isEmpty)
        #expect(usage.fetchedAt == Date(timeIntervalSince1970: 7))
    }

    @Test func emptyMonthIsZero() throws {
        let spend = try #require(AnthropicSpend.parse(Data(#"{"data":[],"has_more":false}"#.utf8), fetchedAt: .now))
        #expect(spend.monthUsd == 0)
        #expect(spend.through == nil)
    }

    @Test func otherShapesAreNil() {
        #expect(AnthropicSpend.parse(Data(#"{"type":"error"}"#.utf8), fetchedAt: .now) == nil)
    }

    @Test func requestStartsAtTheUTCMonth() throws {
        // 06:00 on 1 December in Jakarta is still 30 November in UTC.
        let now = ISO8601DateFormatter().date(from: "2026-11-30T23:00:00Z")!
        let request = AnthropicSpendClient.request(key: "sk-ant-admin01-test", now: now)
        let items = try #require(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.first { $0.name == "starting_at" }?.value == "2026-11-01T00:00:00Z")
        #expect(items.first { $0.name == "limit" }?.value == "31")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "sk-ant-admin01-test")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
    }
}
