import Foundation
import IOBluetooth
import Synchronization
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

    /// IOBluetooth sends "connected" on its own queue. That used to stop the app at once,
    /// because the handler was a main-actor method. A made-up device isn't headphones,
    /// so nothing pops; the test only checks that the call comes back. On a Mac without
    /// Bluetooth, like CI, making the device never returns, so the test gives up after 5 s.
    @Test(.timeLimit(.minutes(1))) @MainActor func bluetoothConnectOffTheMainThread() async {
        let monitor = BatteryMonitor(island: Island())
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let once = ResumeOnce(done)
            Thread {
                if let device = IOBluetoothDevice(addressString: "00-11-22-33-44-55") {
                    monitor.perform(NSSelectorFromString("deviceConnected:device:"), with: nil, with: device)
                }
                once.resume()
            }.start()
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { once.resume() }
        }
        #expect(monitor.headphones.isEmpty)
    }
}

struct VolumeTests {
    @Test func symbolFollowsTheLevel() {
        #expect(VolumeReading(level: 0, isMuted: false).symbol == "speaker.slash.fill")
        #expect(VolumeReading(level: 0.2, isMuted: false).symbol == "speaker.wave.1.fill")
        #expect(VolumeReading(level: 0.5, isMuted: false).symbol == "speaker.wave.2.fill")
        #expect(VolumeReading(level: 0.9, isMuted: false).symbol == "speaker.wave.3.fill")
        #expect(VolumeReading(level: 0.9, isMuted: true).symbol == "speaker.slash.fill")
    }

    @Test func mutedPopShowsAnEmptyBar() {
        let pop = VolumeMonitor.pop(for: VolumeReading(level: 0.7, isMuted: true))
        #expect(pop.title == "Muted")
        #expect(pop.level == 0)
        #expect(pop.key == VolumeMonitor.popKey)
    }

}

/// Resumes a continuation from whichever caller comes first.
nonisolated private final class ResumeOnce: Sendable {
    private let continuation: Mutex<CheckedContinuation<Void, Never>?>

    init(_ continuation: CheckedContinuation<Void, Never>) {
        self.continuation = Mutex(continuation)
    }

    func resume() {
        continuation.withLock { $0.take() }?.resume()
    }
}
