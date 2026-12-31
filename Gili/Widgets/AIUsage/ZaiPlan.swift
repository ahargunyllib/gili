import Foundation

/// Z.ai's GLM Coding Plan, from an API key: the session and weekly token windows, the monthly
/// web searches, the banked limit resets (a count, shown only) and the plan's name. Z.ai doesn't
/// document these endpoints. Gili never calls the endpoint that spends a banked reset.
nonisolated struct ZaiPlan: PlanProvider {
    let id = "zai"
    let title = "Z.ai"
    var send: PlanHTTP.Send = PlanHTTP.live

    static let key = PlanKeyField(account: "zai-api-key", title: "Z.ai API key", help: "From z.ai › API Keys, on the account with the GLM Coding Plan.")
    static let quotaURL = URL(string: "https://api.z.ai/api/monitor/usage/quota/limit")!
    static let resetsURL = URL(string: "https://api.z.ai/api/biz/customer-package-reset/list?targetType=PERSONAL")!
    static let subscriptionURL = URL(string: "https://api.z.ai/api/biz/subscription/list")!
    let setup = PlanSetup.typedKey([Self.key])

    func fetch(keys: PlanKeys) async throws(PlanFailure) -> PlanUsage {
        let key = keys.value(Self.key)
        var usage = try Self.parse(try await PlanHTTP.keyed(Self.quotaURL, key: key, service: title, send: send).data)
        // The banked resets are extra: a failed read leaves them out and never fails the card.
        if let data = try? await PlanHTTP.keyed(Self.resetsURL, key: key, service: title, send: send).data,
           let resets = Self.bankedResets(data, now: usage.fetchedAt) {
            usage.balances.append(resets)
        }
        return usage
    }

    func fetchPlan(keys: PlanKeys) async throws(PlanFailure) -> String? {
        Self.plan(try await PlanHTTP.keyed(Self.subscriptionURL, key: keys.value(Self.key), service: title, send: send).data)
    }

    /// Reads `data.limits`: each `TOKENS_LIMIT` (or `CREDIT_LIMIT`) with its `percentage`, window
    /// (`number` of `unit`: 3 hours, 4 days, 6 weeks, 5 months) and `nextResetTime` in ms, and the
    /// `TIME_LIMIT` web searches (`currentValue` of `usage`). An entry names its kind in `type` or `name`.
    static func parse(_ data: Data, now: Date = .now) throws(PlanFailure) -> PlanUsage {
        let object = try PlanHTTP.object(data, service: "Z.ai")
        if object["success"] as? Bool == false {
            if PlanHTTP.number(object["code"]) == 401 { throw .keyRefused(PlanHTTP.keyRefused) }
            if (object["msg"] as? String)?.localizedCaseInsensitiveContains("coding plan") == true {
                throw .failed("No active GLM Coding Plan on this key.")
            }
        }
        guard let entries = ((object["data"] as? [String: Any]) ?? object)["limits"] as? [[String: Any]] else {
            throw .failed("Z.ai format changed.")
        }
        let units: [Double: Double] = [3: 3600, 4: 86_400, 6: 7 * 86_400, 5: 30 * 86_400]
        var limits: [PlanLimit] = []
        for entry in entries {
            let kind = (entry["type"] ?? entry["name"]) as? String ?? ""
            let resetsAt = PlanHTTP.milliseconds(entry["nextResetTime"])
            if kind == "TOKENS_LIMIT" || kind == "CREDIT_LIMIT" {
                guard let unit = PlanHTTP.number(entry["unit"]).flatMap({ units[$0] }), let count = PlanHTTP.number(entry["number"]), count > 0,
                      let percent = PlanHTTP.number(entry["percentage"]) else { continue }
                let window = unit * count
                limits.append(PlanLimit(id: LimitID("zai", "tokens_\(Int(window))"), title: PlanLimit.title(forWindow: window),
                                        percent: PlanHTTP.percent(percent), resetsAt: resetsAt, window: window))
            } else if kind == "TIME_LIMIT", let used = PlanHTTP.number(entry["currentValue"]), let cap = PlanHTTP.number(entry["usage"]) {
                limits.append(PlanLimit(id: LimitID("zai", "web_searches"), title: "Web searches", unit: .count("searches"),
                                        used: max(0, used), cap: max(0, cap), resetsAt: resetsAt, window: nil))
            }
        }
        // Short windows first, as on the other cards.
        limits.sort { ($0.window ?? .infinity) < ($1.window ?? .infinity) }
        return PlanUsage(plan: nil, limits: limits, fetchedAt: now)
    }

    /// How many resets are banked: the `available` records in `data.fiveHourResets` and
    /// `data.weekResets` whose `expireTime` (UTC+8) hasn't passed. Nil with none.
    static func bankedResets(_ data: Data, now: Date) -> PlanBalance? {
        guard let object = try? PlanHTTP.object(data, service: "Z.ai"), let lists = object["data"] as? [String: Any] else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let records = ["fiveHourResets", "weekResets"].flatMap { lists[$0] as? [[String: Any]] ?? [] }
        let count = records.filter { record in
            guard record["available"] as? Bool == true else { return false }
            guard let expiry = (record["expireTime"] as? String).flatMap(formatter.date(from:)) else { return true }
            return expiry > now
        }.count
        guard count > 0 else { return nil }
        return PlanBalance(id: LimitID("zai", "banked_resets"), amount: Double(count), unit: .count("banked resets"))
    }

    /// The first subscription's `productName`.
    static func plan(_ data: Data) -> String? {
        guard let object = try? PlanHTTP.object(data, service: "Z.ai"),
              let name = ((object["data"] as? [[String: Any]])?.first?["productName"] as? String)?.trimmingCharacters(in: .whitespaces),
              !name.isEmpty else { return nil }
        return name
    }
}
