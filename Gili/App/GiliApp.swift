import SwiftUI

@main
struct GiliApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Gili", systemImage: "capsule.fill") {
            MenuBarMenu(island: appDelegate.island, host: appDelegate.host) {
                appDelegate.settings.show()
            }
        }
    }
}
