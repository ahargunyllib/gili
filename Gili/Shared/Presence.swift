import AppKit
import os

/// Whether I'm at the Mac. While the screen is locked, the display sleeps or Low Power Mode
/// is on, the Mac is "away", and widgets that poll (markets, AI usage, agents, lyrics) rest.
/// When I'm back, each one reads once, then goes on as before.
///
/// A polling loop looks like this:
///
///     while !Task.isCancelled {
///         await Presence.shared.whenHere()
///         await refresh()
///         await Presence.shared.sleep(for: interval)
///     }
@Observable
final class Presence {
    static let shared = Presence()

    var isLocked = false { didSet { changed() } }
    var displayAsleep = false { didSet { changed() } }
    var lowPower = false { didSet { changed() } }

    var isAway: Bool { isLocked || displayAsleep || lowPower }

    /// Counts each time the Mac goes away, so a sleeping poller notices a short absence.
    private(set) var awayCount = 0

    /// How often a waiting poller looks again. Tests make it short.
    @ObservationIgnored var checkEvery: Duration = .seconds(2)

    private var wasAway = false
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private static let log = Logger(subsystem: "dev.ahargunyllib.gili", category: "presence")

    /// Starts listening for lock, display sleep and Low Power Mode. The app calls it once.
    func start() {
        guard observers.isEmpty else { return }
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, "com.apple.screenIsLocked") { $0.isLocked = true }
        observe(distributed, "com.apple.screenIsUnlocked") { $0.isLocked = false }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.screensDidSleepNotification.rawValue) { $0.displayAsleep = true }
        observe(workspace, NSWorkspace.screensDidWakeNotification.rawValue) { $0.displayAsleep = false }
        observe(NotificationCenter.default, Notification.Name.NSProcessInfoPowerStateDidChange.rawValue) {
            $0.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    private func observe(_ center: NotificationCenter, _ name: String, _ update: @escaping @MainActor @Sendable (Presence) -> Void) {
        let observer = center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                update(self)
            }
        }
        observers.append((center, observer))
    }

    private func changed() {
        guard isAway != wasAway else { return }
        wasAway = isAway
        if isAway {
            awayCount += 1
            Self.log.info("Away (locked: \(self.isLocked), display asleep: \(self.displayAsleep), low power: \(self.lowPower)). Polling rests.")
        } else {
            Self.log.info("Back. Polling goes on.")
        }
    }

    /// Returns at once while I'm here. While away, it waits until I'm back.
    func whenHere() async {
        while isAway && !Task.isCancelled {
            try? await Task.sleep(for: checkEvery)
        }
    }

    /// Sleeps like `Task.sleep`, but returns early once the Mac goes away, so the caller's
    /// next `whenHere()` waits, then reads as soon as I'm back.
    func sleep(for duration: Duration) async {
        let start = awayCount
        let clock = ContinuousClock()
        let deadline = clock.now + duration
        while !Task.isCancelled {
            if isAway || awayCount != start { return }
            let left = deadline - clock.now
            guard left > .zero else { return }
            try? await Task.sleep(for: min(left, checkEvery))
        }
    }
}
