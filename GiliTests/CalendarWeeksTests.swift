import Foundation
import Testing
@testable import Gili

struct CalendarWeeksTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int = 9, month: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func event(_ id: String, from start: Date, hours: Double = 1) -> Meeting {
        Meeting(id: id, title: id, start: start, end: start.addingTimeInterval(hours * 3600))
    }

    @Test func fiveWeeksFromThisMonday() {
        // Saturday 19 December 2026.
        let days = CalendarWeeks.days(around: date(19), calendar: calendar)
        #expect(days.count == 35)
        #expect(days.first == calendar.startOfDay(for: date(14)))
        #expect(calendar.component(.weekday, from: days[0]) == 2)
        #expect(days.last == calendar.date(from: DateComponents(year: 2027, month: 1, day: 17)))
    }

    @Test func aMondayStartsItsOwnWeek() {
        let days = CalendarWeeks.days(around: date(14, 8), calendar: calendar)
        #expect(days.first == calendar.startOfDay(for: date(14)))
    }

    @Test func busyDaysIncludeEachDayOfALongEvent() {
        let busy = CalendarWeeks.busyDays(in: [
            event("a", from: date(20)),
            event("trip", from: date(22, 0), hours: 48),
        ], calendar: calendar)
        let expected = [20, 22, 23].map { calendar.startOfDay(for: date($0)) }
        #expect(busy == Set(expected))
    }

    @Test func listStartsAtTheChosenDay() {
        let now = date(19, 12)
        let events = [
            event("ended", from: date(19, 8)),
            event("later today", from: date(19, 15)),
            event("monday", from: date(21)),
        ]
        #expect(CalendarWeeks.events(events, from: now, now: now, calendar: calendar).map(\.id) == ["later today", "monday"])
        #expect(CalendarWeeks.events(events, from: date(21, 0), now: now, calendar: calendar).map(\.id) == ["monday"])
    }
}
