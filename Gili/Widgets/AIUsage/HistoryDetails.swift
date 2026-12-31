import SwiftUI

/// The history row whose details show on the AI page: which card, which period, and the
/// label the card gave it, like "Since 2 Dec".
struct HistoryDetailsTarget: Equatable {
    var card: String
    var period: UsageHistoryRow.Period
    var label: String
}

extension EnvironmentValues {
    /// The history row whose details the AI page shows instead of its cards, if any.
    @Entry var historyDetails: Binding<HistoryDetailsTarget?> = .constant(nil)
}

/// A card's history rows side by side, like "1.2M Today · 3.4M Yesterday · 45M 30 days".
/// Each shows its cost, or its tokens when the source prices nothing. Click one for details.
struct HistoryStrip: View {
    let card: String
    let rows: [UsageHistoryRow]
    /// What the source says about its numbers, like "ChatGPT counts days in UTC".
    var note: String?
    @Environment(\.historyDetails) private var details

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            ForEach(rows) { row in
                Button {
                    details.wrappedValue = HistoryDetailsTarget(card: card, period: row.period, label: row.period.title)
                } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(Self.figure(row))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .privateValue(row.figureIsPrivate)
                        Text(row.period.title)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help([note, "Click for the models behind \(row.period.title.lowercased())."].compactMap(\.self).joined(separator: " "))
            }
        }
    }

    /// "$7.84" when the row has a cost, else "1.2M tok".
    static func figure(_ row: UsageHistoryRow) -> String {
        if let cost = row.cost { return UsageFormat.usd(cost) }
        return "\(UsageFormat.tokens(row.tokens ?? 0)) tok"
    }
}

/// One history row in full: its cost and tokens, then the top 5 models and Other, each with
/// its share. It fills the page; Back returns to the cards. It stays inside the island, so the
/// island stays open while it shows.
struct HistoryDetailsView: View {
    let name: String
    let label: String
    let row: UsageHistoryRow?
    var note: String?
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button(action: back) {
                    Label("Back", systemImage: "chevron.left")
                        .labelStyle(.iconOnly)
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.1), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Back to the cards")
                Text("\(name) · \(label)")
                    .font(.callout.weight(.semibold))
                Spacer()
                if let note {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            if let row {
                HStack(alignment: .top, spacing: 24) {
                    if let cost = row.cost {
                        figure(UsageFormat.usd(cost), "Cost", isPrivate: true)
                    }
                    if let tokens = row.tokens {
                        figure(UsageFormat.tokens(tokens), "Tokens")
                    }
                    if let turns = ModelUsage.sum((row.models ?? []).map(\.turns)) {
                        figure(UsageFormat.tokens(turns), "Turns")
                    }
                }
                models(row)
            } else {
                Text("No usage to show yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }

    private func figure(_ value: String, _ caption: String, isPrivate: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 18, weight: .semibold, design: .rounded).monospacedDigit())
                .privateValue(isPrivate)
            Text(caption)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func models(_ row: UsageHistoryRow) -> some View {
        let top = row.topModels()
        if top.isEmpty {
            Text("No model breakdown for this period.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            // Columns only for the numbers some model has.
            let models = row.models ?? []
            let hasCost = models.contains { $0.cost != nil }
            let hasTokens = models.contains { $0.tokens != nil }
            let hasTurns = models.contains { $0.turns != nil }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                ForEach(top) { model in
                    GridRow {
                        Text(model.model)
                            .foregroundStyle(model.model == UsageHistoryRow.otherModel ? .secondary : .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 220, alignment: .leading)
                        ShareBar(share: row.share(of: model) ?? 0)
                            .frame(height: 5)
                        Text(row.share(of: model).map { "\(Int(($0 * 100).rounded()))%" } ?? "")
                            .foregroundStyle(.secondary)
                            .gridColumnAlignment(.trailing)
                        if hasTokens {
                            Text(model.tokens.map { "\(UsageFormat.tokens($0)) tok" } ?? "–")
                                .foregroundStyle(.secondary)
                                .gridColumnAlignment(.trailing)
                        }
                        if hasTurns {
                            Text(model.turns.map { "\(UsageFormat.tokens($0)) turns" } ?? "–")
                                .foregroundStyle(.secondary)
                                .gridColumnAlignment(.trailing)
                        }
                        if hasCost {
                            Text(model.cost.map(UsageFormat.usd) ?? "–")
                                .gridColumnAlignment(.trailing)
                                .privateValue(model.cost != nil)
                        }
                    }
                    .font(.caption.monospacedDigit())
                }
            }
        }
    }
}

/// A thin bar for a model's share of a row.
private struct ShareBar: View {
    let share: Double

    var body: some View {
        GeometryReader { proxy in
            Capsule()
                .fill(.white.opacity(0.15))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Color.orange)
                        .frame(width: max(3, proxy.size.width * min(max(share, 0), 1)))
                }
        }
        .frame(minWidth: 80)
    }
}
