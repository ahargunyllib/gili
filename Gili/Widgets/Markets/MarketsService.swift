import Foundation

/// What one watchlist row shows.
enum MarketRow: Equatable {
    case loading
    case ready(MarketQuote)
    case unavailable(String)

    var quote: MarketQuote? {
        if case .ready(let quote) = self { quote } else { nil }
    }
}

/// Polls the watchlist. Each group polls on its own, so a failing source only
/// changes its own rows. A row keeps its last price when a refresh fails.
@Observable
final class MarketsService {
    private(set) var watchlist: [MarketGroup: [String]]
    private(set) var rows: [String: MarketRow] = [:]
    /// Crypto prices in rupiah from Indodax, by Yahoo symbol.
    private(set) var rupiah: [String: Double] = [:]
    /// Set while Yahoo is rate limiting; nothing asks Yahoo before then.
    private(set) var yahooPausedUntil: Date?

    /// Rotate pinned symbols through peek. Off by default.
    var peekEnabled: Bool {
        didSet { storage.set(peekEnabled, for: "peekEnabled"); restartRotation() }
    }
    var pinned: [String] {
        didSet { storage.encode(pinned, for: "pinned"); peekIndex = 0 }
    }
    /// The pinned symbol peek shows now.
    private(set) var peekIndex = 0
    /// Price lines that pop once when crossed.
    private(set) var alerts: [PriceAlert]
    /// Every change pill shows points instead of percent. A click on any pill switches.
    var showsPoints: Bool {
        didSet { storage.set(showsPoints, for: "showsPoints") }
    }
    /// Detail charts, by symbol and range. Kept in memory only.
    private(set) var histories: [HistoryKey: HistoryState] = [:]

    struct HistoryKey: Hashable {
        var symbol: String
        var range: ChartRange
    }

    enum HistoryState: Equatable {
        case loading
        case ready(MarketHistory, fetchedAt: Date)
        case unavailable(String)

        var history: MarketHistory? {
            if case .ready(let history, _) = self { history } else { nil }
        }
    }

    private let storage: WidgetStorage
    private let island: Island
    private var pollers: [Task<Void, Never>] = []
    private var rotation: Task<Void, Never>?
    private var yahooBackoff: TimeInterval = 0

    static let openInterval: TimeInterval = 60
    static let closedInterval: TimeInterval = 15 * 60

    init(storage: WidgetStorage, island: Island) {
        self.storage = storage
        self.island = island
        alerts = storage.decoded([PriceAlert].self, for: "alerts") ?? []
        let saved = storage.decoded([String: [String]].self, for: "watchlist") ?? [:]
        watchlist = Dictionary(uniqueKeysWithValues: MarketGroup.allCases.map { ($0, saved[$0.rawValue] ?? $0.defaultSymbols) })
        peekEnabled = storage.bool("peekEnabled", default: false)
        pinned = storage.decoded([String].self, for: "pinned") ?? ["^JKSE", "BTC-USD"]
        showsPoints = storage.bool("showsPoints", default: false)
    }

    func symbols(in group: MarketGroup) -> [String] { watchlist[group] ?? [] }

    /// Replaces a group's symbols from text like "BBCA.JK, BBRI.JK".
    func setSymbols(_ text: String, for group: MarketGroup) {
        watchlist[group] = Self.symbols(from: text)
        saveWatchlist()
    }

    /// Adds a symbol at the end of a group. A symbol that is already listed stays where it is.
    func add(_ symbol: String, to group: MarketGroup) {
        let symbol = symbol.uppercased()
        guard !watchlist.values.contains(where: { $0.contains(symbol) }) else { return }
        Usage.record("markets", "Add symbol")
        watchlist[group, default: []].append(symbol)
        saveWatchlist()
    }

    func remove(_ symbol: String) {
        for group in MarketGroup.allCases {
            watchlist[group]?.removeAll { $0 == symbol }
        }
        rows[symbol] = nil
        saveWatchlist()
    }

    /// Moves a symbol up (-1) or down (+1) inside its group.
    func move(_ symbol: String, by offset: Int) {
        for group in MarketGroup.allCases {
            guard var list = watchlist[group], let index = list.firstIndex(of: symbol) else { continue }
            let target = index + offset
            guard list.indices.contains(target) else { return }
            list.swapAt(index, target)
            watchlist[group] = list
            saveWatchlist(restart: false)
            return
        }
    }

