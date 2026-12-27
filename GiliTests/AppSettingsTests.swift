import Foundation
import Testing
@testable import Gili

struct AppSettingsTests {
    private func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "gili-tests-\(UUID().uuidString)"))
    }

    @Test func defaultsMatchTheSpec() throws {
        let settings = AppSettings(defaults: try defaults())
        #expect(settings.layout == IslandLayout(wing: 52, openSize: CGSize(width: 640, height: 300)))
        #expect(settings.openTrigger == .hover)
        #expect(settings.openDelay == 250)
        #expect(settings.closeDelay == 400)
        #expect(settings.closesOnLeave)
        #expect(settings.popLength.scale == 1)
    }

    @Test func choicesSurviveARestart() throws {
        let defaults = try defaults()
        let settings = AppSettings(defaults: defaults)
        settings.panelSize = .large
        settings.accent = .green
        settings.openDelay = 300
        settings.setShowsPeek(false, for: "markets")
        let again = AppSettings(defaults: defaults)
        #expect(again.panelSize == .large)
        #expect(again.accent == .green)
        #expect(again.openDelay == 300)
        #expect(!again.showsPeek(for: "markets"))
        #expect(again.showsPeek(for: "nowplaying"))
    }

    @Test func turningPeeksOffHidesEveryWidgetPeek() throws {
        let settings = AppSettings(defaults: try defaults())
        settings.showsPeeks = false
        #expect(!settings.showsPeek(for: "nowplaying"))
    }

    @Test func resetKeepsTheTabOrder() throws {
        let defaults = try defaults()
        defaults.set(["clock"], forKey: WidgetHost.orderKey)
        let settings = AppSettings(defaults: defaults)
        settings.motion = .off
        settings.reset()
        #expect(settings.motion == .regular)
        #expect(AppSettings(defaults: defaults).motion == .regular)
        #expect(defaults.stringArray(forKey: WidgetHost.orderKey) == ["clock"])
    }

    @Test func popSoundsAreOffByDefaultAndSkipPopsWithTheirOwnSound() throws {
        let settings = AppSettings(defaults: try defaults())
        #expect(!settings.playsSound(for: Pop(title: "Water")))
        settings.popSounds = true
        #expect(settings.playsSound(for: Pop(title: "Water")))
        #expect(!settings.playsSound(for: Pop(title: "Asr", hasOwnSound: true)))
    }
}
