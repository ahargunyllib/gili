import Foundation
import Testing
@testable import Gili

struct PresenceTests {
    private func presence() -> Presence {
        let presence = Presence()
        presence.checkEvery = .milliseconds(10)
        return presence
    }

    @Test func anyOfLockSleepOrLowPowerIsAway() {
        let presence = presence()
        #expect(!presence.isAway)
        presence.isLocked = true
        #expect(presence.isAway)
        presence.isLocked = false
        presence.displayAsleep = true
        #expect(presence.isAway)
        presence.displayAsleep = false
        presence.lowPower = true
        #expect(presence.isAway)
        presence.lowPower = false
        #expect(!presence.isAway)
        #expect(presence.awayCount == 3)
    }

    @Test func whenHereWaitsUntilBack() async {
        let presence = presence()
        presence.isLocked = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            presence.isLocked = false
        }
        let clock = ContinuousClock()
        let start = clock.now
        await presence.whenHere()
        #expect(clock.now - start >= .milliseconds(70))
        #expect(!presence.isAway)
    }

    @Test func sleepEndsEarlyWhenTheMacGoesAway() async {
        let presence = presence()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(50))
            presence.isLocked = true
        }
        let clock = ContinuousClock()
        let start = clock.now
        await presence.sleep(for: .seconds(30))
        #expect(clock.now - start < .seconds(5))
        #expect(presence.isAway)
    }

    @Test func sleepRunsItsFullTimeWhileHere() async {
        let presence = presence()
        let clock = ContinuousClock()
        let start = clock.now
        await presence.sleep(for: .milliseconds(60))
        #expect(clock.now - start >= .milliseconds(60))
    }
}
