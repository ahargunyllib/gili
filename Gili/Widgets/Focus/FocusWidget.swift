import SwiftUI

/// A Pomodoro focus timer. While it runs, it holds the peek as a running task.
@Observable
final class FocusWidget: GiliWidget {
    nonisolated let id = "focus"
    let title = "Focus"
    let symbol = "timer"

    let timer: FocusTimer
    private let storage: WidgetStorage

    var isEnabled: Bool {
        didSet { storage.set(isEnabled, for: "enabled") }
    }

    init(_ context: WidgetContext) {
        storage = WidgetStorage(widgetID: id)
        isEnabled = storage.bool("enabled", default: true)
        timer = FocusTimer(storage: storage, island: context.island)
    }

    func start() async {}
    func stop() { timer.stop() }

    var keyCommands: [KeyCommand] {
        let timer = timer
        return [
            KeyCommand(.space, "Start, pause or resume") { timer.startPauseOrResume() },
            KeyCommand(.delete, "Stop") { timer.stop() },
        ]
    }

    func page() -> some View { FocusPage(timer: timer) }
    func settings() -> some View { FocusSettings(timer: timer) }
}

private struct FocusPage: View {
    let timer: FocusTimer

    var body: some View {
        HStack(spacing: 28) {
            // Redraws every second while the island is open.
            TimelineView(.periodic(from: .now, by: 1)) { _ in ring }
                .frame(width: 130, height: 130)

            controls
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var ring: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.15), lineWidth: 10)
            Circle()
                .trim(from: 0, to: timer.progress)
                .stroke(tint, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 2) {
                Text(Self.clock(timer.left))
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(timer.isPaused ? "Paused" : timer.phase.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                switch (timer.phase, timer.isPaused) {
                case (.idle, _):
                    Button("Start focus") { timer.startFocus() }
                        .buttonStyle(.islandProminent)
                        .tint(.orange)
                case (_, true):
                    Button("Resume") { timer.resume() }
                        .buttonStyle(.islandProminent)
                        .tint(.orange)
                    Button("Stop") { timer.stop() }
                case (_, false):
                    Button("Pause") { timer.pause() }
                    Button("Stop") { timer.stop() }
                }
            }
            Text("\(timer.focusMinutes) min focus, then \(timer.breakMinutes) min break.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(timer.doneToday == 1 ? "1 focus block today" : "\(timer.doneToday) focus blocks today")
                .font(.callout)
        }
    }

    private var tint: Color { timer.phase == .rest ? .green : .orange }

    /// 1500 seconds is "25:00".
    static func clock(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

private struct FocusSettings: View {
    @Bindable var timer: FocusTimer

    var body: some View {
        Stepper("Focus: \(timer.focusMinutes) min", value: $timer.focusMinutes, in: 5...90, step: 5)
        Stepper("Break: \(timer.breakMinutes) min", value: $timer.breakMinutes, in: 1...30)
    }
}
