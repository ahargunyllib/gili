import Testing
@testable import Gili

struct BatteryTests {
    private func reading(_ percent: Int, charger: Bool = false) -> BatteryReading {
        BatteryReading(percent: percent, onCharger: charger, isCharging: charger)
    }

    @Test func popsWhenCrossingDown() {
        #expect(BatteryEvent.events(from: reading(21), to: reading(20)) == [.low(20)])
        #expect(BatteryEvent.events(from: reading(20), to: reading(19)).isEmpty)
        #expect(BatteryEvent.events(from: reading(11), to: reading(10)) == [.low(10)])
        #expect(BatteryEvent.events(from: reading(25), to: reading(9)) == [.low(10)])
    }

    @Test func noLowPopOnTheCharger() {
        #expect(BatteryEvent.events(from: reading(21, charger: true), to: reading(20, charger: true)).isEmpty)
    }

    @Test func popsWhenPluggedIn() {
        #expect(BatteryEvent.events(from: reading(50), to: reading(50, charger: true)) == [.pluggedIn])
        #expect(BatteryEvent.events(from: reading(50, charger: true), to: reading(51, charger: true)).isEmpty)
    }

    @Test func firstReadingNeverPops() {
        #expect(BatteryEvent.events(from: nil, to: reading(5)).isEmpty)
    }

    /// CI Macs have no battery, so this only checks the range when there is one.
    @Test func readsThisMacsBattery() {
        if let reading = BatteryReading.current() {
            #expect((0...100).contains(reading.percent))
        }
    }
}
