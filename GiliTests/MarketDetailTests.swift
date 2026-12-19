import Foundation
import Testing
@testable import Gili

struct MarketDetailTests {
    private let chart = """
    {"chart":{"result":[{"meta":{"currency":"IDR","symbol":"BBCA.JK","regularMarketPrice":7600,
    "chartPreviousClose":7500,"priceHint":2,"longName":"PT Bank Central Asia Tbk","shortName":"Bank Central Asia",
    "regularMarketDayHigh":7650,"regularMarketDayLow":7475,"regularMarketVolume":81234500,
    "fiftyTwoWeekHigh":10950,"fiftyTwoWeekLow":7100},
    "timestamp":[1766113200,1766113500,1766113800],
    "indicators":{"quote":[{"open":[null,7525,7550],"close":[7500,null,7600]}]}}],"error":null}}
    """

    @Test func parsesHistoryPointsAndStats() throws {
        let history = try YahooChart.parseHistory(Data(chart.utf8))
        #expect(history.symbol == "BBCA.JK")
        #expect(history.name == "PT Bank Central Asia Tbk")
        #expect(history.decimals == 0)
        #expect(history.points.map(\.price) == [7500, 7600])
        #expect(history.points.first?.date == Date(timeIntervalSince1970: 1766113200))
        #expect(history.stats == MarketStats(open: 7525, high: 7650, low: 7475, volume: 81234500, yearHigh: 10950, yearLow: 7100))
    }

    @Test func changeIsFromYesterdayForADayAndFromTheFirstPointOtherwise() throws {
        let history = try YahooChart.parseHistory(Data(chart.utf8))
        #expect(history.change(for: .day)?.points == 100)
        var longer = history
        longer.points = [MarketHistory.Point(date: .now, price: 8000), MarketHistory.Point(date: .now, price: 7600)]
        #expect(longer.change(for: .year)?.percent == -5)
    }

    @Test func rangeRequestsAskYahooForTheRightWindow() {
        let url = YahooChart.request(symbol: "^JKSE", range: .sixMonths).url!.absoluteString
        #expect(url.contains("%5EJKSE"))
        #expect(url.hasSuffix("range=6mo&interval=1d"))
    }

    @Test func parsesSearchAndSortsMatchesIntoGroups() throws {
        let json = """
        {"quotes":[
          {"symbol":"BBCA.JK","shortname":"Bank Central Asia Tbk.","exchDisp":"Jakarta","quoteType":"EQUITY"},
          {"symbol":"BTC-USD","shortname":"Bitcoin USD","exchDisp":"CCC","quoteType":"CRYPTOCURRENCY"},
          {"symbol":"AAPL","longname":"Apple Inc.","exchange":"NMS","quoteType":"EQUITY"},
          {"symbol":"XYZ","quoteType":"OPTION"}
        ]}
        """
        let matches = try YahooSearch.parse(Data(json.utf8))
        #expect(matches.map(\.symbol) == ["BBCA.JK", "BTC-USD", "AAPL"])
        #expect(matches.map(\.group) == [.idx, .crypto, .us])
        #expect(matches[2].name == "Apple Inc.")
        #expect(matches[2].exchange == "NMS")
    }

    @Test func nearestPointFollowsThePointer() {
        let points = [0, 300, 600].map { MarketHistory.Point(date: Date(timeIntervalSince1970: $0), price: $0) }
        #expect(MarketHistory.nearest(to: Date(timeIntervalSince1970: 420), in: points)?.price == 300)
        #expect(MarketHistory.nearest(to: Date(timeIntervalSince1970: 1000), in: points)?.price == 600)
    }

    @Test func addRemoveAndReorderAreSaved() throws {
        let suite = "gili-market-detail-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let service = MarketsService(storage: WidgetStorage(widgetID: "markets", defaults: defaults), island: Island())
        service.add("tlkm.jk", to: .idx)
        service.add("BBCA.JK", to: .us)
        #expect(service.symbols(in: .idx) == ["BBCA.JK", "BBRI.JK", "^JKSE", "TLKM.JK"])
        #expect(service.symbols(in: .us) == ["AAPL", "NVDA", "^GSPC"])
        service.move("TLKM.JK", by: -1)
        service.move("BBCA.JK", by: -1)
        service.remove("BBRI.JK")
        let reloaded = MarketsService(storage: WidgetStorage(widgetID: "markets", defaults: defaults), island: Island())
        #expect(reloaded.symbols(in: .idx) == ["BBCA.JK", "TLKM.JK", "^JKSE"])
    }

    @Test func pillsShowPointsWithASign() {
        #expect(MarketFormat.points(125, decimals: 0) == "+125")
        #expect(MarketFormat.points(-0.42, decimals: 2) == "−0.42")
        #expect(MarketFormat.points(nil, decimals: 2) == "–")
        #expect(MarketFormat.volume(81_234_500) == "81.2M")
    }
}
