import Foundation

/// Vercel AI Gateway, from an AI Gateway API key: the team's Token Pass (its 5-hour window and
/// this period's credit) and the AI Gateway credits balance, from the documented
/// `GET /v1/credits`. Gili has no Vercel sign-in; the key names its own team.
nonisolated struct VercelPlan: PlanProvider {
    let id = "vercel"
    let title = "Vercel AI Gateway"
    var send: PlanHTTP.Send = PlanHTTP.live

    static let key = PlanKeyField(account: "vercel-ai-gateway-key", title: "Vercel AI Gateway key",
                                  help: "An AI Gateway API key from Vercel › AI Gateway › API Keys, on the team to show.")
    static let endpoint = URL(string: "https://ai-gateway.vercel.sh/v1/credits")!
    let setup = PlanSetup.typedKey([Self.key])

    func fetch(keys: PlanKeys) async throws(PlanFailure) -> PlanUsage {
        try Self.parse(try await PlanHTTP.keyed(Self.endpoint, key: keys.value(Self.key), service: "Vercel", send: send).data)
    }

    /// Reads `balance`, and `token_pass` when the team has one: `remaining`, `resets_at`, the
    /// 5-hour `window` (`limit`, `used`, `resets_at`), and `granted` when the answer has it.
    /// Amounts are dollars, sent as decimal strings.
    static func parse(_ data: Data, now: Date = .now) throws(PlanFailure) -> PlanUsage {
        let object = try PlanHTTP.object(data, service: "Vercel")
        guard let balance = PlanHTTP.number(object["balance"]) else { throw .failed("Vercel format changed.") }
        var limits: [PlanLimit] = []
        var balances: [PlanBalance] = []
        var plan: String?
        if let pass = object["token_pass"] as? [String: Any] {
            let remaining = PlanHTTP.number(pass["remaining"])
            let window = pass["window"] as? [String: Any]
            // Once the period's credit is used up, no new window opens until it resets.
            if remaining.map({ $0 > 0 }) ?? true, let window,
               let used = PlanHTTP.number(window["used"]), let cap = PlanHTTP.number(window["limit"]), cap > 0 {
                limits.append(PlanLimit(id: LimitID("vercel", "window"), title: "5-hour", unit: .dollars, used: min(used, cap), cap: cap,
                                        resetsAt: PlanHTTP.date(window["resets_at"]), window: 5 * 3600))
            }
            let resetsAt = PlanHTTP.date(pass["resets_at"])
            if let granted = PlanHTTP.number(pass["granted"]), granted > 0, let remaining {
                // The reset alone can't say when the period began, so it has no window and no pace.
                limits.append(PlanLimit(id: LimitID("vercel", "token_pass"), title: "Token Pass", unit: .dollars,
                                        used: min(granted, max(0, granted - remaining)), cap: granted, resetsAt: resetsAt, window: nil))
            } else if let remaining {
                balances.append(PlanBalance(id: LimitID("vercel", "token_pass"), amount: max(0, remaining), unit: .dollars, title: "Token Pass"))
            }
            plan = window == nil && (remaining ?? 0) > 0 ? "Token Pass Plus" : "Token Pass"
        }
        balances.append(PlanBalance(id: LimitID("vercel", "credits"), amount: max(0, balance), unit: .dollars, title: "Credits"))
        return PlanUsage(plan: plan, limits: limits, balances: balances, fetchedAt: now)
    }
}
