import Foundation

/// The three watchlist groups, in page order.
enum MarketGroup: String, CaseIterable, Codable, Identifiable {
    case idx, us, crypto

    var id: String { rawValue }

    var title: String {
        switch self {
        case .idx: "IDX"
        case .us: "US"
        case .crypto: "Crypto"
        }
    }

    var defaultSymbols: [String] {
        switch self {
        case .idx: ["BBCA.JK", "BBRI.JK", "^JKSE"]
        case .us: ["AAPL", "NVDA", "^GSPC"]
        case .crypto: ["BTC-USD", "ETH-USD"]
        }
    }
}

/// One symbol's price today, from Yahoo's chart API.
nonisolated struct MarketQuote: Equatable, Sendable {
    var symbol: String
    var name: String?
    var currency: String?
    var price: Double
    var previousClose: Double?
    /// Decimal places Yahoo suggests for this symbol.
    var decimals: Int
    /// Today's closes, oldest first, for the sparkline.
    var points: [Double]
    /// The regular session today, when Yahoo gives one.
    var session: DateInterval?

    /// The day's change in percent, or nil without a previous close.
    var changePercent: Double? {
        guard let previousClose, previousClose != 0 else { return nil }
        return (price - previousClose) / previousClose * 100
    }

    func isOpen(at date: Date) -> Bool {
        session?.contains(date) ?? false
    }
}

nonisolated enum MarketFailure: Error, Equatable {
    case rateLimited
    case notFound
    case failed(String)
}

/// Yahoo Finance's chart API. It is unofficial: it wants a browser User-Agent,
/// and it answers 429 when asked too often.
nonisolated enum YahooChart {
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    static func request(symbol: String) -> URLRequest {
        let escaped = symbol.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["^", "/"])) ?? symbol
        var request = URLRequest(url: URL(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(escaped)?range=1d&interval=5m")!)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        return request
    }

    static func fetch(symbol: String, session: URLSession = .shared) async throws(MarketFailure) -> MarketQuote {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request(symbol: symbol))
        } catch {
            throw .failed("Offline")
        }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return try parse(data)
        case 404: throw .notFound
        case 429: throw .rateLimited
        case let status: throw .failed("Yahoo answered \(status)")
        }
    }

    /// Reads `chart.result[0]`: the price and previous close from `meta`, the session from
    /// `meta.currentTradingPeriod.regular`, and the sparkline from the quote closes.
    static func parse(_ data: Data) throws(MarketFailure) -> MarketQuote {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let chart = object["chart"] as? [String: Any] else { throw .failed("Yahoo format changed") }
        guard let result = (chart["result"] as? [[String: Any]])?.first,
              let meta = result["meta"] as? [String: Any] else { throw .notFound }
        guard let price = number(meta["regularMarketPrice"]),
              let symbol = meta["symbol"] as? String else { throw .failed("Yahoo format changed") }

        var session: DateInterval?
        if let regular = (meta["currentTradingPeriod"] as? [String: Any])?["regular"] as? [String: Any],
           let start = number(regular["start"]), let end = number(regular["end"]), end > start {
            session = DateInterval(start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end))
        }

        let quote = ((result["indicators"] as? [String: Any])?["quote"] as? [[String: Any]])?.first
        let points = (quote?["close"] as? [Any])?.compactMap(number) ?? []

        let currency = meta["currency"] as? String
        // Rupiah stock prices are whole numbers, though Yahoo suggests two decimals.
        let decimals = currency == "IDR" && !symbol.hasPrefix("^") ? 0 : (meta["priceHint"] as? NSNumber)?.intValue ?? 2

        return MarketQuote(
            symbol: symbol,
            name: meta["shortName"] as? String ?? meta["longName"] as? String,
            currency: currency,
            price: price,
            previousClose: number(meta["chartPreviousClose"]) ?? number(meta["previousClose"]),
            decimals: decimals,
            points: points,
            session: session
        )
    }

    private static func number(_ value: Any?) -> Double? {
        guard let value = value as? NSNumber, !(value is NSNull) else { return nil }
        return value.doubleValue
    }
}

/// Indodax's public ticker, for crypto prices in rupiah.
nonisolated enum Indodax {
    /// `BTC-USD` becomes `btcidr`. Only `-USD` symbols map to a pair.
    static func pair(for symbol: String) -> String? {
        let parts = symbol.lowercased().split(separator: "-")
        guard parts.count == 2, parts[1] == "usd", !parts[0].isEmpty else { return nil }
        return "\(parts[0])idr"
    }

    static func fetch(pair: String, session: URLSession = .shared) async throws(MarketFailure) -> Double {
        var request = URLRequest(url: URL(string: "https://indodax.com/api/ticker/\(pair)")!)
        request.timeoutInterval = 15
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw .failed("Offline")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 429 { throw .rateLimited }
        guard status == 200 else { throw .failed("Indodax answered \(status)") }
        return try parse(data)
    }

    /// Reads `{"ticker": {"last": "875399000"}}`. `{"error": "invalid_pair"}` is not found.
    static func parse(_ data: Data) throws(MarketFailure) -> Double {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw .failed("Indodax format changed") }
        if object["error"] != nil { throw .notFound }
        guard let ticker = object["ticker"] as? [String: Any],
              let text = ticker["last"] as? String, let last = Double(text) else { throw .failed("Indodax format changed") }
        return last
    }
}
