import Foundation

/// MiniMax's M Plan (the coding plan), from an M Plan API key: the 5-hour and weekly windows,
/// from the documented `token_plan/remains_percent`. A pay-as-you-go key can't read it.
nonisolated struct MiniMaxPlan: PlanProvider {
    let id = "minimax"
    let title = "MiniMax"
    var send: PlanHTTP.Send = PlanHTTP.live

    static let key = PlanKeyField(account: "minimax-api-key", title: "MiniMax M Plan key",
                                  help: "An M Plan API key from platform.minimax.io. Pay-as-you-go keys can't read the plan.")
    static let endpoint = URL(string: "https://api.minimax.io/backend/account/token_plan/remains_percent")!
    let setup = PlanSetup.typedKey([Self.key])

    func fetch(keys: PlanKeys) async throws(PlanFailure) -> PlanUsage {
        try Self.parse(try await PlanHTTP.keyed(Self.endpoint, key: keys.value(Self.key), service: title, send: send).data)
    }

    /// Reads the `general` pool in `model_remains`: `current_interval_used_percent` and `end_time`
    /// for the 5-hour window, `current_weekly_used_percent` and `weekly_end_time` for the week.
    /// Percents are used, sent as strings; times are Unix milliseconds. A window whose status is
    /// 3 has no limit, so it has no row. `base_resp.status_code` 1016 or 1003 means the key was refused.
    static func parse(_ data: Data, now: Date = .now) throws(PlanFailure) -> PlanUsage {
        let object = try PlanHTTP.object(data, service: "MiniMax")
        let base = object["base_resp"] as? [String: Any]
        switch PlanHTTP.number(base?["status_code"]) ?? 0 {
        case 0: break
        case 1016, 1003: throw .keyRefused(PlanHTTP.keyRefused)
        case let code: throw .failed((base?["status_msg"] as? String).map { "MiniMax: \($0)" } ?? "MiniMax answered \(Int(code)).")
        }
        let pools = object["model_remains"] as? [[String: Any]] ?? []
        guard let pool = pools.first(where: { $0["model_name"] as? String == "general" }) ?? pools.first else {
            throw .failed("MiniMax format changed.")
        }
        let windows: [(key: String, title: String, prefix: String, end: String, seconds: Double)] = [
            ("five_hour", "5-hour", "current_interval", "end_time", 5 * 3600),
            ("weekly", "Weekly", "current_weekly", "weekly_end_time", 7 * 86_400),
        ]
        let limits = windows.compactMap { window -> PlanLimit? in
            guard PlanHTTP.number(pool["\(window.prefix)_status"]) != 3,
                  let used = PlanHTTP.number(pool["\(window.prefix)_used_percent"]) else { return nil }
            let total = PlanHTTP.number(pool["\(window.prefix)_total_percent"]).flatMap { $0 > 0 ? $0 : nil } ?? 100
            return PlanLimit(id: LimitID("minimax", window.key), title: window.title, percent: PlanHTTP.percent(used / total * 100),
                             resetsAt: PlanHTTP.milliseconds(pool[window.end]), window: window.seconds)
        }
        return PlanUsage(plan: nil, limits: limits, fetchedAt: now)
    }
}
