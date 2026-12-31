import Foundation

/// Capy, from a read-only service user's key: what's left of the organization's credits,
/// review credits and machine minutes, each with its own reset. The shape follows Capy's
/// public usage API.
nonisolated struct CapyPlan: PlanProvider {
    let id = "capy"
    let title = "Capy"
    var send: PlanHTTP.Send = PlanHTTP.live

    static let key = PlanKeyField(account: "capy-api-key", title: "Capy API key",
                                  help: "A read-only service user's key from Capy › Settings › API, with access to the whole organization.")
    static let endpoint = URL(string: "https://api.capy.ai/api/v1/usage/balance")!
    let setup = PlanSetup.typedKey([Self.key])

    func fetch(keys: PlanKeys) async throws(PlanFailure) -> PlanUsage {
        try Self.parse(try await PlanHTTP.keyed(Self.endpoint, key: keys.value(Self.key), service: title, send: send).data)
    }

    /// Reads `grantedDollars`, `remainingDollars`, `resetsAt` and `unlimited`, then each of
    /// `included` by `feature`: `review_credits` and `machine_minutes`. A balance with no grant
    /// shows what's left; an unlimited plan has no credits row.
    static func parse(_ data: Data, now: Date = .now) throws(PlanFailure) -> PlanUsage {
        let object = try PlanHTTP.object(data, service: "Capy")
        guard object["unlimited"] is Bool || object["remainingDollars"] != nil else { throw .failed("Capy format changed.") }
        var limits: [PlanLimit] = []
        var balances: [PlanBalance] = []
        func add(_ key: String, _ title: String, _ unit: LimitUnit, _ entry: [String: Any], granted: String, remaining: String) {
            guard let left = PlanHTTP.number(entry[remaining]) else { return }
            if let cap = PlanHTTP.number(entry[granted]), cap > 0, left <= cap {
                limits.append(PlanLimit(id: LimitID("capy", key), title: title, unit: unit, used: cap - left, cap: cap,
                                        resetsAt: PlanHTTP.date(entry["resetsAt"]), window: nil))
            } else {
                balances.append(PlanBalance(id: LimitID("capy", key), amount: max(0, left), unit: unit, title: title))
            }
        }
        if object["unlimited"] as? Bool != true {
            add("credits", "Credits", .dollars, object, granted: "grantedDollars", remaining: "remainingDollars")
        }
        for allowance in object["included"] as? [[String: Any]] ?? [] {
            switch allowance["feature"] as? String {
            case "review_credits": add("reviews", "Reviews", .count("reviews"), allowance, granted: "granted", remaining: "remaining")
            case "machine_minutes": add("minutes", "Minutes", .count("minutes"), allowance, granted: "granted", remaining: "remaining")
            default: continue
            }
        }
        return PlanUsage(plan: object["unlimited"] as? Bool == true ? "Unlimited" : nil, limits: limits, balances: balances, fetchedAt: now)
    }
}
