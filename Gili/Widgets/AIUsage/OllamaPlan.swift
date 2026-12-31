import Foundation

/// Ollama's cloud plan, from an API key: the session, weekly and monthly windows the plan has,
/// purchased credits, the plan's name, and usage per UTC day. Ollama doesn't document these
/// endpoints; the shapes follow what ollama.com answers today.
nonisolated struct OllamaPlan: PlanProvider {
    let id = "ollama"
    let title = "Ollama"
    var send: PlanHTTP.Send = PlanHTTP.live

    static let key = PlanKeyField(account: "ollama-api-key", title: "Ollama API key", help: "From ollama.com › Settings › Keys.")
    static let host = URL(string: "https://ollama.com")!
    let setup = PlanSetup.typedKey([Self.key])
    let historyNote: String? = "UTC days. Cost is what the requests are worth, whether the plan or credits paid."

    func fetch(keys: PlanKeys) async throws(PlanFailure) -> PlanUsage {
        try Self.parse(try await get("api/balance", keys: keys))
    }

    /// `POST /api/me` only reads the account; it names the plan.
    func fetchPlan(keys: PlanKeys) async throws(PlanFailure) -> String? {
        Self.plan(try await get("api/me", keys: keys, method: "POST"))
    }

    func fetchHistory(keys: PlanKeys, now: Date) async throws(PlanFailure) -> [UsageHistoryRow]? {
        let url = Self.host.appending(path: "api/usage").appending(queryItems: [
            URLQueryItem(name: "range", value: "30d"), URLQueryItem(name: "group_by", value: "model"),
        ])
        return try Self.parseHistory(try await PlanHTTP.keyed(url, key: keys.value(Self.key), service: title, send: send).data, now: now)
    }

    private func get(_ path: String, keys: PlanKeys, method: String = "GET") async throws(PlanFailure) -> Data {
        try await PlanHTTP.keyed(Self.host.appending(path: path), key: keys.value(Self.key), service: title, method: method, send: send).data
    }

    /// Reads `included.session` and `included.weekly` (`remaining_percent`, `resets_at`), the
    /// monthly dollar allowance (`allowance_usd`, `balance_usd`, `period`), and `purchased.balance_usd`.
    static func parse(_ data: Data, now: Date = .now) throws(PlanFailure) -> PlanUsage {
        let object = try PlanHTTP.object(data, service: "Ollama")
        guard let included = object["included"] as? [String: Any] else { throw .failed("Ollama format changed.") }
        var limits: [PlanLimit] = []
        for (key, title, window) in [("session", "Session", 5 * 3600.0), ("weekly", "Weekly", 7 * 86_400.0)] {
            guard let entry = included[key] as? [String: Any], let left = PlanHTTP.number(entry["remaining_percent"]) else { continue }
            let resetsAt = PlanHTTP.date(entry["resets_at"])
            limits.append(PlanLimit(id: LimitID("ollama", key), title: title, percent: PlanHTTP.percent(100 - left),
                                    resetsAt: resetsAt, window: resetsAt == nil ? nil : window))
        }
        if let allowance = PlanHTTP.number(included["allowance_usd"]), allowance > 0,
           let balance = PlanHTTP.number(included["balance_usd"]) {
            let period = included["period"] as? [String: Any]
            let from = PlanHTTP.date(period?["from"])
            let until = PlanHTTP.date(period?["until"])
            let window = from.flatMap { from in until.map { $0.timeIntervalSince(from) } }.flatMap { $0 > 0 ? $0 : nil }
            limits.append(PlanLimit(id: LimitID("ollama", "monthly"), title: "Monthly", unit: .dollars,
                                    used: min(allowance, max(0, allowance - balance)), cap: allowance, resetsAt: until, window: window))
        }
        var balances: [PlanBalance] = []
        if let purchased = (object["purchased"] as? [String: Any]).flatMap({ PlanHTTP.number($0["balance_usd"]) }) {
            balances.append(PlanBalance(id: LimitID("ollama", "credits"), amount: max(0, purchased), unit: .dollars))
        }
        return PlanUsage(plan: nil, limits: limits, balances: balances, fetchedAt: now)
    }

    /// The account's `Plan` (or `plan`), like "pro" → "Pro".
    static func plan(_ data: Data) -> String? {
        guard let object = try? PlanHTTP.object(data, service: "Ollama"),
              let plan = (object["Plan"] ?? object["plan"]) as? String, !plan.isEmpty else { return nil }
        return plan.capitalized
    }

    /// Today, yesterday and the last 30 days from the daily `buckets`: each day's `usage_usd`,
    /// input plus output tokens (cached input is part of input), and each model in `groups`.
    static func parseHistory(_ data: Data, now: Date) throws(PlanFailure) -> [UsageHistoryRow] {
        let object = try PlanHTTP.object(data, service: "Ollama usage")
        guard let buckets = object["buckets"] as? [[String: Any]] else { throw .failed("Ollama usage format changed.") }
        let calendar = Calendar.utcGregorian
        let days = buckets.compactMap { bucket -> UsageDay? in
            guard let from = PlanHTTP.date(bucket["from"]) else { return nil }
            let models = (bucket["groups"] as? [[String: Any]] ?? []).compactMap { group -> ModelUsage? in
                guard let model = group["model"] as? String else { return nil }
                return ModelUsage(model: model, cost: PlanHTTP.number(group["usage_usd"]), tokens: tokens(group), turns: nil)
            }
            return UsageDay(day: UsageHistoryRow.dayKey(from, in: calendar), cost: PlanHTTP.number(bucket["usage_usd"]),
                            tokens: tokens(bucket), models: models)
        }
        return UsageHistoryRow.recentDays(days, now: now, calendar: calendar)
    }

    private static func tokens(_ object: [String: Any]) -> Int? {
        let input = PlanHTTP.number(object["input_tokens"])
        let output = PlanHTTP.number(object["output_tokens"])
        guard input != nil || output != nil else { return nil }
        return Int((input ?? 0) + (output ?? 0))
    }
}

nonisolated extension UsageHistoryRow {
    /// Today, yesterday and the last 30 days (today included), from daily figures.
    static func recentDays(_ days: [UsageDay], now: Date, calendar: Calendar) -> [UsageHistoryRow] {
        let today = dayKey(now, in: calendar)
        let yesterday = dayKey(calendar.date(byAdding: .day, value: -1, to: now) ?? now, in: calendar)
        let first = dayKey(calendar.date(byAdding: .day, value: -29, to: now) ?? now, in: calendar)
        return [
            .summing(days, period: .today, from: today, through: today),
            .summing(days, period: .yesterday, from: yesterday, through: yesterday),
            .summing(days, period: .last30Days, from: first, through: today),
        ]
    }
}
