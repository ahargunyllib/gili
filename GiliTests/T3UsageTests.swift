import Foundation
import Testing
@testable import Gili

struct T3UsageTests {
    private static func bucket(_ day: String, _ model: String, cost: Double, output: Int = 100) -> String {
        """
        {"day":"\(day)","provider":"claude","model":"\(model)","sourcePath":"/x",
         "totals":{"uncachedInputTokens":10,"cachedInputTokens":1000,"cacheCreationTokens":50,"outputTokens":\(output),"reasoningTokens":0},
         "costUsd":\(cost),"records":1,"sessions":1}
        """
    }

    private static func file(
        contract: Int = 6, readAt: String = "2026-12-12T03:00:00.000Z", sinceDay: String = "2026-11-13", buckets: [String]
    ) -> Data {
        Data("""
        {"version":1,"contractVersion":\(contract),"entries":[{"key":"k","summary":{
          "contractVersion":\(contract),"readAt":"\(readAt)","timeZone":"Asia/Jakarta",
          "sinceDay":"\(sinceDay)","untilDay":"2026-12-12","buckets":[\(buckets.joined(separator: ","))]}}]}
        """.utf8)
    }

    /// Saturday 12 December 2026, 10:00 in Jakarta.
    private let now = ISO8601DateFormatter().date(from: "2026-12-12T03:00:00Z")!

    @Test func sumsTodayWeekAndMonth() throws {
        let data = Self.file(buckets: [
            Self.bucket("2026-12-12", "opus", cost: 5),
            Self.bucket("2026-12-12", "haiku", cost: 1),
            Self.bucket("2026-12-07", "opus", cost: 10), // Monday: this week
            Self.bucket("2026-12-06", "opus", cost: 20), // Sunday: last week, this month
            Self.bucket("2026-11-30", "opus", cost: 40), // last month
        ])
        let report = T3UsageReport(try T3Usage.parse(data), now: now)
        #expect(report.todayUsd == 6)
        #expect(report.weekUsd == 16)
        #expect(report.monthUsd == 36)
        #expect(report.todayTokens == 2 * 1160)
        #expect(report.models.map(\.model) == ["opus", "haiku"])
        #expect(report.models.first?.costUsd == 35)
    }

    @Test func historyRowsCarryEachModelForTheDetails() throws {
        let data = Self.file(buckets: [
            Self.bucket("2026-12-12", "opus", cost: 5),
            Self.bucket("2026-12-12", "haiku", cost: 1),
            Self.bucket("2026-12-07", "opus", cost: 10),
            Self.bucket("2026-12-06", "opus", cost: 20),
        ])
        let report = T3UsageReport(try T3Usage.parse(data), now: now)
        let periods: [UsageHistoryRow.Period] = [.today, .thisWeek, .thisMonth]
        #expect(report.history.map(\.period) == periods)
        let week = try #require(report.history.first { $0.period == .thisWeek })
        let weekCost: Double? = 16
        #expect(week.cost == weekCost)
        #expect(week.rankedBy == .cost)
        let top = week.topModels().map(\.model)
        #expect(top == ["opus", "haiku"])
        let opus = try #require(week.topModels().first)
        let opusCost: Double? = 15
        let opusTokens: Int? = 2 * 1160
        #expect(opus.cost == opusCost)
        #expect(opus.tokens == opusTokens)
    }

    @Test func monthSaysSinceWhenTheWindowMissesThe1st() throws {
        // On 31 December, a 30-day window starts on 2 December.
        let lastDay = ISO8601DateFormatter().date(from: "2026-12-31T03:00:00Z")!
        let late = T3UsageReport(try T3Usage.parse(Self.file(sinceDay: "2026-12-02", buckets: [])), now: lastDay)
        #expect(late.monthSince != nil)
        #expect(late.monthLabel.hasPrefix("Since "))
        #expect(late.monthLabel.contains("2"))

        // On 12 December, the window reaches back into November.
        let normal = T3UsageReport(try T3Usage.parse(Self.file(buckets: [])), now: now)
        #expect(normal.monthSince == nil)
        #expect(normal.monthLabel == "This month")
    }

    @Test func thirtyDaysEndingToday() throws {
        let data = Self.file(buckets: [Self.bucket("2026-12-12", "opus", cost: 3), Self.bucket("2026-11-13", "opus", cost: 2)])
        let report = T3UsageReport(try T3Usage.parse(data), now: now)
        #expect(report.days.count == 30)
        #expect(report.days.last?.costUsd == 3)
        #expect(report.days.first?.costUsd == 2)
        #expect(report.days.dropFirst().dropLast().allSatisfy { $0.costUsd == 0 })
    }

    @Test func dayBoundaryUsesJakartaTime() throws {
        // 23:30 UTC on 11 December is 06:30 on 12 December in Jakarta.
        let lateUTC = ISO8601DateFormatter().date(from: "2026-12-11T23:30:00Z")!
        let data = Self.file(buckets: [Self.bucket("2026-12-12", "opus", cost: 4), Self.bucket("2026-12-11", "opus", cost: 9)])
        #expect(T3UsageReport(try T3Usage.parse(data), now: lateUTC).todayUsd == 4)
    }

    @Test func otherContractVersionIsFormatChanged() {
        #expect(throws: T3Usage.Failure.formatChanged) {
            try T3Usage.parse(Self.file(contract: 7, buckets: []))
        }
        #expect(throws: T3Usage.Failure.formatChanged) {
            try T3Usage.parse(Data(#"{"entries":"nope"}"#.utf8))
        }
    }

    @Test func missingFile() {
        #expect(throws: T3Usage.Failure.missing) {
            try T3Usage.read(from: URL(filePath: "/nonexistent/usage.json"))
        }
    }

    @Test func formatsMoneyAndTokens() {
        #expect(UsageFormat.usd(12.346) == "$12.35")
        #expect(UsageFormat.tokens(1_234_567) == "1.23M")
        #expect(UsageFormat.tokens(950) == "950")
    }
}
