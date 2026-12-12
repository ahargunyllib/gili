import AppKit

/// Counts glasses and pops a reminder every interval during active hours.
/// Reminders pause while the screen is locked or asleep, and missed ones don't stack up:
/// on wake, the timer starts over.
@Observable
final class WaterService {
    var goalML: Int { didSet { storage.set(goalML, for: "goalML") } }
    var glassML: Int { didSet { storage.set(glassML, for: "glassML") } }
    var activeStartHour: Int { didSet { storage.set(activeStartHour, for: "activeStartHour"); restartTimer() } }
    var activeEndHour: Int { didSet { storage.set(activeEndHour, for: "activeEndHour"); restartTimer() } }
    var intervalMinutes: Int { didSet { storage.set(intervalMinutes, for: "intervalMinutes"); restartTimer() } }

    private(set) var todayGlasses = 0
    private(set) var history: [(date: Date, glasses: Int)] = []
    private(set) var nextReminder: Date?

    private let storage: WidgetStorage
    private let log: WaterLog
    private let island: Island
    private var calendar: Calendar { .current }
    private var timer: Task<Void, Never>?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var isRunning = false

    init(storage: WidgetStorage, island: Island) {
        self.storage = storage
        self.island = island
        log = WaterLog(directory: storage.directory)
        goalML = storage.int("goalML", default: 2000)
        glassML = storage.int("glassML", default: 250)
        activeStartHour = storage.int("activeStartHour", default: 8)
        activeEndHour = storage.int("activeEndHour", default: 22)
        intervalMinutes = storage.int("intervalMinutes", default: 60)
        refresh()
    }

    var goalGlasses: Int {
        max(1, Int((Double(goalML) / Double(max(glassML, 1))).rounded(.up)))
    }

    var schedule: WaterSchedule {
        WaterSchedule(activeStart: activeStartHour * 60, activeEnd: activeEndHour * 60, intervalMinutes: intervalMinutes)
    }

    // MARK: Lifecycle

    func start() {
        guard !isRunning else { return }
        isRunning = true
        refresh()
        observeSleepAndLock()
        restartTimer()
    }

    func stop() {
        isRunning = false
        timer?.cancel()
        timer = nil
        nextReminder = nil
        for (center, observer) in observers {
            center.removeObserver(observer)
        }
        observers.removeAll()
    }

    // MARK: Glasses

    /// Logs a glass and starts the reminder timer over.
    func addGlass() {
        Usage.record("water", "+1 glass")
        refresh()
        log.setGlasses(todayGlasses + 1, on: .now)
        refresh()
        restartTimer()
    }

    func removeGlass() {
        refresh()
        log.setGlasses(todayGlasses - 1, on: .now)
        refresh()
    }

    /// Reads today's count and the last 7 days from disk. Cheap; call it when the date may have changed.
    func refresh() {
        todayGlasses = log.glasses(on: .now)
        history = log.lastDays(7, endingOn: .now)
    }

    // MARK: Reminders

    private func restartTimer() {
        timer?.cancel()
        guard isRunning else { return }
        let next = schedule.nextReminder(after: .now, calendar: calendar)
        nextReminder = next
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, next.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self?.remind()
        }
    }

    private func remind() {
        refresh()
        if schedule.isActive(at: .now, calendar: calendar) {
            island.pop(Pop(
                source: "water",
                symbol: "drop.fill",
                title: "Drink water 💧",
                detail: "\(todayGlasses)/\(goalGlasses) glasses",
                duration: .seconds(10),
                action: PopAction(title: "+1 glass") { [weak self] in self?.addGlass() }
            ))
        }
        restartTimer()
    }

    private func pause() {
        timer?.cancel()
        timer = nil
        nextReminder = nil
    }

    private func resume() {
        refresh()
        restartTimer()
    }

    private func observeSleepAndLock() {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        let pauses: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.willSleepNotification),
            (workspace, NSWorkspace.screensDidSleepNotification),
            (distributed, Notification.Name("com.apple.screenIsLocked")),
        ]
        let resumes: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.didWakeNotification),
            (workspace, NSWorkspace.screensDidWakeNotification),
            (distributed, Notification.Name("com.apple.screenIsUnlocked")),
        ]
        for (center, name) in pauses {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.pause() }
            }
            observers.append((center, observer))
        }
        for (center, name) in resumes {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resume() }
            }
            observers.append((center, observer))
        }
    }
}
