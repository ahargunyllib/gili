import Foundation

/// Anthropic Console spend for this month, from the Admin API cost report.
/// Anthropic has no public balance endpoint, so the card shows spend only (see issue #23).
nonisolated struct AnthropicSpend: Codable, Equatable, Sendable {
    var monthUsd: Double
    /// The end of the newest day in the report. A day appears only after it ends in UTC.
    var through: Date?
    var fetchedAt: Date

    /// Sums `data[].results[].amount`, a decimal string in cents, for USD results.
    static func parse(_ data: Data, fetchedAt: Date) -> AnthropicSpend? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let buckets = object["data"] as? [[String: Any]] else { return nil }
        var cents = 0.0
        var through: Date?
        for bucket in buckets {
            let results = bucket["results"] as? [[String: Any]] ?? []
            for result in results where (result["currency"] as? String ?? "USD") == "USD" {
                if let text = result["amount"] as? String, let amount = Double(text) {
                    cents += amount
                } else if let amount = (result["amount"] as? NSNumber)?.doubleValue {
                    cents += amount
                }
            }
            if !results.isEmpty, let end = (bucket["ending_at"] as? String).flatMap(ClaudeLimits.parseDate) {
                through = max(through ?? end, end)
            }
        }
        return AnthropicSpend(monthUsd: cents / 100, through: through, fetchedAt: fetchedAt)
    }

    /// The card's reading: no limits, and this month's spend as a history row. The spend has no
    /// cap and no reset, so it isn't a limit, and it never pops a notice.
    var usage: PlanUsage {
        PlanUsage(
            plan: nil,
            limits: [],
            history: [UsageHistoryRow(period: .thisMonth, cost: monthUsd, through: through)],
            fetchedAt: fetchedAt
        )
    }

    /// 00:00 UTC on the 1st of the month that `now` is in, in UTC.
    static func monthStart(for now: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.dateInterval(of: .month, for: now)?.start ?? now
    }
}

/// Calls `GET /v1/organizations/cost_report` with an Admin key (`sk-ant-admin…`).
nonisolated struct AnthropicSpendClient: Sendable {
    /// The Keychain account for the key, under the service `Gili`.
    static let keyAccount = "anthropic-admin-key"

    var session: URLSession = .shared

    static func request(key: String, now: Date) -> URLRequest {
        var components = URLComponents(string: "https://api.anthropic.com/v1/organizations/cost_report")!
        components.queryItems = [
            URLQueryItem(name: "starting_at", value: AnthropicSpend.monthStart(for: now).formatted(.iso8601)),
            URLQueryItem(name: "bucket_width", value: "1d"),
            URLQueryItem(name: "limit", value: "31"),
        ]
        var request = URLRequest(url: components.url!)
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.timeoutInterval = 20
        return request
    }

    func fetch(key: String, now: Date = .now) async throws(APIFailure) -> PlanUsage {
        let (data, status) = try await APIRequest.send(Self.request(key: key, now: now), session: session)
        guard status == 200 else { throw APIRequest.failure(status: status, service: "Anthropic") }
        guard let spend = AnthropicSpend.parse(data, fetchedAt: now) else { throw .failed("The Anthropic format changed.") }
        return spend.usage
    }
}