    private func saveWatchlist(restart: Bool = true) {
        storage.encode(Dictionary(uniqueKeysWithValues: watchlist.map { ($0.key.rawValue, $0.value) }), for: "watchlist")
        if restart && !pollers.isEmpty {
            stop()
            start()
        }
    }

    // MARK: Detail and search

    /// Loads a detail chart, unless a fresh one is in memory: a minute for one day,
    /// 15 minutes for the longer ranges.
    func loadHistory(_ symbol: String, range: ChartRange, now: Date = .now) async {
        let key = HistoryKey(symbol: symbol, range: range)
        if case .ready(_, let fetchedAt) = histories[key],
           now.timeIntervalSince(fetchedAt) < (range == .day ? Self.openInterval : Self.closedInterval) { return }
        if histories[key]?.history == nil { histories[key] = .loading }
        if let yahooPausedUntil, yahooPausedUntil > now {
            if histories[key]?.history == nil { histories[key] = .unavailable("Yahoo is rate limiting") }
            return
        }
        do {
            histories[key] = .ready(try await YahooChart.history(symbol: symbol, range: range), fetchedAt: .now)
        } catch {
            if error == .rateLimited { pauseYahoo() }
            if histories[key]?.history == nil { histories[key] = .unavailable(Self.message(for: error)) }
        }
    }

    func history(_ symbol: String, range: ChartRange) -> HistoryState {
        histories[HistoryKey(symbol: symbol, range: range)] ?? .loading
    }

    /// Gives the open island the keyboard, for the search field.
    func takeKeyboard() {
        island.takeKeyboard()
    }

