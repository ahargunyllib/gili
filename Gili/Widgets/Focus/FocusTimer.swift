import Foundation

/// A Pomodoro timer: a focus block, then a break that starts on its own. While it runs it
/// is a running task, so it shows in peek. Each block's end pops.
@Observable
final class FocusTimer {
    enum Phase: Equatable {
        case idle, focus, rest

        var title: String {
            switch self {
            case .idle: "Ready"
            case .focus: "Focus"
            case .rest: "Break"
            }
        }
    }

    private(set) var phase: Phase = .idle
    /// When the block ends. Nil while idle or paused.
    private(set) var endsAt: Date?
    /// The time left, kept while paused.
    private(set) var pausedLeft: TimeInterval?
    /// Focus blocks finished today.
    private(set) var doneToday: Int

    var focusMinutes: Int {
        didSet { storage.set(focusMinutes, for: "focusMinutes") }
    }

    var breakMinutes: Int {
        didSet { storage.set(breakMinutes, for: "breakMinutes") }
    }

    var isPaused: Bool { pausedLeft != nil }

    private let storage: WidgetStorage
    private let island: Island
    private let now: () -> Date
    private var task: RunningTask?
    private var ticker: Task<Void, Never>?

    init(storage: WidgetStorage, island: Island, now: @escaping () -> Date = Date.init) {
        self.storage = storage
        self.island = island
        self.now = now
        focusMinutes = storage.int("focusMinutes", default: 25)
        breakMinutes = storage.int("breakMinutes", default: 5)
        let today = Self.dayKey(now())
        doneToday = storage.string("doneDay") == today ? storage.int("doneCount", default: 0) : 0
    }

    /// The time left in the block, in seconds.
    var left: TimeInterval {
        if let pausedLeft { return pausedLeft }
        guard let endsAt else { return length(of: .focus) }
        return max(0, endsAt.timeIntervalSince(now()))
    }

    /// How much of the block is done, from 0 to 1.
    var progress: Double {
        guard phase != .idle else { return 0 }
        let total = length(of: phase)
        return total > 0 ? min(1, 1 - left / total) : 1
    }

    func startFocus() {
        Usage.record("focus", "Start focus")
        begin(.focus)
    }

    /// The page's one key: starts a focus block, or pauses or resumes the running one.
    func startPauseOrResume() {
        if phase == .idle {
            startFocus()
        } else if isPaused {
            resume()
        } else {
            pause()
        }
    }

    func pause() {
        guard phase != .idle, !isPaused else { return }
        pausedLeft = left
        endsAt = nil
        task?.title = "Paused"
    }

    func resume() {
        guard let pausedLeft else { return }
        endsAt = now().addingTimeInterval(pausedLeft)
        self.pausedLeft = nil
        task?.title = phase.title
    }

    func stop() {
        phase = .idle
        endsAt = nil
        pausedLeft = nil
        ticker?.cancel()
        ticker = nil
        if let task { island.endTask(task) }
        task = nil
    }

    /// Moves the timer on. Called every second while it runs; tests call it directly.
    func tick() {
        guard phase != .idle, !isPaused else { return }
        task?.progress = progress
        guard left <= 0 else { return }
        switch phase {
        case .focus:
            countFocusBlock()
            island.pop(Pop(source: "focus", symbol: "cup.and.saucer.fill", title: "Time for a break", detail: "\(breakMinutes) min"))
            begin(.rest)
        case .rest:
            stop()
            island.pop(Pop(
                source: "focus",
                symbol: "timer",
                title: "Break over",
                duration: .seconds(8),
                action: PopAction(title: "Focus again") { [weak self] in self?.startFocus() }
            ))
        case .idle:
            break
        }
    }

    private func begin(_ next: Phase) {
        phase = next
        pausedLeft = nil
        endsAt = now().addingTimeInterval(length(of: next))
        if let task { island.endTask(task) }
        task = island.startTask(title: next.title, symbol: next == .focus ? "timer" : "cup.and.saucer.fill")
        task?.progress = 0
        guard ticker == nil else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                self.tick()
            }
        }
    }

    private func length(of phase: Phase) -> TimeInterval {
        TimeInterval((phase == .rest ? breakMinutes : focusMinutes) * 60)
    }

    private func countFocusBlock() {
        let today = Self.dayKey(now())
        if storage.string("doneDay") != today { doneToday = 0 }
        doneToday += 1
        storage.set(today, for: "doneDay")
        storage.set(doneToday, for: "doneCount")
    }

    /// The local day, like "2026-12-12".
    private static func dayKey(_ date: Date) -> String {
        let day = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }
}
