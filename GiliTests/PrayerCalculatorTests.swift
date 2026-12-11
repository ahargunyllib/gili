import Foundation
import Testing
@testable import Gili

/// Checks the calculation against Kemenag's published schedule for Kota Malang:
/// December 2026, January 2027 and June 2027 (the solstices are the hardest months).
struct PrayerCalculatorTests {
    private struct Fixture: Decodable {
        let days: [String: [String: String]]
    }

    private static let malang = (latitude: -7.96893041, longitude: 112.632727716)
    private static let fields: [Prayer: String] = [
        .fajr: "subuh", .sunrise: "terbit", .dhuhr: "dzuhur", .asr: "ashar", .maghrib: "maghrib", .isha: "isya",
    ]

    private func loadFixture() throws -> Fixture {
        let bundle = Bundle(for: BundleToken.self)
        let url = try #require(bundle.url(forResource: "kemenag-kota-malang", withExtension: "json"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    private func minutes(_ text: String) -> Int {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        return parts[0] * 60 + parts[1]
    }

    @Test func everyTimeMatchesKemenagWithinOneMinute() throws {
        let fixture = try loadFixture()
        #expect(fixture.days.count == 92)
        var exact = 0
        var total = 0
        for (date, expected) in fixture.days {
            let parts = date.split(separator: "-").compactMap { Int($0) }
            let computed = PrayerCalculator.minutesAfterMidnight(
                year: parts[0], month: parts[1], day: parts[2],
                latitude: Self.malang.latitude, longitude: Self.malang.longitude, utcOffsetHours: 7
            )
            for (prayer, field) in Self.fields {
                let want = minutes(try #require(expected[field]))
                let got = try #require(computed[prayer])
                #expect(abs(got - want) <= 1, "\(date) \(prayer.title): got \(got / 60):\(got % 60), Kemenag \(field) \(expected[field]!)")
                total += 1
                if got == want { exact += 1 }
            }
        }
        // Nearly all times match to the minute; the rest are one minute off.
        #expect(Double(exact) / Double(total) > 0.95)
    }

    @Test func timesAreDatesInThePlacesTimeZone() throws {
        let place = PrayerPlace(
            id: "1634", name: "KOTA MALANG", province: "JAWA TIMUR",
            latitude: Self.malang.latitude, longitude: Self.malang.longitude, timeZoneID: "Asia/Jakarta"
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = place.timeZone
        let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 9)))
        let times = PrayerCalculator.times(on: day, at: place)
        let asr = try #require(times[.asr])
        let parts = calendar.dateComponents([.hour, .minute], from: asr)
        // Kemenag: Asr 14:52 on 11 December 2026.
        #expect(parts.hour == 14)
        #expect(parts.minute == 52)
        #expect(Prayer.allCases.allSatisfy { times[$0] != nil })
    }

    @Test func julianDateOfJ2000() {
        #expect(PrayerCalculator.julianDate(year: 2000, month: 1, day: 1) == 2451544.5)
    }
}

private final class BundleToken {}