    /// Searches Yahoo for symbols by code or name.
    func search(_ query: String) async -> Result<[SymbolMatch], MarketFailure> {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return .success([]) }
        if let yahooPausedUntil, yahooPausedUntil > .now { return .failure(.rateLimited) }
        do {
            return .success(try await YahooSearch.fetch(query: query))
        } catch {
            if error == .rateLimited { pauseYahoo() }
            return .failure(error)
        }
    }

    static func message(for failure: MarketFailure) -> String {
        switch failure {
        case .rateLimited: "Yahoo is rate limiting"
        case .notFound: "Unknown symbol"
        case .failed(let message): message
        }
    }

    private func pauseYahoo() {
        yahooBackoff = min(30 * 60, max(2 * 60, yahooBackoff * 2))
        yahooPausedUntil = Date.now.addingTimeInterval(yahooBackoff)
    }

    static func symbols(from text: String) -> [String] {
        var seen = Set<String>()
        return text.split(whereSeparator: { $0 == "," || $0.isWhitespace })
            .map { $0.uppercased() }
            .filter { seen.insert($0).inserted }
    }

    // MARK: Lifecycle

    func start() {
        guard pollers.isEmpty else { return }
        for group in MarketGroup.allCases {
            pollers.append(Task { [weak self] in
                while !Task.isCancelled, let self {
                    await Presence.shared.whenHere()
                    await self.refresh(group)
                    await Presence.shared.sleep(for: .seconds(self.delay(for: group, now: .now)))
                }
            })
        }
        restartRotation()
    }

    func stop() {
        pollers.forEach { $0.cancel() }
        pollers.removeAll()
        rotation?.cancel()
        rotation = nil
    }

    // MARK: Polling

    /// Crypto trades all day. Stocks poll every minute while their market is open,
    /// and every 15 minutes when it's closed.
    func delay(for group: MarketGroup, now: Date) -> TimeInterval {
        Self.delay(for: group, quotes: symbols(in: group).compactMap { rows[$0]?.quote }, pausedUntil: yahooPausedUntil, now: now)
    }

    static func delay(for group: MarketGroup, quotes: [MarketQuote], pausedUntil: Date?, now: Date) -> TimeInterval {
        if let pausedUntil, pausedUntil > now {
            return max(openInterval, pausedUntil.timeIntervalSince(now))
        }
        guard group != .crypto else { return openInterval }
        guard !quotes.isEmpty, quotes.allSatisfy({ $0.session != nil }) else { return openInterval }
        return quotes.contains { $0.isOpen(at: now) } ? openInterval : closedInterval
    }

    func refresh(_ group: MarketGroup) async {
        for symbol in symbols(in: group) {
            if rows[symbol] == nil { rows[symbol] = .loading }
            if let yahooPausedUntil, yahooPausedUntil > .now {
                keepOrFail(symbol, "Yahoo is rate limiting")
                continue
            }
            do {
                let quote = try await YahooChart.fetch(symbol: symbol)
                rows[symbol] = .ready(quote)
                yahooBackoff = 0
                checkAlerts(quote)
            } catch {
                switch error {
                case .rateLimited:
                    pauseYahoo()
                    keepOrFail(symbol, "Yahoo is rate limiting")
                case .notFound:
                    rows[symbol] = .unavailable("Unknown symbol")
                case .failed(let message):
                    keepOrFail(symbol, message)
                }
            }
        }
        if group == .crypto {
            await refreshRupiah()
        }
    }

    private func refreshRupiah() async {
        for symbol in symbols(in: .crypto) {
            guard let pair = Indodax.pair(for: symbol) else { continue }
            do {
                rupiah[symbol] = try await Indodax.fetch(pair: pair)
            } catch {
                if error == .notFound { rupiah[symbol] = nil }
                // Other failures keep the last rupiah price.
            }
        }
    }

    /// Keeps a row's last price when it has one, so a failed refresh doesn't blank it.
    private func keepOrFail(_ symbol: String, _ message: String) {
        if rows[symbol]?.quote == nil {
            rows[symbol] = .unavailable(message)
        }
    }

    // MARK: Alerts

    /// Adds an alert from text like "BBCA.JK below 5,800". Returns false when the text doesn't fit.
    @discardableResult
    func addAlert(_ text: String) -> Bool {
        Usage.record("markets", "Add price alert")
        guard let alert = PriceAlert.parse(text) else { return false }
        alerts.append(alert)
        saveAlerts()
        return true
    }

    func removeAlert(_ alert: PriceAlert) {
        alerts.removeAll { $0.id == alert.id }
        saveAlerts()
    }

    /// Pops each alert the quote crosses, then removes it, so it pops only once.
    func checkAlerts(_ quote: MarketQuote) {
        let hit = alerts.filter { $0.symbol == quote.symbol && $0.isHit(by: quote.price) }
        guard !hit.isEmpty else { return }
        for alert in hit {
            island.pop(Pop(
                source: "markets",
                symbol: alert.above ? "arrow.up.right.circle" : "arrow.down.right.circle",
                title: alert.label,
                detail: "Now \(MarketFormat.price(quote.price, decimals: quote.decimals))",
                duration: .seconds(8)
            ))
        }
        alerts.removeAll { alert in hit.contains { $0.id == alert.id } }
        saveAlerts()
    }

    private func saveAlerts() {
        storage.encode(alerts, for: "alerts")
    }

    // MARK: Peek

    /// The pinned quote to show in peek now, if peek is on.
    var peekQuote: MarketQuote? {
        guard peekEnabled else { return nil }
        let shown = pinned.prefix(3).compactMap { rows[$0]?.quote }
        guard !shown.isEmpty else { return nil }
        return shown[peekIndex % shown.count]
    }

    private func restartRotation() {
        rotation?.cancel()
        rotation = nil
        guard peekEnabled, !pollers.isEmpty else { return }
        rotation = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6))
                self?.peekIndex += 1
            }
        }
    }
}

extension MarketsService {
    /// Made-up prices for every symbol, for render mode. Peek is on so it can be drawn.
    func loadSample() {
        for (index, symbol) in watchlist.values.flatMap({ $0 }).sorted().enumerated() {
            let known: [String: Double] = [
                "BBCA.JK": 9_350, "BBRI.JK": 4_120, "^JKSE": 7_180, "AAPL": 228,
                "NVDA": 141, "^GSPC": 5_960, "BTC-USD": 98_400, "ETH-USD": 3_610,
            ]
            let base = known[symbol] ?? 100
            let drift = index.isMultiple(of: 3) ? -0.011 : 0.014
            let points: [Double] = (0..<48).map { step in
                let trend = drift * Double(step) / 48
                let wobble = 0.003 * sin(Double(step + index) / 3)
                return base * (1 + trend + wobble)
            }
            rows[symbol] = .ready(MarketQuote(
                symbol: symbol,
                name: nil,
                currency: symbol.hasSuffix(".JK") || symbol == "^JKSE" ? "IDR" : "USD",
                price: points.last ?? base,
                previousClose: base,
                decimals: 2,
                points: points
            ))
        }
        peekEnabled = true
    }
}
