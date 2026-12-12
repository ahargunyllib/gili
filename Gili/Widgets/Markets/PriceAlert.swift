import Foundation

/// "Pop when BBCA.JK goes below 5,800." An alert pops once, then is removed.
nonisolated struct PriceAlert: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var symbol: String
    /// True for "above", false for "below".
    var above: Bool
    var price: Double

    /// "BBCA.JK below 5,800"
    var label: String {
        "\(symbol) \(above ? "above" : "below") \(price.formatted(.number.locale(Locale(identifier: "en_US"))))"
    }

    func isHit(by current: Double) -> Bool {
        above ? current >= price : current <= price
    }

    /// Reads text like "BBCA.JK below 5,800", "btc-usd above 100000" or "AAPL < 180".
    /// Commas are thousands separators. Returns nil when the text doesn't fit.
    static func parse(_ text: String) -> PriceAlert? {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count == 3 else { return nil }
        let above: Bool
        switch words[1].lowercased() {
        case "above", ">", ">=": above = true
        case "below", "<", "<=": above = false
        default: return nil
        }
        guard let price = Double(words[2].replacingOccurrences(of: ",", with: "")), price > 0 else { return nil }
        return PriceAlert(symbol: words[0].uppercased(), above: above, price: price)
    }
}
