import SwiftUI

/// Today's next meeting, with a countdown in peek and a Join button.
@Observable
final class CalendarWidget: GiliWidget {
    nonisolated let id = "calendar"
    let title = "Calendar"
    let symbol = "calendar"

    let service: CalendarService
    private let storage: WidgetStorage

    var isEnabled: Bool {
        didSet { storage.set(isEnabled, for: "enabled") }
    }

    init(_ context: WidgetContext) {
        storage = WidgetStorage(widgetID: id)
        isEnabled = storage.bool("enabled", default: true)
        service = CalendarService(island: context.island)
    }

    func start() async { await service.start() }
    func stop() { service.stop() }

    var peekPriority: Int { PeekPriority.meetingSoon }

    var peek: PeekContent? {
        guard let meeting = service.soon else { return nil }
        let minutes = Int((meeting.start.timeIntervalSince(service.now) / 60).rounded(.up))
        return PeekContent {
            Text(meeting.title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        } trailing: {
            Text("\(minutes)m")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(.orange)
        }
    }

    func page() -> some View { CalendarPage(service: service) }
}

private struct CalendarPage: View {
    let service: CalendarService

    var body: some View {
        switch service.state {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .unavailable(let message):
            WidgetUnavailableView(title: "Calendar unavailable", message: message, symbol: "calendar")
        case .ready where service.meetings.isEmpty:
            WidgetUnavailableView(title: "Nothing left today", message: "No more meetings on your calendars.", symbol: "calendar")
        case .ready:
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(service.meetings) { meeting in
                        MeetingRow(meeting: meeting, now: service.now, isNext: meeting.id == service.next?.id) {
                            service.join(meeting)
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }
}

private struct MeetingRow: View {
    let meeting: Meeting
    let now: Date
    let isNext: Bool
    let join: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Capsule()
                .fill(meeting.color.map(Color.init(nsColor:)) ?? .secondary)
                .frame(width: 4, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(meeting.title)
                    .font(.callout.weight(isNext ? .semibold : .regular))
                    .lineLimit(1)
                Text(detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if meeting.joinURL != nil {
                Button("Join", action: join)
                    .buttonStyle(IslandButtonStyle(prominent: isNext))
                    .tint(.blue)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.white.opacity(isNext ? 0.1 : 0.05), in: RoundedRectangle(cornerRadius: 10))
    }

    private var detail: String {
        let time = "\(TimeFormat.shared.string(meeting.start)) – \(TimeFormat.shared.string(meeting.end))"
        if meeting.start <= now { return "\(time) · Now" }
        let minutes = Int((meeting.start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes < 60 { return "\(time) · in \(minutes)m" }
        return time
    }
}

extension CalendarWidget {
    func loadSample() { service.loadSample() }
}
