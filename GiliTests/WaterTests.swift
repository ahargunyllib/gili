import Foundation
import Testing
@testable import Gili

struct WaterTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private let schedule = WaterSchedule(activeStart: 8 * 60, activeEnd: 22 * 60, intervalMinutes: 60)

    @Test func nextReminderIsOneIntervalLater() {
        #expect(schedule.nextReminder(after: date(11, 10, 15), calendar: calendar) == date(11, 11, 15))
    }

    @Test func noRemindersAtNight() {
        // 21:30 + 60 min is 22:30, after active hours: the next one is 08:00 tomorrow.
        #expect(schedule.nextReminder(after: date(11, 21, 30), calendar: calendar) == date(12, 8))
        // 05:00 + 60 min is 06:00, before active hours: 08:00 the same day.
        #expect(schedule.nextReminder(after: date(11, 5), calendar: calendar) == date(11, 8))
    }

    @Test func logKeepsOneFilePerDay() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "gili-water-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        var log = WaterLog(directory: directory)
        log.calendar = calendar
        log.setGlasses(3, on: date(11, 9))
        log.setGlasses(5, on: date(10, 9))

        #expect(log.glasses(on: date(11, 20)) == 3)
        #expect(FileManager.default.fileExists(atPath: directory.appending(path: "2026-12-11.json").path))
        let week = log.lastDays(7, endingOn: date(11, 9))
        #expect(week.count == 7)
        #expect(week.map(\.glasses).suffix(2) == [5, 3])
    }

    @Test func countNeverGoesBelowZero() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "gili-water-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = WaterLog(directory: directory)
        log.setGlasses(-1, on: .now)
        #expect(log.glasses(on: .now) == 0)
    }
}
