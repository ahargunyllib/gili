import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    let island = Island()
    private var islandWindow: IslandWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !RuntimeEnvironment.isRunningTests else { return }
        let islandWindow = IslandWindowController(island: island)
        islandWindow.show()
        self.islandWindow = islandWindow
    }
}
