import SwiftUI

/// The last texts I copied, in memory only. Click one to copy it again.
@Observable
final class ClipboardWidget: GiliWidget {
    nonisolated let id = "clipboard"
    let title = "Clipboard"
    let symbol = "doc.on.clipboard"

    let history = ClipboardHistory()
    private let storage: WidgetStorage
    private let island: Island

    var isEnabled: Bool {
        didSet { storage.set(isEnabled, for: "enabled") }
    }

    init(_ context: WidgetContext) {
        island = context.island
        storage = WidgetStorage(widgetID: id)
        isEnabled = storage.bool("enabled", default: true)
    }

    func start() async { history.start() }

    /// Turning the widget off also forgets what it kept.
    func stop() {
        history.stop()
        history.clear()
    }

    /// ↑ and ↓ pick a text, and Return copies it and closes the island, ready to paste.
    var keyCommands: [KeyCommand] {
        let history = history
        let island = island
        return [
            KeyCommand(.down, "Pick the next text") { history.moveSelection(by: 1) },
            KeyCommand(.up, "Pick the previous text") { history.moveSelection(by: -1) },
            KeyCommand(.return, "Copy it and close") {
                if history.copySelected() { island.close() }
            },
        ]
    }

    func page() -> some View { ClipboardPage(history: history) }
}

private struct ClipboardPage: View {
    let history: ClipboardHistory
    @State private var copied: ClipboardHistory.Item.ID?

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .undoBar(history.undo)
    }

    @ViewBuilder private var content: some View {
        if history.items.isEmpty {
            WidgetUnavailableView(
                title: "Nothing copied yet",
                message: "Texts you copy show up here. They stay in memory and are gone when Gili quits.",
                symbol: "doc.on.clipboard"
            )
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("\(history.items.count) copied")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear") { history.clearWithUndo() }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(history.items) { item in
                                ClipRow(item: item, isCopied: copied == item.id, isSelected: history.selectedID == item.id) {
                                    history.copy(item)
                                    copied = history.items.first?.id
                                } remove: {
                                    history.remove(item)
                                }
                                .id(item.id)
                            }
                        }
                    }
                    .scrollIndicators(.never)
                    .onChange(of: history.selectedID) {
                        guard let id = history.selectedID else { return }
                        withAnimation(.smooth(duration: 0.2)) { proxy.scrollTo(id) }
                    }
                }
            }
        }
    }
}

private struct ClipRow: View {
    let item: ClipboardHistory.Item
    let isCopied: Bool
    let isSelected: Bool
    let copy: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: copy) {
                HStack(spacing: 8) {
                    Text(item.text.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.callout)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(isCopied ? "Copied" : TimeFormat.shared.string(item.copiedAt))
                        .font(.caption2)
                        .foregroundStyle(isCopied ? .green : .secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Copy again")
            Button(action: remove) { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .help("Remove")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.white.opacity(isSelected ? 0.16 : 0.06), in: RoundedRectangle(cornerRadius: 8))
    }
}
