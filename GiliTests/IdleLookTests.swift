import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import Gili

struct IdleLookTests {
    private func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "gili-tests-\(UUID().uuidString)"))
    }

    @Test func plainNotchIsTheDefaultAndShowsNothing() throws {
        let settings = AppSettings(defaults: try defaults())
        #expect(settings.idleLook == .plain)
        #expect(IdleLook.plain.candidate { nil } == nil)
    }

    @Test func choiceSurvivesARestart() throws {
        let defaults = try defaults()
        AppSettings(defaults: defaults).idleLook = .eyes
        #expect(AppSettings(defaults: defaults).idleLook == .eyes)
    }

    @Test func anyLivePeekBeatsTheIdleLook() throws {
        let idle = try #require(IdleLook.clock.candidate { nil })
        let live = PeekCandidate(priority: PeekPriority.markets, content: PeekContent { Text("A") } trailing: { EmptyView() }, widgetID: "markets")
        #expect(Island.winner(of: [idle, live])?.widgetID == "markets")
        #expect(Island.winner(of: [idle])?.priority == PeekPriority.idle)
    }

    @Test func pupilsLookTowardThePointer() {
        let center = CGPoint(x: 100, y: 100)
        let right = IdleLook.pupilOffset(from: center, to: CGPoint(x: 500, y: 100))
        #expect(abs(right.width - 2.5) < 0.001 && abs(right.height) < 0.001)
        // Screen y grows upward, so a pointer below the eye moves the pupil down in the view.
        let below = IdleLook.pupilOffset(from: center, to: CGPoint(x: 100, y: 0))
        #expect(abs(below.height - 2.5) < 0.001)
        let near = IdleLook.pupilOffset(from: center, to: CGPoint(x: 110, y: 100))
        #expect(near.width < 1)
        #expect(IdleLook.pupilOffset(from: center, to: center) == .zero)
    }
}
