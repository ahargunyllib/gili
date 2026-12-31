import Foundation

/// The OpenRouter balance: credits bought minus credits used.
nonisolated struct OpenRouterCredits: Codable, Equatable, Sendable {
    var totalCredits: Double
    var totalUsage: Double
    var fetchedAt: Date

    var balance: Double { totalCredits - totalUsage }

    /// Parses `{"data": {"total_credits": 100.5, "total_usage": 25.75}}`.
    static func parse(_ data: Data, fetchedAt: Date) -> OpenRouterCredits? {
        guard let body = OpenRouterJSON.body(data),
              let credits = OpenRouterJSON.number(body["total_credits"]),
              let usage = OpenRouterJSON.number(body["total_usage"]) else { return nil }
        return OpenRouterCredits(totalCredits: credits, totalUsage: usage, fetchedAt: fetchedAt)
    }

    /// The balance alone, as the card's `openrouter.balance`, out of the credits bought.
    var balanceItem: PlanBalance {
        PlanBalance(id: LimitID("openrouter", "balance"), amount: balance, unit: .dollars, total: totalCredits)
    }

    /// A reading with only the balance, like the cache saved before #159.
    var usage: PlanUsage {
        PlanUsage(plan: nil, limits: [], balances: [balanceItem], fetchedAt: fetchedAt)
    }
}

/// What `GET /api/v1/key` says about the key that calls it. Every key may read it, so the
/// card always has this part, whatever the key's kind.
nonisolated struct OpenRouterKey: Equatable, Sendable {
    /// A management key can't run models, so its own spend is always 0. The account's spend
    /// comes from `/keys` and `/activity`, which only a management key may read.
    var isManagement: Bool
    /// The key limit, the budget and free requests, each when OpenRouter reports one.
    var limits: [PlanLimit]
    /// A standard key's own spend today, this week and this month. Empty for a management key.
    var spend: [UsageHistoryRow]

    static let keyLimitID = LimitID("openrouter", "key_limit")
    static let budgetID = LimitID("openrouter", "budget")
    static let freeRequestsID = LimitID("openrouter", "free_requests")

    /// Nil when the answer has no `data` object.
    static func parse(_ data: Data, now: Date) -> OpenRouterKey? {
        guard let body = OpenRouterJSON.body(data) else { return nil }
        // `is_provisioning_key` is the older name for a management key.
        let isManagement = body["is_management_key"] as? Bool == true || body["is_provisioning_key"] as? Bool == true
        let limits = [keyLimit(body, now: now), budget(body, now: now), freeRequests(body, now: now)].compactMap(\.self)
        return OpenRouterKey(isManagement: isManagement, limits: limits, spend: isManagement ? [] : OpenRouterSpend.rows(summing: [body]))
    }

    /// The key's own cap in dollars, with its reset: daily, weekly, monthly or never.
    static func keyLimit(_ body: [String: Any], now: Date) -> PlanLimit? {
        guard let cap = OpenRouterJSON.number(body["limit"]), cap > 0,
              let remaining = OpenRouterJSON.number(body["limit_remaining"]) else { return nil }
        let period = OpenRouterPeriod(rawValue: body["limit_reset"] as? String ?? "")
        let interval = period?.interval(at: now)
        return PlanLimit(id: keyLimitID, title: "Key limit", unit: .dollars, used: max(0, cap - max(0, remaining)), cap: cap,
                         resetsAt: interval?.end, window: interval?.duration)
    }

    /// The budget that stops this key's requests first, like a workspace guardrail. When that
    /// budget is the key's own limit, the key limit already shows it, so it's left out.
    static func budget(_ body: [String: Any], now: Date) -> PlanLimit? {
        guard let budget = body["effective_budget"] as? [String: Any],
              budget["scope"] as? String != "key_limit",
              let cap = OpenRouterJSON.number(budget["limit_usd"]), cap > 0,
              let spend = OpenRouterJSON.number(budget["spend_usd"]) else { return nil }
        let interval = OpenRouterPeriod(rawValue: budget["reset_interval"] as? String ?? "")?.interval(at: now)
        let resetsAt = OpenRouterJSON.date(budget["resets_at"]) ?? interval?.end
        return PlanLimit(id: budgetID, title: "Budget", unit: .dollars, used: max(0, spend), cap: cap,
                         resetsAt: resetsAt, window: interval?.duration)
    }

    /// Requests to `:free` models today. The count resets at 00:00 UTC.
    static func freeRequests(_ body: [String: Any], now: Date) -> PlanLimit? {
        guard let free = body["free_model_daily_requests"] as? [String: Any],
              let cap = OpenRouterJSON.number(free["limit"]), cap > 0,
              let used = OpenRouterJSON.number(free["used"]) ?? OpenRouterJSON.number(free["remaining"]).map({ cap - $0 }) else { return nil }
        let day = OpenRouterPeriod.daily.interval(at: now)
        return PlanLimit(id: freeRequestsID, title: "Free requests", unit: .count("requests"), used: max(0, used), cap: cap,
                         resetsAt: day?.end, window: day?.duration)
    }
}

