import Charts
import SwiftUI

/// The date range the Usage page sums over.
enum UsageRange: Int, CaseIterable, Identifiable {
    case today = 0
    case week = 6
    case month = 29
    case all = -1
    var id: Self { self }
    var label: String {
        switch self {
        case .today: "Today"
        case .week: "7 days"
        case .month: "30 days"
        case .all: "All time"
        }
    }
    /// Days back for `UsageLog.total(lastDays:)`, or nil for all of it.
    var lastDays: Int? { self == .all ? nil : rawValue }
}

/// Which widgets I actually use: opens, time on each tab, peeks, pops and features.
/// Counted on this Mac only.
struct UsageSettings: View {
    @Bindable var usage: UsageLog
    let host: WidgetHost
    let router: SettingsRouter
    @State private var range = UsageRange.week
    @State private var confirmsReset = false

    var body: some View {
        let total = usage.total(lastDays: range.lastDays)
        let rows = host.widgets
            .map { (widget: $0, usage: total.widgets[$0.id] ?? WidgetUsage()) }
            .sorted { Self.score($0.usage) > Self.score($1.usage) }

        Form {
            Section {
                Picker("Range", selection: $range) {
                    ForEach(UsageRange.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                HStack(spacing: 0) {
                    Stat(value: "\(total.islandOpens)", label: "Island opens")
                    Stat(value: Self.duration(total.openSeconds), label: "Time open")
                    Stat(value: "\(rows.filter { $0.usage.wasUsed }.count) of \(host.widgets.count)", label: "Widgets used")
                }
                if range != .today {
                    OpensChart(points: usage.dailyOpens(count: range == .all ? 30 : range.rawValue + 1))
                }
            } footer: {
                if let first = usage.firstDay {
                    Text("Counting since \(first.formatted(date: .abbreviated, time: .omitted)).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                    GridRow {
                        Text("Widget")
                        Text("Tab opens").gridColumnAlignment(.trailing)
                        Text("On tab").gridColumnAlignment(.trailing)
                        Text("In peek").gridColumnAlignment(.trailing)
                        Text("Pops").gridColumnAlignment(.trailing)
                        Text("Uses").gridColumnAlignment(.trailing)
                        Text("")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Divider()
                    let offersTurnOff = range != .today && usage.hasCounted(days: max(range.lastDays ?? 0, 7))
                    ForEach(rows, id: \.widget.id) { row in
                        UsageRow(widget: row.widget, usage: row.usage, range: range, offersTurnOff: offersTurnOff, host: host, router: router)
                    }
                }
            } header: {
                Text("By widget, most used first")
            } footer: {
                Text("**Uses** counts features like play/pause, +1 glass or a tool run, plus pop buttons. After 7 days of counting, a widget I didn't open or use in the range gets a **Turn Off** button, even if it peeked or popped.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle(isOn: $usage.isOn) {
                    Text("Count usage")
                    Text("Stays on this Mac, in ~/Library/Application Support/Gili/usage/. Nothing is sent anywhere.")
                }
                HStack {
                    Button("Show File in Finder") {
                        usage.save()
                        NSWorkspace.shared.activateFileViewerSelecting([UsageLog.defaultFile])
                    }
                    Spacer()
                    Button("Reset Usage…", role: .destructive) { confirmsReset = true }
                }
            }
        }
        .navigationTitle("Usage")
        .confirmationDialog("Reset all usage?", isPresented: $confirmsReset) {
            Button("Reset", role: .destructive) { usage.reset() }
        } message: {
            Text("Every count and time is deleted. This can't be undone.")
        }
    }

    /// Time on the tab counts most, then uses. Peeks count a little.
    static func score(_ usage: WidgetUsage) -> Double {
        usage.tabSeconds + Double(usage.actionCount + usage.popActions) * 30 + Double(usage.tabViews) * 10 + usage.peekSeconds / 20
    }

    static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return total == 0 ? "–" : "\(total)s" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h \(minutes % 60)m"
    }
}

private struct Stat: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct OpensChart: View {
    let points: [(day: Date, opens: Int)]

    var body: some View {
        Chart(points, id: \.day) { point in
            BarMark(x: .value("Day", point.day, unit: .day), y: .value("Opens", point.opens))
                .foregroundStyle(Color.accentColor)
        }
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
        .frame(height: 90)
        .accessibilityLabel("Island opens per day")
    }
}

private struct UsageRow: View {
    let widget: any GiliWidget
    let usage: WidgetUsage
    let range: UsageRange
    /// False until counting covers the whole range, so day one doesn't offer to turn
    /// everything off.
    let offersTurnOff: Bool
    let host: WidgetHost
    let router: SettingsRouter

    var body: some View {
        GridRow {
            Button {
                router.page = .widget(widget.id)
            } label: {
                Label(widget.title, systemImage: widget.symbol)
                    .foregroundStyle(widget.isEnabled ? .primary : .secondary)
            }
            .buttonStyle(.plain)
            .help("Open \(widget.title) settings")
            Text(count(usage.tabViews))
            Text(UsageSettings.duration(usage.tabSeconds))
            Text(UsageSettings.duration(usage.peekSeconds))
            Text(count(usage.pops))
            Text(count(usage.actionCount + usage.popActions))
            trailing
        }
        .monospacedDigit()
    }

    @ViewBuilder
    private var trailing: some View {
        if !widget.isEnabled {
            Text("Off")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if !usage.wasUsed && offersTurnOff {
            Button("Turn Off") { host.setEnabled(false, for: widget) }
                .controlSize(.small)
                .help("Not opened or used in \(range.label.lowercased()).")
        } else {
            Text("")
        }
    }

    private func count(_ value: Int) -> String { value == 0 ? "–" : "\(value)" }
}

/// The usage section on a widget's own Settings page, with its feature uses by name.
struct WidgetUsageSection: View {
    let usage: UsageLog
    let widgetID: String

    var body: some View {
        let month = usage.total(lastDays: UsageRange.month.rawValue).widgets[widgetID] ?? WidgetUsage()
        Section("Usage, last 30 days") {
            LabeledContent("Tab opens", value: "\(month.tabViews)")
            LabeledContent("Time on its tab", value: UsageSettings.duration(month.tabSeconds))
            LabeledContent("Time in peek", value: UsageSettings.duration(month.peekSeconds))
            LabeledContent("Pops", value: month.popActions > 0 ? "\(month.pops), \(month.popActions) buttons pressed" : "\(month.pops)")
            ForEach(month.actions.sorted { $0.value > $1.value }, id: \.key) { action in
                LabeledContent(action.key, value: "\(action.value)")
            }
            if let last = month.lastUsed {
                LabeledContent("Last used", value: last.formatted(.relative(presentation: .named)))
            }
        }
    }
}
