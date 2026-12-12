import SwiftUI

/// Every widget in tab order. Drag a row to move its tab, and switch widgets and tabs
/// on or off.
struct TabsSettings: View {
    let host: WidgetHost

    var body: some View {
        Form {
            Section {
                List {
                    ForEach(host.widgets, id: \.id) { widget in
                        TabRow(widget: widget, host: host)
                    }
                    .onMove { host.move(fromOffsets: $0, toOffset: $1) }
                }
                .frame(minHeight: CGFloat(host.widgets.count) * 32 + 8)
            } header: {
                HStack {
                    Text("Tabs, in order")
                    Spacer()
                    Button("Reset Order") { host.resetOrder() }
                        .controlSize(.small)
                        .disabled(host.isDefaultOrder)
                }
            } footer: {
                Text("Drag a row to move its tab. You can also drag tabs in the island, or right-click one. **On** runs the widget. **Tab** shows it in the island; without a tab, its peeks and pops still show.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Tabs")
    }
}

private struct TabRow: View {
    let widget: any GiliWidget
    let host: WidgetHost

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
            Image(systemName: widget.symbol)
                .frame(width: 20)
            Text(widget.title)
            Spacer()
            Toggle("Tab", isOn: Binding(
                get: { host.showsTab(widget.id) },
                set: { host.setShowsTab($0, for: widget.id) }
            ))
            .toggleStyle(.checkbox)
            .disabled(!widget.isEnabled)
            Toggle("On", isOn: Binding(
                get: { widget.isEnabled },
                set: { host.setEnabled($0, for: widget) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
        }
        .foregroundStyle(widget.isEnabled ? .primary : .secondary)
        .padding(.vertical, 2)
    }
}
