import Charts
import SwiftUI

/// One symbol's detail: a chart over 1D, 1M, 6M or 1Y, and the day's numbers.
/// Pointing at the chart reads the price at that moment.
struct StockDetail: View {
    let service: MarketsService
    let symbol: String
    let back: () -> Void

    @State private var range = ChartRange.day
    @State private var hovered: MarketHistory.Point?

    var body: some View {
        let state = service.history(symbol, range: range)
        // The day's numbers come from the one-day chart, whatever range shows.
        let day = service.history(symbol, range: .day).history
        let shown = state.history ?? day

        VStack(alignment: .leading, spacing: 8) {
            header(shown)
            HStack(alignment: .top, spacing: 12) {
                Group {
                    switch state {
                    case .loading:
                        ProgressView().controlSize(.small)
                    case .unavailable(let message):
                        WidgetUnavailableView(message: message, symbol: "chart.line.downtrend.xyaxis")
                    case .ready(let history, _):
                        PriceChart(history: history, range: range, hovered: $hovered)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                StatsColumn(stats: day?.stats, decimals: shown?.decimals ?? 2)
                    .frame(width: 128)
            }
        }
        .task(id: range) {
            hovered = nil
            await service.loadHistory(symbol, range: .day)
            if range != .day { await service.loadHistory(symbol, range: range) }
        }
    }

    private func header(_ history: MarketHistory?) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Button(action: back) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Back")
            VStack(alignment: .leading, spacing: 0) {
                Text(MarketFormat.label(symbol))
                    .font(.system(size: 15, weight: .semibold))
                Text(history?.name ?? symbol)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let history {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(MarketFormat.price(hovered?.price ?? history.price, decimals: history.decimals))
                        .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    Text(hovered.map { MarketFormat.moment($0.date, range: range) } ?? (history.currency ?? ""))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                let change = history.change(for: range)
                ChangePill(points: change?.points, percent: change?.percent, decimals: history.decimals, service: service)
            }
            HStack(spacing: 2) {
                ForEach(ChartRange.allCases) { option in
                    Button(option.rawValue) { range = option }
                        .buttonStyle(IslandButtonStyle(prominent: option == range))
                        .controlSize(.small)
                }
            }
        }
    }
}

/// The price line. A dashed line marks yesterday's close on the one-day chart.
private struct PriceChart: View {
    let history: MarketHistory
    let range: ChartRange
    @Binding var hovered: MarketHistory.Point?

    var body: some View {
        let points = history.points
        let tint = MarketFormat.tint(history.change(for: range)?.percent)
        let baseline = range == .day ? history.previousClose : nil
        let values = points.map(\.price) + (baseline.map { [$0] } ?? [])
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        let pad = max((high - low) * 0.08, high * 0.0005)

        Chart {
            ForEach(points, id: \.date) { point in
                AreaMark(x: .value("Time", point.date), yStart: .value("Low", low - pad), yEnd: .value("Price", point.price))
                    .foregroundStyle(.linearGradient(colors: [tint.opacity(0.25), tint.opacity(0)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Time", point.date), y: .value("Price", point.price))
                    .foregroundStyle(tint)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            if let baseline {
                RuleMark(y: .value("Previous close", baseline))
                    .foregroundStyle(.white.opacity(0.25))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            if let hovered {
                RuleMark(x: .value("Time", hovered.date))
                    .foregroundStyle(.white.opacity(0.35))
                PointMark(x: .value("Time", hovered.date), y: .value("Price", hovered.price))
                    .foregroundStyle(tint)
                    .symbolSize(30)
            }
        }
        .chartYScale(domain: (low - pad)...(high + pad))
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(.white.opacity(0.08))
                AxisValueLabel().foregroundStyle(.secondary).font(.caption2)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            guard let frame = proxy.plotFrame.map({ geometry[$0] }),
                                  let date: Date = proxy.value(atX: location.x - frame.minX) else { return }
                            hovered = MarketHistory.nearest(to: date, in: points)
                        case .ended:
                            hovered = nil
                        }
                    }
            }
        }
        .overlay {
            if points.isEmpty {
                Text("No prices in this range")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct StatsColumn: View {
    let stats: MarketStats?
    let decimals: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            row("Open", stats?.open.map { MarketFormat.price($0, decimals: decimals) })
            row("High", stats?.high.map { MarketFormat.price($0, decimals: decimals) })
            row("Low", stats?.low.map { MarketFormat.price($0, decimals: decimals) })
            row("Volume", stats?.volume.flatMap { $0 > 0 ? MarketFormat.volume($0) : nil })
            row("52W high", stats?.yearHigh.map { MarketFormat.price($0, decimals: decimals) })
            row("52W low", stats?.yearLow.map { MarketFormat.price($0, decimals: decimals) })
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }

    private func row(_ label: String, _ value: String?) -> some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value ?? "–")
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .font(.caption)
    }
}

/// Search Yahoo by code or name, and add a match to a group.
struct SymbolSearch: View {
    let service: MarketsService
    let group: MarketGroup
    let back: () -> Void

    @State private var query = ""
    @State private var result: Result<[SymbolMatch], MarketFailure> = .success([])
    @State private var searching = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(action: back) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Back")
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Add to \(group.title): search by code or name", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .focused($focused)
                    .onSubmit { if let first = matches.first { add(first) } }
                if searching { ProgressView().controlSize(.mini) }
            }
            .padding(.horizontal, 8)
            .frame(height: 32)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))

            switch result {
            case .failure(let failure):
                Text(MarketsService.message(for: failure))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .success(let matches) where matches.isEmpty && !query.isEmpty && !searching:
                Text("No matches")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .success:
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(matches) { match in
                            MatchRow(match: match, isListed: isListed(match)) { add(match) }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            service.takeKeyboard()
            focused = true
        }
        .task(id: query) {
            // Waits for a pause in typing, so each key doesn't ask Yahoo.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            searching = true
            result = await service.search(query)
            searching = false
        }
    }

    private var matches: [SymbolMatch] {
        (try? result.get()) ?? []
    }

    private func isListed(_ match: SymbolMatch) -> Bool {
        MarketGroup.allCases.contains { service.symbols(in: $0).contains(match.symbol) }
    }

    private func add(_ match: SymbolMatch) {
        service.add(match.symbol, to: group)
        back()
    }
}

private struct MatchRow: View {
    let match: SymbolMatch
    let isListed: Bool
    let add: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(match.symbol)
                .font(.callout.weight(.semibold))
                .frame(width: 96, alignment: .leading)
                .lineLimit(1)
            Text(match.name)
                .font(.callout)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(match.exchange)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Button(isListed ? "Listed" : "Add", action: add)
                .controlSize(.small)
                .disabled(isListed)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
    }
}

extension MarketHistory {
    /// The point closest in time to `date`.
    nonisolated static func nearest(to date: Date, in points: [Point]) -> Point? {
        points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }
}

extension MarketFormat {
    /// "14:35" on the one-day chart, "12 Dec" on the longer ones.
    static func moment(_ date: Date, range: ChartRange) -> String {
        switch range {
        case .day: date.formatted(date: .omitted, time: .shortened)
        case .month: date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        case .sixMonths, .year: date.formatted(.dateTime.day().month(.abbreviated).year())
        }
    }
}