/// How often an OpenRouter limit or budget starts again. Each period is a UTC one, and weeks
/// start on Monday.
nonisolated enum OpenRouterPeriod: String, Sendable {
    case daily, weekly, monthly

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }()

    /// The UTC day, week or month that holds `now`.
    func interval(at now: Date) -> DateInterval? {
        let component: Calendar.Component = switch self {
        case .daily: .day
        case .weekly: .weekOfYear
        case .monthly: .month
        }
        return Self.calendar.dateInterval(of: component, for: now)
    }
}

/// OpenRouter's spend history rows.
nonisolated enum OpenRouterSpend {
    /// Today, this week and this month: the `usage_daily`, `usage_weekly` and `usage_monthly`
    /// of each key, added up. A standard key passes only itself; a management key passes every
    /// key `/keys` lists. Spend through your own provider keys (BYOK) isn't in these.
    static func rows(summing keys: [[String: Any]]) -> [UsageHistoryRow] {
        let fields: [(UsageHistoryRow.Period, String)] = [(.today, "usage_daily"), (.thisWeek, "usage_weekly"), (.thisMonth, "usage_monthly")]
        return fields.compactMap { period, field in
            let values = keys.map { OpenRouterJSON.number($0[field]).map { max(0, $0) } }
            return ModelUsage.sum(values).map { UsageHistoryRow(period: period, cost: $0, tokens: nil, through: nil) }
        }
    }

    /// The keys on one page of `/keys`. Nil when the answer has no `data` list.
    static func keysPage(_ data: Data) -> [[String: Any]]? {
        OpenRouterJSON.object(data)?["data"] as? [[String: Any]]
    }

    /// Yesterday and the 30 UTC days before today, from `/activity`, with cost, tokens and each
    /// model's share. `/activity` covers only finished UTC days, so it never has today.
    /// Nil when the answer or any row has a changed shape.
    static func activityRows(_ data: Data, now: Date) -> [UsageHistoryRow]? {
        guard let rows = OpenRouterJSON.object(data)?["data"] as? [[String: Any]] else { return nil }
        var days: [String: UsageDay] = [:]
        for row in rows {
            // The date may carry a time, like "2026-12-30 00:00:00".
            guard let date = row["date"] as? String, date.count >= 10, let model = row["model"] as? String else { return nil }
            let key = String(date.prefix(10))
            let prompt = OpenRouterJSON.number(row["prompt_tokens"])
            let completion = OpenRouterJSON.number(row["completion_tokens"])
            let tokens = ModelUsage.sum([prompt, completion]).map { Int($0) }
            let usage = ModelUsage(model: model, cost: OpenRouterJSON.number(row["usage"]), tokens: tokens, turns: nil)
            var day = days[key] ?? UsageDay(day: key)
            day.cost = ModelUsage.sum([day.cost, usage.cost])
            day.tokens = ModelUsage.sum([day.tokens, usage.tokens])
            day.models.append(usage)
            days[key] = day
        }
        let calendar = OpenRouterPeriod.calendar
        let today = calendar.startOfDay(for: now)
        let yesterday = UsageHistoryRow.dayKey(calendar.date(byAdding: .day, value: -1, to: today) ?? today, in: calendar)
        let first = UsageHistoryRow.dayKey(calendar.date(byAdding: .day, value: -30, to: today) ?? today, in: calendar)
        let all = Array(days.values)
        return [
            .summing(all, period: .yesterday, from: yesterday, through: yesterday),
            .summing(all, period: .last30Days, from: first, through: yesterday),
        ]
    }

    /// Rows in the card's order: today, yesterday, this week, this month, 30 days.
    static func ordered(_ rows: [UsageHistoryRow]) -> [UsageHistoryRow] {
        let order = UsageHistoryRow.Period.allCases
        return rows.sorted { (order.firstIndex(of: $0.period) ?? 0) < (order.firstIndex(of: $1.period) ?? 0) }
    }
}

