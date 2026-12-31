import Foundation

/// Claude plan limits from Claude Code's sign-in.
///
/// Gili reads Claude Code's OAuth token from the Keychain item `Claude Code-credentials`,
/// through `/usr/bin/security` so there is no prompt, and asks `GET https://api.anthropic.com/api/oauth/usage` for the usage windows.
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

    /// Parses the usage response into percent limits. Windows that are missing or null are left out.
    /// `utilization` is a percentage from 0 to 100.
    static func parseLimits(_ data: Data) -> [PlanLimit]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let limits = knownWindows.compactMap { key, title, window -> PlanLimit? in
            guard let block = object[key] as? [String: Any],
                  let utilization = (block["utilization"] as? NSNumber)?.doubleValue else { return nil }
            let resetsAt = (block["resets_at"] as? String).flatMap(parseDate)
            return PlanLimit(id: LimitID(provider, key), title: title, percent: max(0, utilization), resetsAt: resetsAt, window: window)
        }
        return limits.isEmpty ? nil : limits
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

    /// "max" with a "…20x" tier is "Max 20×"; "pro" is "Pro".
    static func planName(subscription: String?, tier: String?) -> String? {
        guard let subscription, !subscription.isEmpty else { return nil }
        let name = subscription.prefix(1).uppercased() + subscription.dropFirst()
        let tier = tier?.lowercased() ?? ""
        for multiple in ["20x", "5x"] where tier.hasSuffix(multiple) || tier.contains("_\(multiple)") {
            return "\(name) \(multiple.dropLast())×"
        }
        return name
    }

    /// Reads the Keychain item through `/usr/bin/security`, the tool Claude Code saves it with,
    /// so macOS never asks. The tool blocks, so this runs off the main actor.
    @concurrent
    static func load() async -> ClaudeCredentials? {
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
            guard let limits = ClaudeLimits.parseLimits(data) else { throw .failed("The usage format changed.") }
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
