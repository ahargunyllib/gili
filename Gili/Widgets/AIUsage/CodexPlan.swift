import Foundation

/// Codex: reads the sign-in in `~/.codex/auth.json` (read-only), or `auth.json` in another
/// `CODEX_HOME` folder added in Settings, and asks ChatGPT's usage
/// endpoint for the plan, the limit windows, Spark's windows, credits, the credit limit and
/// banked resets. Token history comes from the daily report behind the Codex app's Analytics
/// view, read at most hourly. Both endpoints are undocumented.
nonisolated struct CodexPlan: SignInPlanProvider {
    let id = "codex"
    let title = "Codex"
    /// Codex's home folder: `~/.codex`, or another `CODEX_HOME`.
    var home = CodexPlan.defaultHome
    var session: URLSession = .shared

    static let defaultHome = URL.homeDirectory.appending(path: ".codex", directoryHint: .isDirectory)

    var authURL: URL { home.appending(path: "auth.json") }
    var homeFolder: URL? { home }

    /// `codex login`, with `CODEX_HOME` set for another folder.
    var signIn: SignIn {
        home.standardizedFileURL == Self.defaultHome.standardizedFileURL
            ? .command("codex login")
            : .command("CODEX_HOME=\(ShellQuote.quote(home.path)) codex login")
    }

    static let endpoint = URL(string: "https://chatgpt.com/backend-api/wham/usage")!
    static let historyEndpoint = URL(string: "https://chatgpt.com/backend-api/wham/analytics/daily-workspace-usage-counts")!
    static let signedOut = "Codex's sign-in expired. Use Codex once, or sign in again."
    let historyNote: String? = "Tokens per UTC day, as ChatGPT counts them."

    func isSetUp() -> Bool {
        FileManager.default.fileExists(atPath: authURL.path)
    }

    func atHome(_ folder: URL) -> (any PlanProvider)? {
        var plan = self
        plan.home = folder
        return plan
    }

    /// The email in the sign-in's ID token, read from `auth.json`.
    func accountName() -> String? {
        (try? Data(contentsOf: authURL)).flatMap(Self.email)
    }

    /// The `email` claim of `tokens.id_token`, a JWT. Its payload is plain base64, so this
    /// only decodes it; nothing is checked or sent.
    static func email(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = (object["tokens"] as? [String: Any])?["id_token"] as? String else { return nil }
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let json = Data(base64Encoded: payload),
              let claims = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let email = claims["email"] as? String, !email.isEmpty else { return nil }
        return email
    }

    /// The access token and account from Codex's sign-in, or nil when there is none.
    static func credentials(from data: Data) -> (token: String, account: String?)? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = object["tokens"] as? [String: Any],
              let token = tokens["access_token"] as? String, !token.isEmpty else { return nil }
        return (token, tokens["account_id"] as? String)
    }

    /// A GET with Codex's own sign-in. Gili sends its normal request: it doesn't pose as Codex.
    private func get(_ url: URL) async throws(PlanFailure) -> Data {
        guard let data = try? Data(contentsOf: authURL), let credentials = Self.credentials(from: data) else {
            throw .signedOut("Sign in to Codex.")
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(credentials.token)", forHTTPHeaderField: "Authorization")
        if let account = credentials.account {
            request.setValue(account, forHTTPHeaderField: "ChatGPT-Account-Id")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        return try await PlanHTTP.get(request, session: session, signedOut: Self.signedOut)
    }

    func fetch() async throws(PlanFailure) -> PlanUsage {
        try Self.parse(try await get(Self.endpoint))
    }

    func fetchHistory(now: Date) async throws(PlanFailure) -> [UsageHistoryRow]? {
        try Self.parseHistory(try await get(Self.historyURL(now: now)), now: now)
    }

    // MARK: Limits

    /// Reads `plan_type`, the `rate_limit` windows, Spark's windows in `additional_rate_limits`,
    /// `credits`, `spend_control.individual_limit` and `rate_limit_reset_credits`.
    /// A block that is missing or null leaves its row out.
    static func parse(_ data: Data, now: Date = .now) throws(PlanFailure) -> PlanUsage {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw .failed("Codex format changed")
        }
        var limits = windows(object["rate_limit"] as? [String: Any], keyPrefix: "", titlePrefix: nil, now: now)
        limits += windows(spark(in: object), keyPrefix: "spark_", titlePrefix: "Spark", now: now)
        if let limit = creditLimit(object["spend_control"] as? [String: Any]) {
            limits.append(limit)
        }
        var balances: [PlanBalance] = []
        if let credits = object["credits"] as? [String: Any], credits["has_credits"] as? Bool == true,
           let amount = PlanHTTP.number(credits["balance"]) {
            balances.append(PlanBalance(id: LimitID("codex", "credits"), amount: amount, unit: .count("credits")))
        }
        if let resets = bankedResets(object["rate_limit_reset_credits"] as? [String: Any]) {
            balances.append(resets)
        }
        let plan = (object["plan_type"] as? String).map { $0.prefix(1).uppercased() + $0.dropFirst() }
        return PlanUsage(plan: plan, limits: limits, balances: balances, fetchedAt: now)
    }

    /// The `primary_window` and `secondary_window` of a `rate_limit` block, titled by their length.
    private static func windows(_ rateLimit: [String: Any]?, keyPrefix: String, titlePrefix: String?, now: Date) -> [PlanLimit] {
        ["primary_window", "secondary_window"].compactMap { key in
            guard let window = rateLimit?[key] as? [String: Any],
                  let percent = PlanHTTP.number(window["used_percent"]) else { return nil }
            let seconds = PlanHTTP.number(window["limit_window_seconds"])
            var resetsAt = PlanHTTP.number(window["reset_at"]).map { Date(timeIntervalSince1970: $0) }
            if resetsAt == nil, let after = PlanHTTP.number(window["reset_after_seconds"]) {
                resetsAt = now.addingTimeInterval(after)
            }
            let length = seconds.map(PlanLimit.title(forWindow:)) ?? (key == "primary_window" ? "Session" : "Weekly")
            // "Spark 5-hour" and "Spark weekly".
            let title = titlePrefix.map { "\($0) \(length == "Weekly" ? "weekly" : length)" } ?? length
            return PlanLimit(id: LimitID("codex", keyPrefix + key), title: title, percent: percent, resetsAt: resetsAt, window: seconds)
        }
    }

    /// Spark's `rate_limit`: the entry in `additional_rate_limits` whose `limit_name` or
    /// `metered_feature` mentions Spark.
    static func spark(in object: [String: Any]) -> [String: Any]? {
        let entries = object["additional_rate_limits"] as? [[String: Any]] ?? []
        let entry = entries.first { entry in
            [entry["limit_name"], entry["metered_feature"]].contains { ($0 as? String)?.lowercased().contains("spark") == true }
        }
        return entry?["rate_limit"] as? [String: Any]
    }

    /// The credits a workspace lets this member spend, with its reset. ChatGPT sends the
    /// numbers as decimal strings. Nil when the workspace sets no limit.
    static func creditLimit(_ spendControl: [String: Any]?) -> PlanLimit? {
        guard let limit = spendControl?["individual_limit"] as? [String: Any],
              let used = PlanHTTP.number(limit["used"]), used >= 0,
              let cap = PlanHTTP.number(limit["limit"]), cap >= 0 else { return nil }
        return PlanLimit(
            id: LimitID("codex", "credit_limit"),
            title: "Credit limit",
            unit: .count("credits"),
            used: used,
            cap: cap,
            resetsAt: PlanHTTP.number(limit["reset_at"]).map { Date(timeIntervalSince1970: $0) },
            window: nil
        )
    }

    /// The resets ChatGPT has banked for this account, as a count. Shown only: Gili never spends
    /// one. Nil with none, so the card has no "0 banked resets" line.
    static func bankedResets(_ block: [String: Any]?) -> PlanBalance? {
        guard let count = PlanHTTP.number(block?["available_count"]), count >= 1 else { return nil }
        return PlanBalance(id: LimitID("codex", "banked_resets"), amount: count.rounded(.down), unit: .count("banked resets"))
    }

    // MARK: History

    /// ChatGPT counts days in UTC.
    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// The daily report for the 30 UTC days up to today.
    static func historyURL(now: Date) -> URL {
        let first = utc.date(byAdding: .day, value: -29, to: now) ?? now
        return historyEndpoint.appending(queryItems: [
            URLQueryItem(name: "start_date", value: UsageHistoryRow.dayKey(first, in: utc)),
            URLQueryItem(name: "end_date", value: UsageHistoryRow.dayKey(now, in: utc)),
            URLQueryItem(name: "group_by", value: "day"),
            URLQueryItem(name: "workspace_user", value: "true"),
        ])
    }

    /// Today, yesterday and the last 30 days, from the report's `data`: each day's
    /// `totals.text_total_tokens`, and each model's `turns` (and tokens, if it ever sends them).
    /// ChatGPT prices none of it, so the rows have no cost. A day the report leaves out had no
    /// usage, or isn't counted yet, so it reads 0.
    static func parseHistory(_ data: Data, now: Date) throws(PlanFailure) -> [UsageHistoryRow] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let records = object["data"] as? [[String: Any]] else {
            throw .failed("Codex history format changed")
        }
        let days = records.compactMap { record -> UsageDay? in
            guard let date = record["date"] as? String, date.count >= 10 else { return nil }
            let totals = record["totals"] as? [String: Any]
            let models = (record["models"] as? [[String: Any]] ?? []).map { model in
                ModelUsage(
                    model: model["model"] as? String ?? "Unknown",
                    cost: nil,
                    tokens: PlanHTTP.number(model["text_total_tokens"]).map { Int($0) },
                    turns: PlanHTTP.number(model["turns"]).map { Int($0) }
                )
            }
            return UsageDay(
                day: String(date.prefix(10)),
                cost: nil,
                tokens: PlanHTTP.number(totals?["text_total_tokens"]).map { Int($0) },
                models: models
            )
        }
        return UsageHistoryRow.recentDays(days, now: now, calendar: utc)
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
