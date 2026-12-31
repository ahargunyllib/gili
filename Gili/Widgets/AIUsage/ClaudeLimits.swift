import Foundation

/// Claude plan limits from Claude Code's sign-in.
///
/// Gili reads Claude Code's OAuth token from the Keychain item `Claude Code-credentials`, and
/// one item per other config folder (`ClaudeAccount`), through `/usr/bin/security` so there is no prompt, and asks `GET https://api.anthropic.com/api/oauth/usage` for the usage windows.
/// The endpoint is undocumented. Gili never refreshes or rewrites the token.
nonisolated enum ClaudeLimits {
    /// The provider part of every Claude limit id, like `claude.five_hour`.
    static let provider = "claude"
    /// Claude Code's own sign-in, run in Terminal. Starting Claude Code asks to sign in when
    /// it has no sign-in, and renews an expired one itself. Gili never touches the token.
    static let signIn = SignIn.command("claude")

    /// The windows Gili shows, in order, with their titles and lengths.
    static let knownWindows: [(key: String, title: String, window: TimeInterval)] = [
        ("five_hour", "5-hour session", 5 * 3600),
        ("seven_day", "Weekly", 7 * 86400),
        ("seven_day_opus", "Weekly Opus", 7 * 86400),
        ("seven_day_sonnet", "Weekly Sonnet", 7 * 86400),
    ]

    /// The plan name of Claude Ultra, which has no 5-hour window.
    static let ultra = "Ultra"
    /// The id key of the extra usage limit: `claude.extra`.
    static let extraKey = "extra"

    /// Parses the usage response into limits, in card order: the windows above, each weekly
    /// window scoped to one model (like Fable), then extra usage. Blocks that are missing,
    /// null or turned off are left out. `utilization` and `percent` run from 0 to 100.
    /// On Ultra (`plan`, from the Keychain item), the 5-hour window is left out.
    static func parseLimits(_ data: Data, plan: String? = nil) -> [PlanLimit]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var limits = knownWindows.compactMap { key, title, window -> PlanLimit? in
            guard let block = object[key] as? [String: Any],
                  let utilization = (block["utilization"] as? NSNumber)?.doubleValue else { return nil }
            return PlanLimit(id: LimitID(provider, key), title: title, percent: max(0, utilization), resetsAt: date(block["resets_at"]), window: window)
        }
        if plan == ultra {
            limits.removeAll { $0.id.key == "five_hour" }
        }
        // A model with its own `seven_day_<model>` block already has its row.
        for limit in scopedWeekly(object["limits"]) where !limits.contains(where: { $0.title == limit.title }) {
            limits.append(limit)
        }
        if let extra = extraUsage(object["extra_usage"], plan: plan) {
            limits.append(extra)
        }
        return limits.isEmpty ? nil : limits
    }

    /// The weekly windows scoped to one model, from the `limits` array: entries with
    /// `"kind": "weekly_scoped"` whose `scope.model.display_name` names the model, like "Fable".
    /// The id key is the entry's `scope_key`, or the model name in lower case: `claude.fable`.
    /// The array also repeats the 5-hour and weekly windows, as `session` and `weekly_all`; those are skipped.
    static func scopedWeekly(_ value: Any?) -> [PlanLimit] {
        guard let entries = value as? [Any] else { return [] }
        return entries.compactMap { entry -> PlanLimit? in
            guard let entry = entry as? [String: Any],
                  entry["kind"] as? String == "weekly_scoped",
                  let scope = entry["scope"] as? [String: Any],
                  let model = (scope["model"] as? [String: Any])?["display_name"] as? String, !model.isEmpty,
                  let percent = (entry["percent"] as? NSNumber)?.doubleValue else { return nil }
            let scopeKey = (entry["scope_key"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? model
            return PlanLimit(
                id: LimitID(provider, idKey(scopeKey)),
                title: "Weekly \(model)",
                percent: max(0, percent),
                resetsAt: date(entry["resets_at"]),
                window: 7 * 86400
            )
        }
    }

    /// Extra usage: what was spent past the plan this month, against the monthly limit, in the
    /// account's currency. Amounts come in minor units, like cents, with `decimal_places` digits.
    /// With no monthly limit, it's spend with no cap. Nil while extra usage is off.
    /// On Enterprise, where this is the whole bill, the row reads "Spend".
    static func extraUsage(_ value: Any?, plan: String?) -> PlanLimit? {
        guard let block = value as? [String: Any], block["is_enabled"] as? Bool == true else { return nil }
        let currency = (block["currency"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "USD"
        let places = (block["decimal_places"] as? NSNumber)?.intValue ?? 2
        let scale = pow(10, Double(max(0, places)))
        let used = ((block["used_credits"] as? NSNumber)?.doubleValue ?? 0) / scale
        let cap = ((block["monthly_limit"] as? NSNumber)?.doubleValue).flatMap { $0 > 0 ? $0 / scale : nil }
        return PlanLimit(
            id: LimitID(provider, extraKey),
            title: plan?.hasPrefix("Enterprise") == true ? "Spend" : "Extra usage",
            unit: .currency(currency),
            used: max(0, used),
            cap: cap,
            resetsAt: nil,
            window: nil
        )
    }

    /// "fable" for "Fable", "opus_4" for "Opus 4": lower case, with anything but letters and digits as `_`.
    static func idKey(_ text: String) -> String {
        String(text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "_" })
    }

    /// An ISO 8601 date, or seconds or milliseconds since 1970.
    static func date(_ value: Any?) -> Date? {
        if let text = value as? String { return parseDate(text) }
        guard let number = (value as? NSNumber)?.doubleValue, number.isFinite, number > 0 else { return nil }
        return Date(timeIntervalSince1970: number < 1e11 ? number : number / 1000)
    }

    static func parseDate(_ text: String) -> Date? {
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text) { return date }
        return try? Date.ISO8601FormatStyle().parse(text)
    }
}

/// The parts of Claude Code's Keychain item that Gili uses.
nonisolated struct ClaudeCredentials: Equatable, Sendable {
    static let service = "Claude Code-credentials"

    var accessToken: String
    var expiresAt: Date?
    /// Like "Max 20×" or "Pro".
    var plan: String?

    /// Parses `{"claudeAiOauth": {"accessToken", "expiresAt" (ms), "subscriptionType", "rateLimitTier"}}`.
    static func parse(_ data: Data) -> ClaudeCredentials? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = object["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty else { return nil }
        let expiresAt = (oauth["expiresAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        return ClaudeCredentials(
            accessToken: token,
            expiresAt: expiresAt,
            plan: planName(subscription: oauth["subscriptionType"] as? String, tier: oauth["rateLimitTier"] as? String)
        )
    }

    /// "max" with a "…20x" tier is "Max 20×"; "pro" is "Pro". An "ultra" plan or tier is "Ultra".
    static func planName(subscription: String?, tier: String?) -> String? {
        guard let subscription, !subscription.isEmpty else { return nil }
        let name = subscription.prefix(1).uppercased() + subscription.dropFirst()
        let tier = tier?.lowercased() ?? ""
        if subscription.lowercased() == "ultra" || tier.contains("ultra") { return ClaudeLimits.ultra }
        for multiple in ["20x", "5x"] where tier.hasSuffix(multiple) || tier.contains("_\(multiple)") {
            return "\(name) \(multiple.dropLast())×"
        }
        return name
    }

    /// Reads a Keychain item through `/usr/bin/security`, the tool Claude Code saves it with,
    /// so macOS never asks. Each config folder has its own item, see `ClaudeAccount`.
    /// The tool blocks, so this runs off the main actor.
    @concurrent
    static func load(service: String = service) async -> ClaudeCredentials? {
        Keychain.readWithSecurityTool(service: service).flatMap(parse)
    }
}

/// Calls the usage endpoint.
nonisolated struct ClaudeLimitsClient: Sendable {
    enum Failure: Error, Equatable {
        case expired
        /// No answer: offline, or the service is down. The card tries again at the next poll, with no added wait.
        case offline
        /// 429. Wait at least this long before asking again.
        case rateLimited(retryAfter: TimeInterval?)
        case failed(String)
    }

    var session: URLSession = .shared

    func fetch(_ credentials: ClaudeCredentials, now: Date = .now) async throws(Failure) -> PlanUsage {
        if let expiresAt = credentials.expiresAt, expiresAt <= now { throw .expired }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        request.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw .offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200:
            guard let limits = ClaudeLimits.parseLimits(data, plan: credentials.plan) else { throw .failed("The usage format changed.") }
            return PlanUsage(plan: credentials.plan, limits: limits, fetchedAt: now)
        case 401, 403:
            throw .expired
        case 429:
            let retryAfter = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
            throw .rateLimited(retryAfter: retryAfter)
        default:
            throw .failed("Anthropic answered \(status).")
        }
    }
}

/// When to ask again after a 429.
struct ClaudeLimitsPolicy {
    static let interval: TimeInterval = 5 * 60
    static let maxBackoff: TimeInterval = 60 * 60

    /// The delay after a 429: double the last delay, at least the server's `Retry-After`, at most an hour.
    static func backoff(after lastDelay: TimeInterval, retryAfter: TimeInterval?) -> TimeInterval {
        min(maxBackoff, max(lastDelay * 2, retryAfter ?? 0, interval))
    }
}
