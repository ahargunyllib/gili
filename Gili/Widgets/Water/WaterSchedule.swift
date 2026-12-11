import Foundation

/// When the next water reminder is due. Pure, so it can be tested without waiting.
struct WaterSchedule: Equatable {
    /// Minutes after midnight when reminders start, for example 08:00 = 480.
    var activeStart: Int
    /// Minutes after midnight when reminders stop, for example 22:00 = 1320.
    var activeEnd: Int
    var intervalMinutes: Int

    /// One interval after `reset`. If that falls outside active hours, the next
    /// active start instead, so reminders never come at night.
    func nextReminder(after reset: Date, calendar: Calendar) -> Date {
        let candidate = reset.addingTimeInterval(TimeInterval(intervalMinutes * 60))
        let minute = minutesAfterMidnight(candidate, calendar: calendar)
        if minute >= activeStart && minute < activeEnd {
            return candidate
        }
        let startOfDay = calendar.startOfDay(for: candidate)
        let todayStart = startOfDay.addingTimeInterval(TimeInterval(activeStart * 60))
        if minute < activeStart {
            return todayStart
        }
        return calendar.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart
    }

    func isActive(at date: Date, calendar: Calendar) -> Bool {
        let minute = minutesAfterMidnight(date, calendar: calendar)
        return minute >= activeStart && minute < activeEnd
    }

    private func minutesAfterMidnight(_ date: Date, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}
