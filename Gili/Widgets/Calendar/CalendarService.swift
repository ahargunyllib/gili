import AppKit
import EventKit

/// One event today, copied out of EventKit so views and tests don't need the store.
struct Meeting: Identifiable, Equatable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var color: NSColor?
    /// A Meet, Zoom or Teams link found in the event.
    var joinURL: URL?
    var isAllDay = false
}

/// The five weeks the Calendar page shows, from this week's Monday.
enum CalendarWeeks {
    static let weekCount = 5

    /// A calendar whose weeks start on Monday.
    static func mondayCalendar(_ base: Calendar = .current) -> Calendar {
        var calendar = base
        calendar.firstWeekday = 2
        return calendar
    }

    /// The 35 days, from this week's Monday.
    static func days(around now: Date, calendar base: Calendar = .current) -> [Date] {
        let calendar = mondayCalendar(base)
        guard let monday = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        return (0..<(weekCount * 7)).compactMap { calendar.date(byAdding: .day, value: $0, to: monday) }
    }

    /// The days that have at least one event, as the start of each day.
    static func busyDays(in events: [Meeting], calendar: Calendar = .current) -> Set<Date> {
        var days: Set<Date> = []
        for event in events {
            var day = calendar.startOfDay(for: event.start)
            // An event that runs over several days marks each of them.
            while day < event.end {
                days.insert(day)
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
        }
        return days
    }

    /// The events from `day` on: from now when `day` is today, from its start otherwise.
    static func events(_ events: [Meeting], from day: Date, now: Date, calendar: Calendar = .current) -> [Meeting] {
        let start = max(calendar.startOfDay(for: day), now)
        return events.filter { $0.end > start }
    }
}

/// Reads today's events from every calendar. Read only: Gili never changes an event.
@Observable
final class CalendarService {
    /// How long before a meeting it takes the peek.
    static let peekLead: TimeInterval = 10 * 60

    enum State: Equatable {
        case loading
        case ready
        case unavailable(String)
    }

    private(set) var state: State = .loading
    /// The rest of today's timed events, by start time.
    private(set) var meetings: [Meeting] = []
    /// Every event that hasn't ended, through the end of the five weeks, by start time.
    private(set) var events: [Meeting] = []
    /// Moved on every few seconds, so the countdown and the peek stay current.
    private(set) var now = Date()

    private let island: Island
    private let store = EKEventStore()
    private var ticker: Task<Void, Never>?
    private var changes: (any NSObjectProtocol)?
    /// Meetings that already popped at their start.
    private var popped: Set<String> = []

    init(island: Island) {
        self.island = island
    }

    /// The next meeting that hasn't ended.
    var next: Meeting? { Self.next(in: meetings, now: now) }

    /// The meeting that starts within `peekLead`, if any.
    var soon: Meeting? { Self.soon(in: meetings, now: now) }

    func start() async {
        guard ticker == nil else { return }
        do {
            guard try await store.requestFullAccessToEvents() else {
                state = .unavailable("Allow Gili in System Settings > Privacy & Security > Calendars.")
                return
            }
        } catch {
            state = .unavailable("Calendar access failed: \(error.localizedDescription)")
            return
        }
        reload()
        changes = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        ticker = Task { [weak self] in
            var lastDay = Calendar.current.startOfDay(for: .now)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self else { return }
                self.now = .now
                let day = Calendar.current.startOfDay(for: self.now)
                if day != lastDay {
                    lastDay = day
                    self.reload()
                }
                self.popStarted()
            }
        }
    }

    func stop() {
        ticker?.cancel()
        ticker = nil
        if let changes { NotificationCenter.default.removeObserver(changes) }
        changes = nil
    }

    func join(_ meeting: Meeting) {
        Usage.record("calendar", "Join meeting")
        guard let url = meeting.joinURL else { return }
        NSWorkspace.shared.open(url)
    }

