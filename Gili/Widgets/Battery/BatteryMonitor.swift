import Foundation
import IOBluetooth
import IOKit.ps

/// One reading of the Mac's battery.
nonisolated struct BatteryReading: Equatable, Sendable {
    /// From 0 to 100.
    var percent: Int
    var onCharger: Bool
    var isCharging: Bool

    /// The Mac's internal battery now, or nil on a Mac without one.
    static func current() -> BatteryReading? {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let capacity = description[kIOPSCurrentCapacityKey] as? Int,
                  let max = description[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return BatteryReading(
                percent: capacity * 100 / max,
                onCharger: description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                isCharging: description[kIOPSIsChargingKey] as? Bool ?? false
            )
        }
        return nil
    }
}

/// What changed between two readings that deserves a pop.
nonisolated enum BatteryEvent: Equatable {
    case low(Int)
    case pluggedIn

    /// The levels that pop on the way down.
    static let lowLevels = [20, 10]

    static func events(from old: BatteryReading?, to new: BatteryReading) -> [BatteryEvent] {
        guard let old else { return [] }
        var events: [BatteryEvent] = []
        if new.onCharger && !old.onCharger { events.append(.pluggedIn) }
        if !new.onCharger {
            // Only the lowest level crossed pops, so a jump from 25% to 9% pops once.
            if let level = lowLevels.filter({ new.percent <= $0 && old.percent > $0 }).min() {
                events.append(.low(level))
            }
        }
        return events
    }
}

/// Watches the battery and Bluetooth headphones, and pops on changes.
@Observable
final class BatteryMonitor: NSObject {
    private(set) var reading: BatteryReading?
    /// Headphones (AirPods and the like) connected now, by name.
    private(set) var headphones: [String] = []

    private let island: Island
    private var powerSource: CFRunLoopSource?
    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [IOBluetoothUserNotification] = []
    /// Connect notifications right after starting are devices that were already on.
    private var quietUntil = Date.distantPast

    init(island: Island) {
        self.island = island
    }

    func start() {
        guard powerSource == nil else { return }
        reading = BatteryReading.current()
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<BatteryMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.powerChanged() }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            powerSource = source
        }
        Task { await watchHeadphones() }
    }

    /// IOBluetooth sets itself up the first time it's used, and that setup waits on a
    /// semaphore (and on the Bluetooth permission) that hangs the main thread. So it is
    /// set up once on a background thread, and the real notification is made after.
    private func watchHeadphones() async {
        await Task.detached {
            IOBluetoothDevice.register(forConnectNotifications: NSNull(), selector: #selector(NSObject.description))?.unregister()
        }.value
        guard powerSource != nil, connectNotification == nil else { return }
        quietUntil = Date.now.addingTimeInterval(2)
        connectNotification = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(deviceConnected(_:device:)))
    }

    func stop() {
        if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .defaultMode) }
        powerSource = nil
        connectNotification?.unregister()
        connectNotification = nil
        disconnectNotifications.forEach { $0.unregister() }
        disconnectNotifications.removeAll()
        headphones.removeAll()
    }

    func powerChanged() {
        guard let new = BatteryReading.current() else { return }
        for event in BatteryEvent.events(from: reading, to: new) {
            switch event {
            case .low(let level):
                island.pop(Pop(source: "battery", symbol: level <= 10 ? "battery.0percent" : "battery.25percent", title: "Battery \(new.percent)%", detail: "Plug in soon", duration: .seconds(6)))
            case .pluggedIn:
                island.pop(Pop(source: "battery", symbol: "bolt.fill", title: "Charging", detail: "\(new.percent)%"))
            }
        }
        reading = new
    }

    /// True for Bluetooth headphones and headsets, like AirPods.
    nonisolated private static func isHeadphones(_ device: IOBluetoothDevice) -> Bool {
        device.deviceClassMajor == UInt32(kBluetoothDeviceClassMajorAudio)
    }

    // IOBluetooth calls the next two on its own queue, not on the main thread. So they are
    // nonisolated and hand the work to the main thread: a main-actor method called on
    // another queue stops the app, because Swift checks the thread at run time.

    @objc nonisolated private func deviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard Self.isHeadphones(device) else { return }
        let name = device.name ?? "Headphones"
        let device = BluetoothObject(device)
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.headphonesConnected(name: name, device: device.value) }
        }
    }

    @objc nonisolated private func deviceDisconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let name = device.name ?? "Headphones"
        let notification = BluetoothObject(notification)
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.headphonesDisconnected(name: name, notification: notification.value) }
        }
    }

    private func headphonesConnected(name: String, device: IOBluetoothDevice) {
        if !headphones.contains(name) { headphones.append(name) }
        if let disconnect = device.register(forDisconnectNotification: self, selector: #selector(deviceDisconnected(_:device:))) {
            disconnectNotifications.append(disconnect)
        }
        guard Date.now > quietUntil else { return }
        island.pop(Pop(source: "battery", symbol: "airpods", title: name, detail: "Connected"))
    }

    private func headphonesDisconnected(name: String, notification: IOBluetoothUserNotification) {
        notification.unregister()
        disconnectNotifications.removeAll { $0 === notification }
        headphones.removeAll { $0 == name }
        island.pop(Pop(source: "battery", symbol: "airpods", title: name, detail: "Disconnected"))
    }
}

/// Carries an IOBluetooth object from IOBluetooth's queue to the main thread.
/// IOBluetooth's classes aren't marked Sendable, but it hands them to us on its own queue.
nonisolated private struct BluetoothObject<Value: AnyObject>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}
