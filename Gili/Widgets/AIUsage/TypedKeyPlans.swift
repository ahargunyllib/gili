import Foundation

/// Where typed keys live. The app keeps them in the Keychain; tests pass their own.
protocol PlanKeyStore: Sendable {
    nonisolated func value(_ account: String) async -> String?
    /// Saves a value. An empty one deletes it.
    nonisolated func set(_ value: String, for account: String)
}

/// Gili's own Keychain items, in the `Gili` service.
nonisolated struct KeychainKeyStore: PlanKeyStore {
    func value(_ account: String) async -> String? {
        await Keychain.loadGiliSecret(account)
    }

    func set(_ value: String, for account: String) {
        Keychain.setGiliSecret(value, for: account)
    }
}

nonisolated extension PlanHTTP {
    /// Sends one request. The app uses `URLSession.shared`; tests answer it themselves.
    typealias Send = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    static let live: Send = { try await URLSession.shared.data(for: $0) }

    /// What a typed-key card says when its service refuses the key.
    static let keyRefused = "The key was refused. Type it again in Settings."

    /// A GET with a typed key as a bearer token, answered 2xx. 401 and 403 mean the key was
    /// refused. `missing` is the message for a 404, like an organization the key can't read.
    static func keyed(
        _ url: URL,
        key: String,
        service: String,
        headers: [String: String] = [:],
        method: String = "GET",
        missing: String? = nil,
        send: Send
    ) async throws(PlanFailure) -> (data: Data, response: HTTPURLResponse?) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.timeoutInterval = 15
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await send(request)
        } catch {
            throw .offline("Offline, or \(service) didn't answer.")
        }
        let http = response as? HTTPURLResponse
        switch http?.statusCode ?? 0 {
        case 200..<300: return (data, http)
        case 401, 403: throw .keyRefused(keyRefused)
        case 404 where missing != nil: throw .failed(missing ?? "")
        case 429: throw .rateLimited(retryAfter: http?.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init))
        case let status: throw .failed("\(service) answered \(status).")
        }
    }

    /// The JSON object at the top of an answer.
    static func object(_ data: Data, service: String) throws(PlanFailure) -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw .failed("\(service) format changed.")
        }
        return object
    }

    /// An ISO 8601 date, with or without fractional seconds.
    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }

    /// A Unix time in milliseconds.
    static func milliseconds(_ value: Any?) -> Date? {
        number(value).map { Date(timeIntervalSince1970: $0 / 1000) }
    }

    /// A percent clamped to 0–100.
    static func percent(_ value: Double) -> Double {
        min(max(value, 0), 100)
    }
}

extension PlanKeys {
    /// The saved value for a field, or empty when there is none.
    nonisolated func value(_ field: PlanKeyField) -> String {
        self[field.account] ?? ""
    }
}

extension Calendar {
    /// A Gregorian calendar in UTC, for services that count days in UTC.
    nonisolated static var utcGregorian: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
}
