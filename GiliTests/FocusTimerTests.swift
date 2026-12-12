import Foundation
import Testing
@testable import Gili

@MainActor
struct FocusTimerTests {
    /// A clock the test moves by hand.
    private final class Clock {
        var now = Date(timeIntervalSince1970: 1_797_044_400)
        func advance(_ seconds: TimeInterval) { now += seconds }
    }

    private func makeTimer(island: Island, clock: Clock) throws -> FocusTimer {
        let defaults = try #require(UserDefaults(suiteName: "gili-tests-\(UUID().uuidString)"))
        let timer = FocusTimer(storage: WidgetStorage(widgetID: "focus", defaults: defaults), island: island) { clock.now }
        timer.focusMinutes = 25
        timer.breakMinutes = 5
        return timer
    }

    @Test func focusIsARunningTask() throws {
        let island = Island()
        let clock = Clock()
        let timer = try makeTimer(island: island, clock: clock)
        timer.startFocus()
        #expect(island.tasks.first?.title == "Focus")
        #expect(island.activeCandidate?.priority == PeekPriority.runningTask)

        clock.advance(15 * 60)
        timer.tick()
        #expect(timer.left == 10 * 60)
        #expect(abs((island.tasks.first?.progress ?? 0) - 0.6) < 0.001)
        timer.stop()
    }

    @Test func focusEndsIntoABreakThenStops() throws {
        let island = Island()
        let clock = Clock()
        let timer = try makeTimer(island: island, clock: clock)
        timer.startFocus()

        clock.advance(25 * 60)
        timer.tick()
        #expect(timer.phase == .rest)
        #expect(timer.doneToday == 1)
        #expect(island.currentPop?.title == "Time for a break")
        #expect(island.tasks.map(\.title) == ["Break"])

        island.dismissPop()
        clock.advance(5 * 60)
        timer.tick()
        #expect(timer.phase == .idle)
        #expect(island.tasks.isEmpty)
        #expect(island.currentPop?.title == "Break over")

        island.performPopAction()
        #expect(timer.phase == .focus)
        timer.stop()
    }

    @Test func oneKeyStartsPausesAndResumes() throws {
        let island = Island()
        let timer = try makeTimer(island: island, clock: Clock())
        timer.startPauseOrResume()
        #expect(timer.phase == .focus && !timer.isPaused)
        timer.startPauseOrResume()
        #expect(timer.isPaused)
        timer.startPauseOrResume()
        #expect(!timer.isPaused)
        timer.stop()
    }

    @Test func pauseKeepsTheTimeLeft() throws {
        let island = Island()
        let clock = Clock()
        let timer = try makeTimer(island: island, clock: clock)
        timer.startFocus()
        clock.advance(60)
        timer.pause()
        clock.advance(600)
        timer.tick()
        #expect(timer.left == 24 * 60)
        #expect(island.tasks.first?.title == "Paused")

        timer.resume()
        clock.advance(60)
        #expect(timer.left == 23 * 60)
        timer.stop()
        #expect(island.tasks.isEmpty)
    }
}
