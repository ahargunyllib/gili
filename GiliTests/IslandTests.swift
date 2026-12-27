import SwiftUI
import Testing
@testable import Gili

struct IslandTests {
    private func peek(_ priority: Int) -> PeekCandidate {
        PeekCandidate(priority: priority, content: PeekContent { Text("\(priority)") } trailing: { EmptyView() })
    }

    @Test func emptyIslandIsClosed() {
        let island = Island()
        #expect(island.mode == .closed)
        #expect(island.activePeek == nil)
    }

    @Test func highestPriorityWins() {
        let winner = Island.winner(of: [
            peek(PeekPriority.nowPlaying),
            peek(PeekPriority.runningTask),
            peek(PeekPriority.prayerCountdown),
        ])
        #expect(winner?.priority == PeekPriority.runningTask)
    }

    @Test func prayerCountdownBeatsNowPlaying() {
        let winner = Island.winner(of: [peek(PeekPriority.nowPlaying), peek(PeekPriority.prayerCountdown)])
        #expect(winner?.priority == PeekPriority.prayerCountdown)
    }

    @Test func runningTaskBeatsWidgetPeeks() {
        let island = Island()
        island.widgetPeeks = { [self.peek(PeekPriority.prayerCountdown)] }
        #expect(island.mode == .peek)
        #expect(island.activeCandidate?.priority == PeekPriority.prayerCountdown)
        let task = island.startTask(title: "Download", symbol: "arrow.down")
        #expect(island.activeCandidate?.priority == PeekPriority.runningTask)
        island.endTask(task)
        #expect(island.activeCandidate?.priority == PeekPriority.prayerCountdown)
    }

    @Test func popBeatsPeekAndOpenBeatsPop() {
        let island = Island()
        island.widgetPeeks = { [self.peek(PeekPriority.nowPlaying)] }
        #expect(island.mode == .peek)
        island.pop(Pop(title: "Hello"))
        #expect(island.mode == .pop)
        island.open()
        #expect(island.mode == .open)
        island.close()
        #expect(island.mode == .pop)
    }

    @Test func keyboardIsWantedOnlyWhileOpenForTyping() {
        let island = Island()
        island.open(tab: "notes", keyboard: true)
        #expect(island.wantsKeyboard)
        #expect(island.selectedTab == "notes")
        island.close()
        #expect(!island.wantsKeyboard)
        island.open()
        #expect(!island.wantsKeyboard)
    }

    @Test func aShortcutOpenKeepsTheIslandOpenWhenTheMouseLeaves() {
        let island = Island()
        island.open(keyboard: true)
        #expect(island.openedFromKeyboard)
        // A file drop opens a tab on the open island; it keeps the keyboard.
        island.open(tab: "shelf")
        #expect(island.wantsKeyboard && island.openedFromKeyboard)
        island.showsKeyList = true
        island.close()
        #expect(!island.openedFromKeyboard && !island.showsKeyList)
    }

    @Test func aClickGivesTheOpenIslandTheKeyboard() {
        let island = Island()
        island.takeKeyboard()
        #expect(!island.wantsKeyboard)
        island.open()
        island.takeKeyboard()
        #expect(island.wantsKeyboard)
        #expect(!island.openedFromKeyboard)
    }

    @Test func popsShowOneAtATimeInOrder() {
        let island = Island()
        island.pop(Pop(title: "First"))
        island.pop(Pop(title: "Second"))
        #expect(island.currentPop?.title == "First")
        island.dismissPop()
        #expect(island.currentPop?.title == "Second")
        island.dismissPop()
        #expect(island.currentPop == nil)
        #expect(island.mode == .closed)
    }

    @Test func eachPopReportsOnceWhenItShows() {
        let island = Island()
        var shown: [String] = []
        island.onPopShown = { shown.append($0.title) }
        island.pop(Pop(title: "First"))
        island.pop(Pop(title: "Second"))
        #expect(shown == ["First"])
        island.dismissPop()
        #expect(shown == ["First", "Second"])
    }

    @Test func popGoesBackToPeekAfterItsDuration() async throws {
        let island = Island()
        island.widgetPeeks = { [self.peek(PeekPriority.nowPlaying)] }
        island.pop(Pop(title: "Quick", duration: .milliseconds(50)))
        #expect(island.mode == .pop)
        try await Task.sleep(for: .milliseconds(300))
        #expect(island.mode == .peek)
    }

    @Test func aPopWithTheSameKeyReplacesTheShowingOne() {
        let island = Island()
        island.pop(Pop(title: "Volume", level: 0.2, key: "volume"))
        let id = island.currentPop?.id
        island.pop(Pop(title: "Volume", level: 0.3, key: "volume"))
        #expect(island.currentPop?.level == 0.3)
        #expect(island.currentPop?.id == id)
        island.dismissPop()
        #expect(island.currentPop == nil)
    }

    @Test func aPopWithTheSameKeyReplacesTheWaitingOne() {
        let island = Island()
        island.pop(Pop(title: "Water"))
        island.pop(Pop(title: "Volume", level: 0.2, key: "volume"))
        island.pop(Pop(title: "Volume", level: 0.5, key: "volume"))
        island.dismissPop()
        #expect(island.currentPop?.level == 0.5)
        island.dismissPop()
        #expect(island.currentPop == nil)
    }

    @Test func popActionRunsAndClosesThePop() {
        let island = Island()
        var pressed = false
        island.pop(Pop(title: "Water", action: PopAction(title: "+1") { pressed = true }))
        island.performPopAction()
        #expect(pressed)
        #expect(island.currentPop == nil)
    }

    @Test func aPeekWithALineUnderTheNotchIsTallerAndWideEnough() {
        let geometry = NotchGeometry(
            screenFrame: CGRect(x: 0, y: 0, width: 1470, height: 956),
            notchFrame: CGRect(x: 640, y: 924, width: 190, height: 32)
        )
        let plain = IslandMetrics.size(for: .peek, geometry: geometry)
        let lyric = IslandMetrics.size(for: .peek, geometry: geometry, peekBelow: true)
        #expect(lyric.height == plain.height + IslandMetrics.peekBelowHeight)
        #expect(lyric.width >= IslandMetrics.peekBelowMinWidth)
    }

    @Test func aPeekCanCarryALineUnderTheNotch() {
        let island = Island()
        let peek = PeekContent { Text("a") } trailing: { Text("b") } below: { Text("line") }
        island.widgetPeeks = { [PeekCandidate(priority: 1, content: peek)] }
        #expect(island.peekHasBelow)
        island.open()
        #expect(!island.peekHasBelow)
    }

    /// The island bounces only when it grows. It settles back into the notch without a wobble.
    @Test func bouncesOnlyWhenGrowing() {
        let motion = AppSettings.Motion.regular
        #expect(IslandView.animation(to: .open, motion: motion) == motion.animation)
        #expect(IslandView.animation(to: .pop, motion: motion) == motion.animation)
        #expect(IslandView.animation(to: .closed, motion: motion) == motion.shrinkAnimation)
        #expect(IslandView.animation(to: .peek, motion: motion) == motion.shrinkAnimation)
        #expect(IslandView.animation(to: .closed, motion: .off) == nil)
    }
}
