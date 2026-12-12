import Foundation
import Testing
@testable import Gili

struct MarketsTests {
    /// The shape of Yahoo's chart API, trimmed to the fields Gili reads.
    static let bbca = Data("""
    {"chart":{"result":[{"meta":{"currency":"IDR","symbol":"BBCA.JK","exchangeName":"JKT",
      "regularMarketPrice":9875.0,"chartPreviousClose":9750.0,"previousClose":9750.0,"priceHint":2,
      "shortName":"Bank Central Asia Tbk.",
      "currentTradingPeriod":{
        "pre":{"timezone":"WIB","start":1797038100,"end":1797038100,"gmtoffset":25200},
        "regular":{"timezone":"WIB","start":1797038100,"end":1797065400,"gmtoffset":25200},
        "post":{"timezone":"WIB","start":1797065400,"end":1797065400,"gmtoffset":25200}}},
      "timestamp":[1797038100,1797038400,1797038700],
      "indicators":{"quote":[{"close":[9750.0,null,9875.0],"open":[9750,9760,9800]}]}}],"error":null}}
    """.utf8)

    @Test func parsesYahooChart() throws {
        let quote = try YahooChart.parse(Self.bbca)
        #expect(quote.symbol == "BBCA.JK")
        #expect(quote.price == 9875)
        #expect(quote.previousClose == 9750)
        #expect(quote.decimals == 0) // IDR stocks show whole rupiah, whatever priceHint says
        #expect(quote.points == [9750, 9875])
        #expect(abs((quote.changePercent ?? 0) - 1.282) < 0.001)
        #expect(quote.isOpen(at: Date(timeIntervalSince1970: 1_797_040_000)))
        #expect(!quote.isOpen(at: Date(timeIntervalSince1970: 1_797_070_000)))
    }

    @Test func unknownSymbolIsNotFound() {
        let data = Data(#"{"chart":{"result":null,"error":{"code":"Not Found","description":"No data found, symbol may be delisted"}}}"#.utf8)
        #expect(throws: MarketFailure.notFound) { try YahooChart.parse(data) }
        #expect(throws: MarketFailure.failed("Yahoo format changed")) { try YahooChart.parse(Data("Too Many Requests".utf8)) }
    }

    @Test func requestEscapesIndexSymbols() {
        let request = YahooChart.request(symbol: "^JKSE")
        #expect(request.url?.absoluteString == "https://query1.finance.yahoo.com/v8/finance/chart/%5EJKSE?range=1d&interval=5m")
        #expect(request.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("Mozilla/5.0") == true)
    }

    @Test func parsesIndodax() throws {
        let data = Data(#"{"ticker":{"buy":"873631000","high":"877760000","last":"875399000","low":"842420000","sell":"875399000","server_time":1797039664}}"#.utf8)
        #expect(try Indodax.parse(data) == 875_399_000)
        #expect(throws: MarketFailure.notFound) {
            try Indodax.parse(Data(#"{"error":"invalid_pair","error_description":"Invalid Pair"}"#.utf8))
        }
        #expect(Indodax.pair(for: "BTC-USD") == "btcidr")
        #expect(Indodax.pair(for: "AAPL") == nil)
    }

    @Test func pollsFasterWhileOpen() throws {
        let quote = try YahooChart.parse(Self.bbca)
        let open = Date(timeIntervalSince1970: 1_797_040_000)
        let closed = Date(timeIntervalSince1970: 1_797_070_000)
        #expect(MarketsService.delay(for: .idx, quotes: [quote], pausedUntil: nil, now: open) == 60)
        #expect(MarketsService.delay(for: .idx, quotes: [quote], pausedUntil: nil, now: closed) == 15 * 60)
        #expect(MarketsService.delay(for: .idx, quotes: [], pausedUntil: nil, now: closed) == 60)
        #expect(MarketsService.delay(for: .crypto, quotes: [quote], pausedUntil: nil, now: closed) == 60)
        #expect(MarketsService.delay(for: .us, quotes: [quote], pausedUntil: open.addingTimeInterval(600), now: open) == 600)
    }

    @Test func readsSymbolLists() {
        #expect(MarketsService.symbols(from: "bbca.jk, BBRI.JK  ^jkse,BBCA.JK") == ["BBCA.JK", "BBRI.JK", "^JKSE"])
        #expect(MarketsService.symbols(from: " ").isEmpty)
    }

    @Test func formats() {
        #expect(MarketFormat.label("BBCA.JK") == "BBCA")
        #expect(MarketFormat.label("^JKSE") == "IHSG")
        #expect(MarketFormat.label("ETH-USD") == "ETH")
        #expect(MarketFormat.price(9875, decimals: 0) == "9,875")
        #expect(MarketFormat.price(195.5, decimals: 2) == "195.50")
        #expect(MarketFormat.change(1.2345) == "+1.23%")
        #expect(MarketFormat.change(-0.4) == "−0.40%")
        #expect(MarketFormat.change(nil) == "–")
        #expect(MarketFormat.rupiah(875_399_000) == "Rp 875.4M")
    }
}

@MainActor
struct PriceAlertTests {
    @Test func parsesAlertText() {
        #expect(PriceAlert.parse("BBCA.JK below 5,800").map { [$0.symbol, $0.label] } == ["BBCA.JK", "BBCA.JK below 5,800"])
        #expect(PriceAlert.parse("btc-usd > 100000")?.above == true)
        #expect(PriceAlert.parse("AAPL <= 180.5")?.price == 180.5)
        #expect(PriceAlert.parse("AAPL near 180") == nil)
        #expect(PriceAlert.parse("AAPL below") == nil)
        #expect(PriceAlert.parse("AAPL below -3") == nil)
    }

    @Test func crossingPopsOnceAndRemovesTheAlert() throws {
        let defaults = try #require(UserDefaults(suiteName: "gili-tests-\(UUID().uuidString)"))
        let island = Island()
        let service = MarketsService(storage: WidgetStorage(widgetID: "markets", defaults: defaults), island: island)
        service.addAlert("BBCA.JK below 5,800")
        service.addAlert("AAPL above 200")
        func quote(_ symbol: String, _ price: Double) -> MarketQuote {
            MarketQuote(symbol: symbol, price: price, decimals: 0, points: [])
        }

        service.checkAlerts(quote("BBCA.JK", 5_900))
        #expect(island.currentPop == nil)

        service.checkAlerts(quote("BBCA.JK", 5_775))
        #expect(island.currentPop?.title == "BBCA.JK below 5,800")
        #expect(island.currentPop?.detail == "Now 5,775")
        #expect(service.alerts.map(\.symbol) == ["AAPL"])

        island.dismissPop()
        service.checkAlerts(quote("BBCA.JK", 5_700))
        #expect(island.currentPop == nil)

        let reloaded = MarketsService(storage: WidgetStorage(widgetID: "markets", defaults: defaults), island: island)
        #expect(reloaded.alerts.map(\.label) == ["AAPL above 200"])
    }
}
