import Foundation

/// The OpenRouter balance: credits bought minus credits used.
nonisolated struct OpenRouterCredits: Codable, Equatable, Sendable {
    var totalCredits: Double
    var totalUsage: Double
    var fetchedAt: Date

    var balance: Double { totalCredits - totalUsage }

    /// Parses `{"data": {"total_credits": 100.5, "total_usage": 25.75}}`.
    static func parse(_ data: Data, fetchedAt: Date) -> OpenRouterCredits? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let body = object["data"] as? [String: Any],
              let credits = (body["total_credits"] as? NSNumber)?.doubleValue,
              let usage = (body["total_usage"] as? NSNumber)?.doubleValue else { return nil }
        return OpenRouterCredits(totalCredits: credits, totalUsage: usage, fetchedAt: fetchedAt)
    }

    /// The card's reading: one dollar balance, `openrouter.balance`, out of the credits bought.
    var usage: PlanUsage {
        PlanUsage(
            plan: nil,
            limits: [],
            balances: [PlanBalance(id: LimitID("openrouter", "balance"), amount: balance, unit: .dollars, total: totalCredits)],
            fetchedAt: fetchedAt
        )
    }
}

/// Why a keyed API card has no fresh value.
nonisolated enum APIFailure: Error, Equatable {
    case noKey
    /// 401 or 403: the key is wrong, revoked, or the wrong kind.
    case rejected
    case rateLimited
    /// No answer: offline, or the service is down. No added wait.
    case offline
    case failed(String)
}

/// Calls `GET https://openrouter.ai/api/v1/credits`. It needs a management key, not an inference key.
nonisolated struct OpenRouterClient: Sendable {
    /// The Keychain account for the key, under the service `Gili`.
    static let keyAccount = "openrouter-management-key"

    var session: URLSession = .shared

    func fetch(key: String, now: Date = .now) async throws(APIFailure) -> PlanUsage {
        var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/credits")!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 20
        let (data, status) = try await APIRequest.send(request, session: session)
        guard status == 200 else { throw APIRequest.failure(status: status, service: "OpenRouter") }
        guard let credits = OpenRouterCredits.parse(data, fetchedAt: now) else { throw .failed("The OpenRouter format changed.") }
        return credits.usage
    }
}

/// Shared plumbing for the keyed API cards.
nonisolated enum APIRequest {
    static func send(_ request: URLRequest, session: URLSession) async throws(APIFailure) -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            throw .offline
        }
    }

    static func failure(status: Int, service: String) -> APIFailure {
        switch status {
        case 401, 403: .rejected
        case 429: .rateLimited
        default: .failed("\(service) answered \(status).")
        }
    }
}
