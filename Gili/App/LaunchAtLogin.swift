import Foundation
import ServiceManagement

/// Opens Gili at login, with `SMAppService.mainApp`.
@Observable
final class LaunchAtLogin {
    private(set) var isEnabled = false
    /// Set when macOS wants the user to allow it in System Settings, or registering failed.
    private(set) var note: String?

    init() {
        refresh()
    }

    func set(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            note = nil
        } catch {
            note = error.localizedDescription
        }
        refresh()
    }

    private func refresh() {
        let status = SMAppService.mainApp.status
        isEnabled = status == .enabled
        if status == .requiresApproval {
            note = "Allow Gili in System Settings › General › Login Items."
        }
    }
}
