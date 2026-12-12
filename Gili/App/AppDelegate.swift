import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    let island: Island
    let host: WidgetHost
    let launchAtLogin = LaunchAtLogin()
    let appSettings = AppSettings()
    lazy var settings = SettingsWindowController(host: host, appSettings: appSettings, island: island, launchAtLogin: launchAtLogin)
    private var islandWindow: IslandWindowController?

    override init() {
        let island = Island()
        let host = WidgetHost(widgets: WidgetRegistry.makeAll(WidgetContext(island: island)))
        self.island = island
        self.host = host
        super.init()
        let appSettings = appSettings
        island.widgetPeeks = { host.peekCandidates.filter { appSettings.showsPeek(for: $0.widgetID) } }
        island.popScale = { appSettings.popLength.scale }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !RuntimeEnvironment.isRunningTests else { return }
        island.showSettings = { [weak self] id in
            self?.island.close()
            self?.settings.show(page: id.map(SettingsPage.widget) ?? .general)
        }
        host.startEnabled()
        let islandWindow = IslandWindowController(island: island, host: host, settings: appSettings)
        islandWindow.show()
        self.islandWindow = islandWindow
        if let tab = RuntimeEnvironment.openTab { island.open(tab: tab) }
        if let page = RuntimeEnvironment.openSettings {
            settings.show(page: page.isEmpty ? .general : SettingsPage(devName: page))
        }
    }
}
