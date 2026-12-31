import Foundation

/// Codex: reads the sign-in in `~/.codex/auth.json` (read-only) and asks ChatGPT's usage
/// endpoint for the plan, the limit windows and credits. The endpoint is undocumented.
nonisolated struct CodexPlan: PlanProvider {
    let id = "codex"
    let title = "Codex"
    let signIn = SignIn.command("codex login")
    var authURL = URL.homeDirectory.appending(path: ".codex/auth.json")
    var session: URLSession = .shared

    static let endpoint = URL(string: "https://chatgpt.com/backend-api/wham/usage")!

    func isSetUp() -> Bool {
        FileManager.default.fileExists(atPath: authURL.path)
    }

    /// The access token and account from Codex's sign-in, or nil when there is none.
    static func credentials(from data: Data) -> (token: String, account: String?)? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = object["tokens"] as? [String: Any],
              let token = tokens["access_token"] as? String, !token.isEmpty else { return nil }
        return (token, tokens["account_id"] as? String)
    }

    func fetch() async throws(PlanFailure) -> PlanUsage {
        guard let data = try? Data(contentsOf: authURL), let credentials = Self.credentials(from: data) else {
            throw .signedOut("Sign in to Codex.")
        }
        var request = URLRequest(url: Self.endpoint)
        request.setValue("Bearer \(credentials.token)", forHTTPHeaderField: "Authorization")
        if let account = credentials.account {
            request.setValue(account, forHTTPHeaderField: "ChatGPT-Account-Id")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        let body = try await PlanHTTP.get(request, session: session, signedOut: "Codex's sign-in expired. Use Codex once, or sign in again.")
        return try Self.parse(body)
    }

    /// Reads `plan_type`, `rate_limit.primary_window` and `secondary_window`, and `credits`.
    static func parse(_ data: Data, now: Date = .now) throws(PlanFailure) -> PlanUsage {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw .failed("Codex format changed")
        }
        var limits: [PlanLimit] = []
        let rateLimit = object["rate_limit"] as? [String: Any]
        for key in ["primary_window", "secondary_window"] {
            guard let window = rateLimit?[key] as? [String: Any],
                  let percent = PlanHTTP.number(window["used_percent"]) else { continue }
            let seconds = PlanHTTP.number(window["limit_window_seconds"])
            var resetsAt = PlanHTTP.number(window["reset_at"]).map { Date(timeIntervalSince1970: $0) }
            if resetsAt == nil, let after = PlanHTTP.number(window["reset_after_seconds"]) {
                resetsAt = now.addingTimeInterval(after)
            }
            limits.append(PlanLimit(
                id: LimitID("codex", key),
                title: seconds.map(PlanLimit.title(forWindow:)) ?? (key == "primary_window" ? "Session" : "Weekly"),
                percent: percent,
                resetsAt: resetsAt,
                window: seconds
            ))
        }
        var balances: [PlanBalance] = []
        if let credits = object["credits"] as? [String: Any], credits["has_credits"] as? Bool == true,
           let amount = PlanHTTP.number(credits["balance"]) {
            balances.append(PlanBalance(id: LimitID("codex", "credits"), amount: amount, unit: .count("credits")))
        }
        let plan = (object["plan_type"] as? String).map { $0.prefix(1).uppercased() + $0.dropFirst() }
        return PlanUsage(plan: plan, limits: limits, balances: balances, fetchedAt: now)
    }
}

/// The shared GET and number reading for plan cards.
nonisolated enum PlanHTTP {
    static func get(_ request: URLRequest, session: URLSession, signedOut: String) async throws(PlanFailure) -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw .offline("Offline")
        }
        let http = response as? HTTPURLResponse
        switch http?.statusCode ?? 0 {
        case 200: return data
        case 401, 403: throw .signedOut(signedOut)
        case 429: throw .rateLimited(retryAfter: http?.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init))
        case let status: throw .failed("The service answered \(status)")
        }
    }

    /// A number from JSON, or from a string like "12.5".
    static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text) }
        return nil
    }
}
