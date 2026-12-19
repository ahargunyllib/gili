import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate {
    let island: Island
    let host: WidgetHost
    let launchAtLogin = LaunchAtLogin()
    let appSettings = AppSettings()
    let usage = UsageLog(file: RuntimeEnvironment.isRunningTests ? nil : UsageLog.defaultFile)
    /// The shortcut that opens and closes the island from any app.
    lazy var islandShortcut = ShortcutSlot(
        key: "island.openShortcut",
        default: Self.defaultIslandShortcut,
        fallback: "Hover over the notch instead."
    ) { [weak self] in
        self?.islandWindow?.toggleFromKeyboard()
    }
    lazy var settings = SettingsWindowController(host: host, appSettings: appSettings, usage: usage, island: island, islandShortcut: islandShortcut, launchAtLogin: launchAtLogin)
    private var usageRecorder: UsageRecorder?
    private var islandWindow: IslandWindowController?

    static let defaultIslandShortcut = HotKeyCombo(keyCode: kVK_ANSI_G, modifiers: cmdKey | optionKey, key: "G")

    override init() {
        let island = Island()
        let host = WidgetHost(widgets: WidgetRegistry.makeAll(WidgetContext(island: island)))
        self.island = island
        self.host = host
        super.init()
        let appSettings = appSettings
        island.widgetPeeks = { host.peekCandidates.filter { appSettings.showsPeek(for: $0.widgetID) } }
        island.popScale = { appSettings.popLength.scale }
        TimeFormat.shared.clock = appSettings.clock
        island.onPopShown = { pop in
            if appSettings.playsSound(for: pop) { NSSound(named: "Pop")?.play() }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !RuntimeEnvironment.isRunningTests else { return }
        island.showSettings = { [weak self] id in
            self?.island.close()
            self?.settings.show(page: id.map(SettingsPage.widget) ?? .general)
        }
        UsageLog.shared = usage
        Presence.shared.start()
        let recorder = UsageRecorder(island: island, host: host, log: usage)
        recorder.start()
        usageRecorder = recorder
        host.startEnabled()
        let islandWindow = IslandWindowController(island: island, host: host, settings: appSettings)
        islandWindow.show()
        self.islandWindow = islandWindow
        islandShortcut.register()
        let islandShortcut = islandShortcut
        island.openShortcut = { islandShortcut.isRegistered ? islandShortcut.combo.display : nil }
        if let tab = RuntimeEnvironment.openTab { island.open(tab: tab) }
        if RuntimeEnvironment.testPop {
            island.pop(Pop(
                symbol: "drop.fill",
                title: "Time for water",
                detail: "3 of 8 glasses today",
                duration: .seconds(30),
                action: PopAction(title: "+1 glass") {}
            ))
        }
        if let page = RuntimeEnvironment.openSettings {
            settings.show(page: page.isEmpty ? .general : SettingsPage(devName: page))
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        usageRecorder?.flush()
        usage.save()
    }
}