    private func reload() {
        now = .now
        let calendar = Calendar.current
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let weeksEnd = CalendarWeeks.days(around: now).last.flatMap { calendar.date(byAdding: .day, value: 1, to: $0) } ?? dayEnd
        // EventKit splits a long range itself, so one query covers the five weeks.
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-12 * 3600), end: weeksEnd, calendars: nil)
        events = store.events(matching: predicate)
            .filter { $0.status != .canceled && $0.endDate > now }
            .map { event in
                Meeting(
                    id: event.calendarItemIdentifier + "@\(event.startDate.timeIntervalSince1970)",
                    title: event.title ?? "Untitled",
                    start: event.startDate,
                    end: event.endDate,
                    color: event.calendar.flatMap { NSColor(cgColor: $0.cgColor) },
                    joinURL: Self.joinURL(in: [event.url?.absoluteString, event.location, event.notes]),
                    isAllDay: event.isAllDay
                )
            }
            .sorted { $0.start < $1.start }
        meetings = events.filter { !$0.isAllDay && $0.start < dayEnd }
        state = .ready
    }

    /// At a meeting's start, pops its title with a Join button when it has a link.
    private func popStarted() {
        for meeting in meetings where meeting.start <= now && now.timeIntervalSince(meeting.start) < 60 && !popped.contains(meeting.id) {
            popped.insert(meeting.id)
            island.pop(Pop(
                source: "calendar",
                symbol: "calendar",
                title: meeting.title,
                detail: "Starting now",
                duration: .seconds(10),
                action: meeting.joinURL == nil ? nil : PopAction(title: "Join") { [weak self] in self?.join(meeting) }
            ))
        }
    }

    // MARK: Rules

    static func next(in meetings: [Meeting], now: Date) -> Meeting? {
        meetings.filter { $0.end > now }.min { $0.start < $1.start }
    }

    static func soon(in meetings: [Meeting], now: Date) -> Meeting? {
        guard let next = next(in: meetings, now: now) else { return nil }
        let lead = next.start.timeIntervalSince(now)
        return lead > 0 && lead <= peekLead ? next : nil
    }

    private static let joinPattern = try! NSRegularExpression(
        pattern: #"https://(?:[\w-]+\.)?(?:meet\.google\.com/[a-z0-9-]+|zoom\.us/(?:j|my)/[^\s<>"]+|teams\.microsoft\.com/l/meetup-join/[^\s<>"]+|teams\.live\.com/meet/[^\s<>"]+)"#,
        options: [.caseInsensitive]
    )

    /// The first Meet, Zoom or Teams link in the texts, in order.
    static func joinURL(in texts: [String?]) -> URL? {
        for text in texts.compactMap({ $0 }) {
            let range = NSRange(text.startIndex..., in: text)
            if let match = joinPattern.firstMatch(in: text, range: range), let found = Range(match.range, in: text) {
                return URL(string: String(text[found]))
            }
        }
        return nil
    }
}

extension CalendarService {
    /// Made-up weeks for render mode, with a meeting in eight minutes.
    func loadSample() {
        // The first meeting starts on the hour, eight minutes from the made-up now.
        let calendar = Calendar.current
        let hour = calendar.dateInterval(of: .hour, for: .now)?.end ?? .now
        let today = calendar.startOfDay(for: hour)
        func event(_ id: String, _ title: String, day: Int, hour clock: Double, for minutes: Double, color: NSColor, allDay: Bool = false) -> Meeting {
            let base = calendar.date(byAdding: .day, value: day, to: today) ?? today
            let begin = allDay ? base : base.addingTimeInterval(clock * 3600)
            let end = allDay ? (calendar.date(byAdding: .day, value: 1, to: base) ?? base) : begin.addingTimeInterval(minutes * 60)
            return Meeting(id: id, title: title, start: begin, end: end, color: color, isAllDay: allDay)
        }
        now = hour.addingTimeInterval(-8 * 60)
        let first = Meeting(id: "1", title: "Design review", start: hour, end: hour.addingTimeInterval(30 * 60), color: .systemBlue)
        events = [
            first,
            event("2", "Lunch with Sari", day: 1, hour: 12, for: 60, color: .systemGreen),
            event("3", "Weekly planning", day: 1, hour: 15, for: 45, color: .systemOrange),
            event("4", "Dentist", day: 3, hour: 10, for: 30, color: .systemPink),
            event("5", "Team offsite", day: 9, hour: 0, for: 0, color: .systemPurple, allDay: true),
            event("6", "Quarterly review", day: 16, hour: 14, for: 90, color: .systemBlue),
        ]
        meetings = [first]
        state = .ready
    }
}
