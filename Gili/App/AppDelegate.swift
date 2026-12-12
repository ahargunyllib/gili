import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    let island: Island
    let host: WidgetHost
    let launchAtLogin = LaunchAtLogin()
    lazy var settings = SettingsWindowController(host: host, launchAtLogin: launchAtLogin)
    private var islandWindow: IslandWindowController?

    override init() {
        let island = Island()
        let host = WidgetHost(widgets: WidgetRegistry.makeAll(WidgetContext(island: island)))
        island.widgetPeeks = { host.peekCandidates }
        self.island = island
        self.host = host
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !RuntimeEnvironment.isRunningTests else { return }
        host.startEnabled()
        let islandWindow = IslandWindowController(island: island, host: host)
        islandWindow.show()
        self.islandWindow = islandWindow
        if let tab = RuntimeEnvironment.openTab { island.open(tab: tab) }
    }
}
