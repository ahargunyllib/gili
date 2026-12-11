import CoreLocation
import Foundation
import Testing
@testable import Gili

struct PrayerPlaceTests {
    private let catalog = PlaceCatalog.bundled()

    @Test func catalogHasEveryKemenagKabKota() throws {
        #expect(catalog.places.count == 518)
        let malang = try #require(catalog.place(id: PlaceCatalog.defaultPlaceID))
        #expect(malang.name == "KOTA MALANG")
        #expect(malang.timeZoneID == "Asia/Jakarta")
        #expect(Set(catalog.places.map(\.timeZoneID)) == ["Asia/Jakarta", "Asia/Makassar", "Asia/Jayapura"])
    }

    @Test func searchIgnoresCaseAndMatchesEveryWord() {
        let names = catalog.search("malang").map(\.name)
        #expect(names.contains("KOTA MALANG"))
        #expect(names.contains("KAB. MALANG"))
        #expect(catalog.search("kota malang").map(\.name) == ["KOTA MALANG"])
        #expect(catalog.search("   ").isEmpty)
    }

    @Test func nearestPlaceToAPoint() {
        // The Jayapura city centre.
        let place = catalog.nearest(to: CLLocation(latitude: -2.533, longitude: 140.717))
        #expect(place?.name == "KOTA JAYAPURA")
        #expect(place?.timeZoneID == "Asia/Jayapura")
    }

    @Test func nextPrayerIsLaterTodayOrTomorrowsFajr() throws {
        let malang = try #require(catalog.place(id: PlaceCatalog.defaultPlaceID))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = malang.timeZone

        let afternoon = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 14)))
        let next = try #require(PrayerService.nextPrayer(after: afternoon, at: malang))
        #expect(next.prayer == .asr)
        #expect(calendar.dateComponents([.hour, .minute], from: next.time) == DateComponents(hour: 14, minute: 52))

        let night = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 21)))
        let tomorrow = try #require(PrayerService.nextPrayer(after: night, at: malang))
        #expect(tomorrow.prayer == .fajr)
        #expect(calendar.component(.day, from: tomorrow.time) == 12)
    }

    @Test func displayNameReadsNaturally() {
        let place = PrayerPlace(id: "1", name: "KAB. MALANG", province: "JAWA TIMUR", latitude: 0, longitude: 0, timeZoneID: "Asia/Jakarta")
        #expect(place.displayName == "Kab. Malang")
    }
}

struct PrayerServiceTests {
    private func makeService() throws -> (PrayerService, Island, Calendar) {
        let defaults = try #require(UserDefaults(suiteName: "gili-prayer-\(UUID().uuidString)"))
        let island = Island()
        let service = PrayerService(storage: WidgetStorage(widgetID: "prayer", defaults: defaults), island: island)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(service.place?.timeZone)
        return (service, island, calendar)
    }

    private func at(_ calendar: Calendar, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: hour, minute: minute, second: second))!
    }

    @Test func countdownStartsFifteenMinutesBefore() throws {
        let (service, _, calendar) = try makeService()
        service.tick(at: at(calendar, 14, 30))
        #expect(service.countdown == nil)
        service.tick(at: at(calendar, 14, 40))
        #expect(service.countdown?.prayer == .asr)
        #expect(service.countdown?.minutes == 12)
    }

    @Test func popsOnceAtTheExactTime() throws {
        let (service, island, calendar) = try makeService()
        service.tick(at: at(calendar, 14, 51, 30))
        #expect(island.currentPop == nil)
        service.tick(at: at(calendar, 14, 52, 1))
        #expect(island.currentPop?.title == "Asr")
        island.dismissPop()
        service.tick(at: at(calendar, 14, 53))
        #expect(island.currentPop == nil)
    }

    @Test func noLatePopAfterSleep() throws {
        let (service, island, calendar) = try makeService()
        service.tick(at: at(calendar, 14, 0))
        service.tick(at: at(calendar, 16, 0))
        #expect(island.currentPop == nil)
    }
}
