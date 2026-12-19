import Foundation

nonisolated enum RuntimeEnvironment {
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

    /// `Gili --render <folder>` draws every island state into that folder, then quits.
    static let renderFolder: URL? = {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--render"), index + 1 < arguments.count else { return nil }
        return URL(filePath: arguments[index + 1], directoryHint: .isDirectory)
    }()

    /// Where settings live. Render mode uses an empty set of its own, so the owner's notes,
    /// clipboard and watchlist never land in a picture.
    nonisolated(unsafe) static let defaults: UserDefaults = {
        guard renderFolder != nil, let render = UserDefaults(suiteName: renderSuite) else { return .standard }
        render.removePersistentDomain(forName: renderSuite)
        return render
    }()

    /// The folder that holds each widget's files: Application Support, or a scratch folder in
    /// render mode.
    static let filesRoot: URL = renderFolder != nil
        ? URL.temporaryDirectory.appending(path: "Gili-render", directoryHint: .isDirectory)
        : URL.applicationSupportDirectory.appending(path: "Gili", directoryHint: .isDirectory)

    static let renderSuite = "Gili.render"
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
