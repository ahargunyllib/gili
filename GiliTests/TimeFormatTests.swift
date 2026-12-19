import Foundation
import Testing
@testable import Gili

struct TimeFormatTests {
    private let afternoon: Date = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 14, minute: 30, second: 5))!
    }()
    private let utc = TimeZone(identifier: "UTC")!

    private func format(_ clock: ClockStyle, _ locale: String, seconds: Bool = false) -> String {
        afternoon.formatted(TimeFormat.style(for: clock, locale: Locale(identifier: locale), seconds: seconds, timeZone: utc))
    }

    @Test func twentyFourHourOverridesA12HourLocale() {
        #expect(format(.twentyFourHour, "en_US") == "14:30")
        #expect(format(.twentyFourHour, "en_US", seconds: true) == "14:30:05")
    }

    @Test func twelveHourOverridesA24HourLocale() {
        let text = format(.twelveHour, "en_GB")
        #expect(text.hasPrefix("2:30"))
        #expect(!text.contains("14"))
    }

    @Test func systemFollowsTheLocale() {
        #expect(format(.system, "en_GB") == "14:30")
        #expect(format(.system, "en_US").hasPrefix("2:30"))
    }

    @Test func clockSettingIsSaved() {
        let defaults = UserDefaults(suiteName: "TimeFormatTests")!
        defaults.removePersistentDomain(forName: "TimeFormatTests")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.clock == .system)
        settings.clock = .twentyFourHour
        #expect(AppSettings(defaults: defaults).clock == .twentyFourHour)
        settings.reset()
        #expect(settings.clock == .system)
        TimeFormat.shared.clock = .system
    }
}
