import SwiftUI

@main
struct GiliApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            Text("Gili")
                .padding()
        }
    }
}