/// What the card's main read found: the reading, and whether the key may read the history.
nonisolated struct OpenRouterReading: Equatable, Sendable {
    var usage: PlanUsage
    var isManagement: Bool
}

/// Reads OpenRouter with the key I typed, read-only. Any key reads `/key` (limits, and a
/// standard key's own spend). A management key also reads the balance, and hourly the whole
/// account's spend history. What a key may not read is left out quietly.
nonisolated struct OpenRouterClient: Sendable {
    /// The Keychain account for the key, under the service `Gili`. It keeps its first name, so
    /// a key saved before #159 is still found, though any OpenRouter key works now.
    static let keyAccount = "openrouter-management-key"
    static let base = "https://openrouter.ai/api/v1/"
    /// Bounds the `/keys` page loop, should OpenRouter ever ignore `offset`.
    static let maxKeyPages = 20

    typealias Send = @Sendable (URLRequest) async throws(APIFailure) -> (Data, Int)

    /// Sends one request. Tests pass saved answers.
    var send: Send = { (request: URLRequest) async throws(APIFailure) -> (Data, Int) in
        try await APIRequest.send(request, session: .shared)
    }

    /// The card's main read: `/key`, then `/credits` for the balance. A key refused the
    /// credits (a standard key in an organization) just has no balance.
    func fetch(key: String, now: Date = .now) async throws(APIFailure) -> OpenRouterReading {
        guard let info = OpenRouterKey.parse(try await get("key", key: key), now: now) else { throw Self.formatChanged }
        var balances: [PlanBalance] = []
        let (data, status) = try await send(request("credits", key: key))
        switch status {
        case 200:
            guard let credits = OpenRouterCredits.parse(data, fetchedAt: now) else { throw Self.formatChanged }
            balances = [credits.balanceItem]
        case 401, 403:
            break
        default:
            throw APIRequest.failure(status: status, service: "OpenRouter")
        }
        let usage = PlanUsage(plan: nil, limits: info.limits, balances: balances, history: info.spend, fetchedAt: now)
        return OpenRouterReading(usage: usage, isManagement: info.isManagement)
    }

    /// A management key's history: today, this week and this month added up over every key
    /// `/keys` lists, disabled and expired ones too, then yesterday and 30 days from `/activity`.
    func fetchHistory(key: String, now: Date = .now) async throws(APIFailure) -> [UsageHistoryRow] {
        var keys: [[String: Any]] = []
        for _ in 0..<Self.maxKeyPages {
            let path = "keys?include_disabled=true&include_expired=true&offset=\(keys.count)"
            guard let page = OpenRouterSpend.keysPage(try await get(path, key: key)) else { throw Self.formatChanged }
            if page.isEmpty { break }
            keys += page
        }
        guard let past = OpenRouterSpend.activityRows(try await get("activity", key: key), now: now) else { throw Self.formatChanged }
        return OpenRouterSpend.ordered(OpenRouterSpend.rows(summing: keys) + past)
    }

    private static let formatChanged = APIFailure.failed("The OpenRouter format changed.")

    private func request(_ path: String, key: String) -> URLRequest {
        var request = URLRequest(url: URL(string: Self.base + path)!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        return request
    }

    private func get(_ path: String, key: String) async throws(APIFailure) -> Data {
        let (data, status) = try await send(request(path, key: key))
        guard status == 200 else { throw APIRequest.failure(status: status, service: "OpenRouter") }
        return data
    }
}

/// Small JSON helpers for OpenRouter's `{"data": …}` answers.
nonisolated enum OpenRouterJSON {
    static func object(_ data: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// The `data` object.
    static func body(_ data: Data) -> [String: Any]? {
        object(data)?["data"] as? [String: Any]
    }

    static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }

    /// An ISO 8601 time, with or without fractional seconds.
    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text)) ?? (try? Date.ISO8601FormatStyle().parse(text))
    }
}

/// Why a keyed API card has no fresh value.
nonisolated enum APIFailure: Error, Equatable {
    case noKey
    /// 401 or 403: the key is wrong, revoked, or the wrong kind.
    case rejected
    case rateLimited
    /// No answer: offline, or the service is down. No added wait.
    case offline
    case failed(String)
}

/// Shared plumbing for the keyed API cards.
nonisolated enum APIRequest {
    static func send(_ request: URLRequest, session: URLSession) async throws(APIFailure) -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            throw .offline
        }
    }

    static func failure(status: Int, service: String) -> APIFailure {
        switch status {
        case 401, 403: .rejected
        case 429: .rateLimited
        default: .failed("\(service) answered \(status).")
        }
    }
}
