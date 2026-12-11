import Foundation
import Testing
@testable import Gili

struct AppTests {
    @Test func bundleIdentifierMatchesTheSpec() {
        #expect(Bundle.main.bundleIdentifier == "dev.ahargunyllib.gili")
    }
}
