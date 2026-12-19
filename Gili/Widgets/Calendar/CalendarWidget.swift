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
    /// The day the list starts at. Nil: today.
    @State private var selectedDay: Date?

    var body: some View {
        switch service.state {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .unavailable(let message):
            WidgetUnavailableView(title: "Calendar unavailable", message: message, symbol: "calendar")
        case .ready:
            HStack(alignment: .top, spacing: 18) {
                MonthGrid(service: service, selectedDay: $selectedDay)
                    .frame(width: 210)
                EventList(service: service, from: selectedDay ?? service.now)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onChange(of: Calendar.current.startOfDay(for: service.now)) { selectedDay = nil }
        }
    }
}

/// Today's date over a five-week grid from this Monday, with a dot under each day that has
/// an event. Clicking a day starts the list there.
private struct MonthGrid: View {
    let service: CalendarService
    @Binding var selectedDay: Date?

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: service.now)
        let days = CalendarWeeks.days(around: service.now)
        let busy = CalendarWeeks.busyDays(in: service.events)
        let selected = selectedDay.map(calendar.startOfDay(for:)) ?? today

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(service.now.formatted(.dateTime.day()))
                    .font(.system(size: 26, weight: .semibold))
                VStack(alignment: .leading, spacing: 0) {
                    Text(service.now.formatted(.dateTime.weekday(.wide)))
                        .font(.callout.weight(.semibold))
                    Text(service.now.formatted(.dateTime.month(.wide).year()))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Grid(horizontalSpacing: 2, verticalSpacing: 1) {
                GridRow {
                    ForEach(Array(Self.weekdayLetters.enumerated()), id: \.offset) { _, letter in
                        Text(letter)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity)
                    }
                }
                ForEach(0..<CalendarWeeks.weekCount, id: \.self) { week in
                    GridRow {
                        ForEach(days[(week * 7)..<min(week * 7 + 7, days.count)], id: \.self) { day in
                            DayCell(
                                day: day,
                                isToday: day == today,
                                isSelected: day == selected,
                                isPast: day < today,
                                isBusy: busy.contains(day)
                            ) {
                                selectedDay = day == today ? nil : day
                            }
                        }
                    }
                }
            }
        }
    }

    /// M T W T F S S, in the order of a Monday week.
    static var weekdayLetters: [String] {
        let symbols = Calendar.current.veryShortStandaloneWeekdaySymbols
        return Array(symbols[1...] + symbols[..<1])
    }
}

private struct DayCell: View {
    let day: Date
    let isToday: Bool
    let isSelected: Bool
    let isPast: Bool
    let isBusy: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(spacing: 1) {
                Text(day.formatted(.dateTime.day()))
                    .font(.caption.monospacedDigit().weight(isToday ? .bold : .regular))
                    .foregroundStyle(isPast ? .tertiary : .primary)
                    .frame(width: 22, height: 20)
                    .background {
                        if isSelected {
                            Circle().fill(isToday ? Color.accentColor.opacity(0.9) : .white.opacity(0.18))
                        } else if isToday {
                            Circle().stroke(.white.opacity(0.5), lineWidth: 1)
                        }
                    }
                Circle()
                    .fill(isBusy ? Color.secondary : .clear)
                    .frame(width: 3, height: 3)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isPast)
    }
}

/// The events from a day to the end of the five weeks, under a heading for each day.
private struct EventList: View {
    let service: CalendarService
    let from: Date

    var body: some View {
        let calendar = Calendar.current
        let shown = CalendarWeeks.events(service.events, from: from, now: service.now)
        let groups = Dictionary(grouping: shown) { calendar.startOfDay(for: max($0.start, calendar.startOfDay(for: from))) }
        let days = groups.keys.sorted()

        if shown.isEmpty {
            WidgetUnavailableView(title: "Nothing coming up", message: "No events in the next five weeks.", symbol: "calendar")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(days, id: \.self) { day in
                        Text(Self.heading(for: day, now: service.now))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, day == days.first ? 0 : 6)
                        ForEach(groups[day] ?? []) { meeting in
                            MeetingRow(meeting: meeting, now: service.now, isNext: meeting.id == service.next?.id) {
                                service.join(meeting)
                            }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
            .id(calendar.startOfDay(for: from))
        }
    }

    /// "Today", "Tomorrow", or "Mon 21 Dec".
    static func heading(for day: Date, now: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(day, inSameDayAs: tomorrow) { return "Tomorrow" }
        return day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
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
        if meeting.isAllDay { return "All day" }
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
