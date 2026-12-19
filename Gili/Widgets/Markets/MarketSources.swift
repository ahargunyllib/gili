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

    /// The day's change in points, or nil without a previous close.
    var changePoints: Double? {
        previousClose.map { price - $0 }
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
        try parse(await get(request(symbol: symbol), session: session))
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
        guard let value = value as? NSNumber else { return nil }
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

// MARK: Detail

/// The ranges on a stock's detail chart.
enum ChartRange: String, CaseIterable, Identifiable, Sendable {
    case day = "1D"
    case month = "1M"
    case sixMonths = "6M"
    case year = "1Y"

    var id: Self { self }

    /// Yahoo's `range` and `interval` for this chart.
    nonisolated var query: (range: String, interval: String) {
        switch self {
        case .day: ("1d", "5m")
        case .month: ("1mo", "60m")
        case .sixMonths: ("6mo", "1d")
        case .year: ("1y", "1d")
        }
    }
}

/// The day's numbers for a symbol, from Yahoo's chart `meta`. Any of them can be missing.
nonisolated struct MarketStats: Equatable, Sendable {
    var open: Double?
    var high: Double?
    var low: Double?
    var volume: Double?
    var yearHigh: Double?
    var yearLow: Double?
}

/// A symbol's prices over a range, for the detail chart.
nonisolated struct MarketHistory: Equatable, Sendable {
    struct Point: Equatable, Sendable {
        var date: Date
        var price: Double
    }

    var symbol: String
    var name: String?
    var currency: String?
    var price: Double
    var previousClose: Double?
    var decimals: Int
    var points: [Point]
    var stats: MarketStats

    /// The change over the range: from yesterday's close for one day, else from the first point.
    func change(for range: ChartRange) -> (points: Double, percent: Double)? {
        let start = range == .day ? previousClose : points.first?.price
        guard let start, start != 0 else { return nil }
        return (price - start, (price - start) / start * 100)
    }
}

/// One match from Yahoo's symbol search.
nonisolated struct SymbolMatch: Equatable, Sendable, Identifiable {
    var symbol: String
    var name: String
    /// Like "Jakarta" or "NASDAQ".
    var exchange: String
    /// Yahoo's kind: EQUITY, INDEX, CRYPTOCURRENCY, ETF…
    var kind: String
    var id: String { symbol }

    /// The watchlist group a match belongs in.
    var group: MarketGroup {
        if kind == "CRYPTOCURRENCY" { return .crypto }
        if symbol.hasSuffix(".JK") || symbol == "^JKSE" { return .idx }
        return .us
    }
}

extension YahooChart {
    static func request(symbol: String, range: ChartRange) -> URLRequest {
        var request = request(symbol: symbol)
        let query = range.query
        var components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "range", value: query.range), URLQueryItem(name: "interval", value: query.interval)]
        request.url = components.url
        return request
    }

    static func history(symbol: String, range: ChartRange, session: URLSession = .shared) async throws(MarketFailure) -> MarketHistory {
        let data = try await get(request(symbol: symbol, range: range), session: session)
        return try parseHistory(data)
    }

    /// Reads the timestamps and closes, and the day's numbers from `meta`. The open is the
    /// first candle's open, so it is only right for the one-day range.
    static func parseHistory(_ data: Data) throws(MarketFailure) -> MarketHistory {
        let quote = try parse(data)
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = ((object["chart"] as? [String: Any])?["result"] as? [[String: Any]])?.first,
              let meta = result["meta"] as? [String: Any] else { throw .failed("Yahoo format changed") }
        let times = (result["timestamp"] as? [Any]) ?? []
        let candles = ((result["indicators"] as? [String: Any])?["quote"] as? [[String: Any]])?.first
        let closes = (candles?["close"] as? [Any]) ?? []
        let opens = (candles?["open"] as? [Any]) ?? []
        let points = zip(times, closes).compactMap { time, close -> MarketHistory.Point? in
            guard let time = number(time), let close = number(close) else { return nil }
            return MarketHistory.Point(date: Date(timeIntervalSince1970: time), price: close)
        }
        let stats = MarketStats(
            open: opens.lazy.compactMap(number).first,
            high: number(meta["regularMarketDayHigh"]),
            low: number(meta["regularMarketDayLow"]),
            volume: number(meta["regularMarketVolume"]),
            yearHigh: number(meta["fiftyTwoWeekHigh"]),
            yearLow: number(meta["fiftyTwoWeekLow"])
        )
        return MarketHistory(
            symbol: quote.symbol,
            name: meta["longName"] as? String ?? quote.name,
            currency: quote.currency,
            price: quote.price,
            previousClose: quote.previousClose,
            decimals: quote.decimals,
            points: points,
            stats: stats
        )
    }

    /// One GET with the shared status handling.
    static func get(_ request: URLRequest, session: URLSession) async throws(MarketFailure) -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw .failed("Offline")
        }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return data
        case 404: throw .notFound
        case 429: throw .rateLimited
        case let status: throw .failed("Yahoo answered \(status)")
        }
    }
}

/// Yahoo's symbol search, by code or name. Unofficial, like the chart API.
nonisolated enum YahooSearch {
    static func request(query: String) -> URLRequest {
        var components = URLComponents(string: "https://query1.finance.yahoo.com/v1/finance/search")!
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "quotesCount", value: "8"),
            URLQueryItem(name: "newsCount", value: "0"),
        ]
        var request = URLRequest(url: components.url!)
        request.setValue(YahooChart.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        return request
    }

    static func fetch(query: String, session: URLSession = .shared) async throws(MarketFailure) -> [SymbolMatch] {
        try parse(await YahooChart.get(request(query: query), session: session))
    }

    /// Reads `quotes[]`, keeping the kinds a watchlist can show.
    static func parse(_ data: Data) throws(MarketFailure) -> [SymbolMatch] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let quotes = object["quotes"] as? [[String: Any]] else { throw .failed("Yahoo format changed") }
        let kinds: Set<String> = ["EQUITY", "INDEX", "CRYPTOCURRENCY", "ETF", "MUTUALFUND", "CURRENCY", "FUTURE"]
        return quotes.compactMap { quote in
            guard let symbol = quote["symbol"] as? String,
                  let kind = quote["quoteType"] as? String, kinds.contains(kind) else { return nil }
            return SymbolMatch(
                symbol: symbol,
                name: quote["shortname"] as? String ?? quote["longname"] as? String ?? symbol,
                exchange: quote["exchDisp"] as? String ?? quote["exchange"] as? String ?? "",
                kind: kind
            )
        }
    }
}
