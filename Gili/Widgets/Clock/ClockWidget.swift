import SwiftUI

/// A placeholder widget that proves the pipeline: a tab, a page and a setting.
@Observable
final class ClockWidget: GiliWidget {
    nonisolated let id = "clock"
    let title = "Clock"
    let symbol = "clock"

    private let storage: WidgetStorage

    var isEnabled: Bool {
        didSet { storage.set(isEnabled, for: "enabled") }
    }

    var showsSeconds: Bool {
        didSet { storage.set(showsSeconds, for: "showsSeconds") }
    }

    init(_ context: WidgetContext) {
        storage = WidgetStorage(widgetID: id)
        isEnabled = storage.bool("enabled", default: true)
        showsSeconds = storage.bool("showsSeconds", default: false)
    }

    func start() async {}
    func stop() {}

    func page() -> some View {
        ClockPage(widget: self)
    }

    func settings() -> some View {
        Toggle("Show seconds", isOn: Binding(
            get: { self.showsSeconds },
            set: { self.showsSeconds = $0 }
        ))
    }
}

private struct ClockPage: View {
    let widget: ClockWidget

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: 4) {
                Text(context.date, format: timeFormat)
                    .font(.system(size: 56, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(context.date, format: .dateTime.weekday(.wide).day().month(.wide))
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var timeFormat: Date.FormatStyle {
        let base = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        return widget.showsSeconds ? base.second(.twoDigits) : base
    }
}
