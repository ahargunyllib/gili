import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var island: IslandWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !RuntimeEnvironment.isRunningTests else { return }
        let island = IslandWindowController()
        island.show()
        self.island = island
    }
}
