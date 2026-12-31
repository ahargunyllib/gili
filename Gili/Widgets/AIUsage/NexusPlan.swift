import Foundation
import Synchronization

/// Fireworks Nexus, from a personal Nexus API key: the 5-hour window and the monthly billing
/// period, plus the plan's name. Fireworks publishes these answers' fields but not the usage
/// and plan paths; Gili reads them the way the Nexus CLI does.
///
/// The key isn't read-only: it can also run models. Gili only reads with it.
nonisolated struct NexusPlan: PlanProvider {
    let id = "nexus"
    let title = "Fireworks Nexus"
    var send: PlanHTTP.Send = PlanHTTP.live
    /// Whose key it is, looked up at most hourly.
    let users = NexusUsers()

    static let key = PlanKeyField(account: "fireworks-nexus-key", title: "Fireworks Nexus key",
                                  help: "A personal API key from nexus.fireworks.ai › Settings › API Keys. It can also run models; Gili only reads.")
    static let api = URL(string: "https://api.fireworks.ai/v1")!
    static let verifyURL = URL(string: "https://api.fireworks.ai/verifyApiKey")!
    static let noPlan = "This key has no active Nexus plan. Use a key from Nexus settings."
    static let noPerson = "This key belongs to no Nexus user. Use a personal key, not a service account's."
    let setup = PlanSetup.typedKey([Self.key])

    /// A key's account and user, as Fireworks names them: `accounts/a` and `accounts/a/users/u`.
    struct User: Equatable, Sendable {
        var account: String
        var name: String
    }

    func fetch(keys: PlanKeys) async throws(PlanFailure) -> PlanUsage {
        let key = keys.value(Self.key)
        let user = try await user(key: key)
        do {
            let url = Self.api.appending(path: "\(user.name)/nexusPlanUsage")
            return try Self.parse(try await PlanHTTP.keyed(url, key: key, service: "Nexus", missing: Self.noPlan, send: send).data)
        } catch {
            // Check whose key it is again next time, so a revoked key reads as refused.
            users.forget()
            throw error
        }
    }

    func fetchPlan(keys: PlanKeys) async throws(PlanFailure) -> String? {
        let key = keys.value(Self.key)
        let url = Self.api.appending(path: "\(try await user(key: key).account)/nexusPlans")
        return Self.plan(try PlanHTTP.object(try await PlanHTTP.keyed(url, key: key, service: "Nexus", send: send).data, service: "Nexus"))
    }

    /// The key's user: `verifyApiKey` names its account and email in headers, and the account's
    /// one user with that email is the key's.
    private func user(key: String, now: Date = .now) async throws(PlanFailure) -> User {
        if let known = users.value(key: key, now: now) { return known }
        let verified = try await PlanHTTP.keyed(Self.verifyURL, key: key, service: "Nexus", send: send).response
        guard let accountID = verified?.value(forHTTPHeaderField: "x-fireworks-account-id"), !accountID.isEmpty,
              let email = verified?.value(forHTTPHeaderField: "x-fireworks-developer-email"), !email.isEmpty else {
            throw .failed(Self.noPerson)
        }
        let account = accountID.hasPrefix("accounts/") ? accountID : "accounts/\(accountID)"
        var components = URLComponents(url: Self.api.appending(path: "\(account)/users"), resolvingAgainstBaseURL: false)!
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let filter = "email=\"\(email)\"".addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        components.percentEncodedQuery = "filter=\(filter)&pageSize=2"
        let found = try PlanHTTP.object(try await PlanHTTP.keyed(components.url!, key: key, service: "Nexus", send: send).data, service: "Nexus")
        // With two matches, neither is known to be the key's.
        guard let matches = found["users"] as? [[String: Any]], matches.count == 1,
              let name = matches[0]["name"] as? String, name.hasPrefix("\(account)/users/") else {
            throw .failed(Self.noPerson)
        }
        let user = User(account: account, name: name)
        users.record(user, key: key, now: now)
        return user
    }

    /// Reads `rollingWindow` (the 5-hour window, null until a request opens one) and `monthly`,
    /// each with `usedPercent`, `startTime` and `endTime`.
    static func parse(_ data: Data, now: Date = .now) throws(PlanFailure) -> PlanUsage {
        let object = try PlanHTTP.object(data, service: "Nexus")
        let session = object["rollingWindow"] as? [String: Any]
        let monthly = object["monthly"] as? [String: Any]
        // An Enterprise plan is billed by usage and has no limits.
        guard session != nil || monthly != nil else { throw .failed("Nexus reports no limits for this plan.") }
        var limits = [PlanLimit(id: LimitID("nexus", "session"), title: "5-hour",
                                percent: PlanHTTP.percent(PlanHTTP.number(session?["usedPercent"]) ?? 0),
                                resetsAt: PlanHTTP.date(session?["endTime"]), window: 5 * 3600)]
        if let monthly, let used = PlanHTTP.number(monthly["usedPercent"]) {
            let end = PlanHTTP.date(monthly["endTime"])
            let start = PlanHTTP.date(monthly["startTime"])
            let window = start.flatMap { start in end.map { $0.timeIntervalSince(start) } }.flatMap { $0 > 0 ? $0 : nil }
            limits.append(PlanLimit(id: LimitID("nexus", "monthly"), title: "Monthly", percent: PlanHTTP.percent(used), resetsAt: end, window: window))
        }
        return PlanUsage(plan: nil, limits: limits, fetchedAt: now)
    }

    /// The plan in force, from `nexusPlans`: its `level` (Max, Ultra) or else its `tier`.
    static func plan(_ object: [String: Any]) -> String? {
        let plans = object["nexusPlans"] as? [[String: Any]] ?? []
        guard let plan = plans.first(where: { ["ACTIVE", "CANCELING"].contains($0["state"] as? String) }) else { return nil }
        let level = (plan["level"] as? String).flatMap { ["STANDARD", "LEVEL_UNSPECIFIED"].contains($0) ? nil : $0 }
        guard let name = level ?? plan["tier"] as? String, name != "TIER_UNSPECIFIED" else { return nil }
        return name == "TEAMS" ? "Team" : name.capitalized
    }
}

/// The last user a Nexus key named, kept for an hour so each read asks once, not three times.
nonisolated final class NexusUsers: Sendable {
    private struct Entry {
        var key: String
        var user: NexusPlan.User
        var readAt: Date
    }

    private let entry = Mutex<Entry?>(nil)

    func value(key: String, now: Date) -> NexusPlan.User? {
        entry.withLock { entry in
            guard let entry, entry.key == key, now.timeIntervalSince(entry.readAt) < 3600, now >= entry.readAt else { return nil }
            return entry.user
        }
    }

    func record(_ user: NexusPlan.User, key: String, now: Date) {
        entry.withLock { $0 = Entry(key: key, user: user, readAt: now) }
    }

    func forget() {
        entry.withLock { $0 = nil }
    }
}
