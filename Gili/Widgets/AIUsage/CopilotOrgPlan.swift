import Foundation

/// GitHub Copilot for an organization, from a fine-grained token and the organization's name:
/// the AI credits the whole organization used this month, and what GitHub billed for them,
/// from the documented AI credit usage report. GitHub reports no allotment, so the credits
/// have no cap and no bar.
nonisolated struct CopilotOrgPlan: PlanProvider {
    let id = "copilot-org"
    let title = "Copilot org"
    var send: PlanHTTP.Send = PlanHTTP.live

    static let token = PlanKeyField(account: "github-copilot-org-token", title: "GitHub token",
                                    help: "A fine-grained token from an organization owner or billing manager, with Organization › Administration: Read-only.")
    static let organization = PlanKeyField(account: "github-copilot-org-name", title: "Organization",
                                           help: "The organization's login, as in github.com/<organization>.", isSecret: false)
    let setup = PlanSetup.typedKey([Self.token, Self.organization])
    let historyNote: String? = "This month, in UTC. Cost is what GitHub billed beyond the included credits."

    static func url(_ organization: String) -> URL {
        URL(string: "https://api.github.com/organizations")!
            .appending(components: organization, "settings", "billing", "ai_credit", "usage")
    }

    func fetch(keys: PlanKeys) async throws(PlanFailure) -> PlanUsage {
        let organization = keys.value(Self.organization)
        let answer = try await PlanHTTP.keyed(
            Self.url(organization),
            key: keys.value(Self.token),
            service: "GitHub",
            headers: ["Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2026-03-10"],
            missing: "GitHub has no organization \u{201C}\(organization)\u{201D} this token can read.",
            send: send
        )
        return try Self.parse(answer.data)
    }

    /// Adds up the `usageItems` whose `product` is Copilot: `grossQuantity` is credits used,
    /// `netAmount` the dollars billed, and the `token…` fields the tokens. Each item's `model`
    /// becomes a model in This month's details.
    static func parse(_ data: Data, now: Date = .now) throws(PlanFailure) -> PlanUsage {
        let object = try PlanHTTP.object(data, service: "GitHub")
        guard let items = object["usageItems"] as? [[String: Any]] else { throw .failed("GitHub format changed.") }
        var credits = 0.0
        var models: [String: ModelUsage] = [:]
        for item in items where (item["product"] as? String)?.lowercased() == "copilot" {
            guard let quantity = PlanHTTP.number(item["grossQuantity"]), let amount = PlanHTTP.number(item["netAmount"]) else {
                throw .failed("GitHub format changed.")
            }
            credits += quantity
            let tokens = ["tokenInput", "tokenOutput", "tokenCacheRead", "tokenCacheWrite"].compactMap { PlanHTTP.number(item[$0]) }
            let model = ModelUsage(model: item["model"] as? String ?? "Other", cost: amount,
                                   tokens: tokens.isEmpty ? nil : Int(tokens.reduce(0, +)), turns: nil)
            models[model.model] = models[model.model].map { $0.adding(model) } ?? model
        }
        let calendar = Calendar.utcGregorian
        let month = calendar.dateInterval(of: .month, for: now)
        let all = Array(models.values)
        let row = UsageHistoryRow(period: .thisMonth, cost: ModelUsage.sum(all.map(\.cost)) ?? 0, tokens: ModelUsage.sum(all.map(\.tokens)),
                                  through: nil, models: all.isEmpty ? nil : all)
        let limit = PlanLimit(id: LimitID("copilot-org", "credits"), title: "AI credits", unit: .count("credits"),
                              used: credits, cap: nil, resetsAt: month?.end, window: month?.duration)
        return PlanUsage(plan: nil, limits: [limit], history: [row], fetchedAt: now)
    }
}
