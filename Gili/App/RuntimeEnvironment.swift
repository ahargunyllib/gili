import Foundation

enum RuntimeEnvironment {
    /// True when the app is the host for unit tests. The island stays hidden then.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    /// For screenshots during development: `GILI_OPEN_TAB=<widget-id>` opens the island on
    /// that tab at launch, since a script can't hover over the notch.
    static let openTab = ProcessInfo.processInfo.environment["GILI_OPEN_TAB"]
    /// For screenshots: `GILI_OPEN_SETTINGS=<page>` opens Settings at launch, on "general",
    /// "tabs", "appearance", "behavior", "usage", or a widget id.
    static let openSettings = ProcessInfo.processInfo.environment["GILI_OPEN_SETTINGS"]
    /// For screenshots: `GILI_TEST_POP=1` shows a test pop with an action at launch.
    static let testPop = ProcessInfo.processInfo.environment["GILI_TEST_POP"] != nil
}

extension SettingsPage {
    /// A page from its name in `GILI_OPEN_SETTINGS`.
    init(devName: String) {
        switch devName {
        case "general": self = .general
        case "tabs": self = .tabs
        case "appearance": self = .appearance
        case "behavior": self = .behavior
        case "usage": self = .usage
        default: self = .widget(devName)
        }
    }
}
