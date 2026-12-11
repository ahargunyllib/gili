import AppKit
import SwiftUI

/// Shows the Settings window. Gili has no Dock icon, so it opens the window itself
/// and brings the app forward.
final class SettingsWindowController {
    private let host: WidgetHost
    private let launchAtLogin: LaunchAtLogin
    private var window: NSWindow?

    init(host: WidgetHost, launchAtLogin: LaunchAtLogin) {
        self.host = host
        self.launchAtLogin = launchAtLogin
    }

    func show() {
        let window = window ?? makeWindow()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let controller = NSHostingController(rootView: SettingsView(host: host, launchAtLogin: launchAtLogin))
        controller.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: controller)
        window.title = "Gili Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}
