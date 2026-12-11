import Foundation

enum RuntimeEnvironment {
    /// True when the app is the host for unit tests. The island stays hidden then.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
}
