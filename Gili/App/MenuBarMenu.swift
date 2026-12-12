import SwiftUI

/// The menu bar item's menu. Gili has no Dock icon, so this is how it is controlled.
struct MenuBarMenu: View {
    let island: Island
    let host: WidgetHost
    let openSettings: () -> Void

    var body: some View {
        Button("Settings…") {
            openSettings()
        }
        .keyboardShortcut(",")
        Button("Test pop") {
            island.pop(Pop(symbol: "sparkles", title: "Test pop", detail: "Pops work."))
        }
        if let tools = host.widget(id: "tools") as? ToolsWidget {
            Button("Test job") {
                tools.runner.runTestJob()
            }
        }
        Button("Reload widgets") {
            host.reload()
        }
        Divider()
        Button("Quit Gili") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
