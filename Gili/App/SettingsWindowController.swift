import AppKit
import SwiftUI

/// Shows the Settings window. Gili has no Dock icon, so it opens the window itself
/// and brings the app forward.
final class SettingsWindowController {
    private let host: WidgetHost
    private let appSettings: AppSettings
    private let usage: UsageLog
    private let island: Island
    private let islandShortcut: ShortcutSlot
    private let launchAtLogin: LaunchAtLogin
    let router = SettingsRouter()
    private var window: NSWindow?

    init(host: WidgetHost, appSettings: AppSettings, usage: UsageLog, island: Island, islandShortcut: ShortcutSlot, launchAtLogin: LaunchAtLogin) {
        self.host = host
        self.appSettings = appSettings
        self.usage = usage
        self.island = island
        self.islandShortcut = islandShortcut
        self.launchAtLogin = launchAtLogin
    }

    /// Opens Settings, on `page` if given.
    func show(page: SettingsPage? = nil) {
        if let page { router.page = page }
        let window = window ?? makeWindow()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let controller = NSHostingController(rootView: SettingsView(host: host, settings: appSettings, usage: usage, island: island, islandShortcut: islandShortcut, launchAtLogin: launchAtLogin, router: router))
        let window = NSWindow(contentViewController: controller)
        window.title = "Gili Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 760, height: 560))
        if !window.setFrameUsingName("GiliSettings") { window.center() }
        window.setFrameAutosaveName("GiliSettings")
        return window
    }
}
