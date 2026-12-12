import Foundation

enum RuntimeEnvironment {
    /// True when the app is the host for unit tests. The island stays hidden then.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    /// For screenshots during development: `GILI_OPEN_TAB=<widget-id>` opens the island on
    /// that tab at launch, since a script can't hover over the notch.
    static let openTab = ProcessInfo.processInfo.environment["GILI_OPEN_TAB"]
}
