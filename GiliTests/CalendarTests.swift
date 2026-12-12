import Foundation
import Testing
@testable import Gili

struct CalendarTests {
    private let now = Date(timeIntervalSince1970: 1_797_044_400)

    private func meeting(_ id: String, startsIn minutes: Double, length: Double = 30) -> Meeting {
        let start = now.addingTimeInterval(minutes * 60)
        return Meeting(id: id, title: id, start: start, end: start.addingTimeInterval(length * 60))
    }

    @Test func nextSkipsEndedMeetings() {
        let meetings = [meeting("ended", startsIn: -60), meeting("now", startsIn: -10), meeting("later", startsIn: 30)]
        #expect(CalendarService.next(in: meetings, now: now)?.id == "now")
        #expect(CalendarService.next(in: [meeting("ended", startsIn: -60)], now: now) == nil)
    }

    @Test func soonIsWithinTenMinutesBeforeTheStart() {
        #expect(CalendarService.soon(in: [meeting("a", startsIn: 8)], now: now)?.id == "a")
        #expect(CalendarService.soon(in: [meeting("a", startsIn: 10)], now: now)?.id == "a")
        #expect(CalendarService.soon(in: [meeting("a", startsIn: 11)], now: now) == nil)
        // Once it has started, the peek goes back to whatever else wants it.
        #expect(CalendarService.soon(in: [meeting("a", startsIn: -1)], now: now) == nil)
    }

    @Test func findsJoinLinks() {
        #expect(CalendarService.joinURL(in: [nil, "Room 3", "Join: https://meet.google.com/abc-defg-hij\nThanks"])?.absoluteString
            == "https://meet.google.com/abc-defg-hij")
        #expect(CalendarService.joinURL(in: ["https://us02web.zoom.us/j/123456789?pwd=xyz"])?.host() == "us02web.zoom.us")
        #expect(CalendarService.joinURL(in: ["<https://teams.microsoft.com/l/meetup-join/19%3ameeting_x/0?context=1>"])?.host() == "teams.microsoft.com")
        #expect(CalendarService.joinURL(in: ["https://example.com/agenda", nil]) == nil)
    }

    @Test func eventURLComesFirst() {
        let url = CalendarService.joinURL(in: ["https://meet.google.com/aaa-bbbb-ccc", "https://zoom.us/j/1"])
        #expect(url?.host() == "meet.google.com")
    }
}
