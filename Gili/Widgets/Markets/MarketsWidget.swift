import SwiftUI

/// A watchlist of IDX stocks, US stocks and crypto, with the day's change.
@Observable
final class MarketsWidget: GiliWidget {
    nonisolated let id = "markets"
    let title = "Markets"
    let symbol = "chart.line.uptrend.xyaxis"

    let service: MarketsService
    private let storage: WidgetStorage

    var isEnabled: Bool {
        didSet { storage.set(isEnabled, for: "enabled") }
    }

    init(_ context: WidgetContext) {
        storage = WidgetStorage(widgetID: id)
        isEnabled = storage.bool("enabled", default: true)
        service = MarketsService(storage: storage, island: context.island)
    }

    func start() async { service.start() }
    func stop() { service.stop() }

    var peekPriority: Int { PeekPriority.markets }

    var peek: PeekContent? {
        guard let quote = service.peekQuote else { return nil }
        return PeekContent {
            Text(MarketFormat.label(quote.symbol))
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        } trailing: {
            Text(MarketFormat.change(quote.changePercent))
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(MarketFormat.tint(quote.changePercent))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }

    func page() -> some View { MarketsPage(service: service) }
    func settings() -> some View { MarketsSettings(service: service) }
}

private struct MarketsPage: View {
    let service: MarketsService

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(MarketGroup.allCases) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(group.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(service.symbols(in: group), id: \.self) { symbol in
                        QuoteRow(symbol: symbol, row: service.rows[symbol] ?? .loading, rupiah: service.rupiah[symbol])
                    }
                    if service.symbols(in: group).isEmpty {
                        Text("Add symbols in Settings.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct QuoteRow: View {
    let symbol: String
    let row: MarketRow
    let rupiah: Double?

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(MarketFormat.label(symbol))
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                if let rupiah {
                    Text(MarketFormat.rupiah(rupiah))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 2)
            switch row {
            case .loading:
                ProgressView().controlSize(.mini)
            case .unavailable(let message):
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
            case .ready(let quote):
                MiniSparkline(points: quote.points, baseline: quote.previousClose)
                    .stroke(MarketFormat.tint(quote.changePercent), lineWidth: 1.2)
                    .frame(width: 36, height: 16)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(MarketFormat.price(quote.price, decimals: quote.decimals))
                        .font(.callout.monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(MarketFormat.change(quote.changePercent))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(MarketFormat.tint(quote.changePercent))
                }
            }
        }
    }
}

/// The day's closes as a line. The baseline (yesterday's close) is part of the range,
/// so a flat day stays flat.
private struct MiniSparkline: Shape {
    let points: [Double]
    let baseline: Double?

    func path(in rect: CGRect) -> Path {
        guard points.count > 1 else { return Path() }
        let values = points + (baseline.map { [$0] } ?? [])
        let low = values.min()!, high = values.max()!
        let span = max(high - low, .ulpOfOne)
        var path = Path()
        for (index, value) in points.enumerated() {
            let point = CGPoint(
                x: rect.minX + rect.width * CGFloat(index) / CGFloat(points.count - 1),
                y: rect.maxY - rect.height * CGFloat((value - low) / span)
            )
            index == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        return path
    }
}

private struct MarketsSettings: View {
    @Bindable var service: MarketsService

    var body: some View {
        ForEach(MarketGroup.allCases) { group in
            SymbolsField(group: group, service: service)
        }
        Text("Yahoo symbols, separated by commas. IDX stocks end in .JK; indexes start with ^. Crypto -USD symbols also show the rupiah price from Indodax.")
            .font(.caption)
            .foregroundStyle(.secondary)
        AlertsSection(service: service)
        Toggle("Show pinned symbols in peek", isOn: $service.peekEnabled)
        if service.peekEnabled {
            TextField("Pinned (up to 3)", text: Binding(
                get: { service.pinned.joined(separator: ", ") },
                set: { service.pinned = Array(MarketsService.symbols(from: $0).prefix(3)) }
            ))
        }
    }
}

private struct AlertsSection: View {
    let service: MarketsService
    @State private var text = ""
    @State private var invalid = false

    var body: some View {
        ForEach(service.alerts) { alert in
            HStack {
                Text(alert.label)
                Spacer()
                Button("Remove") { service.removeAlert(alert) }
            }
        }
        TextField("New alert, like BBCA.JK below 5,800", text: $text)
            .onSubmit {
                invalid = !service.addAlert(text)
                if !invalid { text = "" }
            }
        Text(invalid
            ? "Write a symbol, then above or below, then a price."
            : "An alert pops once when the price crosses the line, then it's removed. The symbol must be in a list above.")
            .font(.caption)
            .foregroundStyle(invalid ? .red : .secondary)
    }
}

private struct SymbolsField: View {
    let group: MarketGroup
    let service: MarketsService
    @State private var text = ""

    var body: some View {
        TextField(group.title, text: $text)
            .onAppear { text = service.symbols(in: group).joined(separator: ", ") }
            .onSubmit { service.setSymbols(text, for: group) }
    }
}

enum MarketFormat {
    private static let names = ["^JKSE": "IHSG", "^GSPC": "S&P 500", "^IXIC": "Nasdaq", "^DJI": "Dow"]

    /// "BBCA.JK" is "BBCA", "BTC-USD" is "BTC", "^JKSE" is "IHSG".
    static func label(_ symbol: String) -> String {
        if let name = names[symbol] { return name }
        for suffix in [".JK", "-USD"] where symbol.hasSuffix(suffix) {
            return String(symbol.dropLast(suffix.count))
        }
        return symbol
    }

    static func price(_ value: Double, decimals: Int) -> String {
        value.formatted(.number.precision(.fractionLength(max(0, min(decimals, 4)))).locale(Locale(identifier: "en_US")))
    }

    /// "+1.23%", "−0.40%", or "–" without a previous close.
    static func change(_ percent: Double?) -> String {
        guard let percent else { return "–" }
        let sign = percent > 0 ? "+" : percent < 0 ? "−" : ""
        return sign + abs(percent).formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "en_US"))) + "%"
    }

    static func tint(_ percent: Double?) -> Color {
        guard let percent, percent != 0 else { return .secondary }
        return percent > 0 ? .green : .red
    }

    /// "Rp 875.4M".
    static func rupiah(_ value: Double) -> String {
        "Rp " + value.formatted(.number.notation(.compactName).precision(.significantDigits(1...4)).locale(Locale(identifier: "en_US")))
    }
}
