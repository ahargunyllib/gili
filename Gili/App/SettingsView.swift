import SwiftUI

/// The Settings window: general options, then every widget with its on/off switch
/// and its own settings.
struct SettingsView: View {
    let host: WidgetHost
    let launchAtLogin: LaunchAtLogin

    var body: some View {
        Form {
            Section("General") {
                Toggle("Open Gili at login", isOn: Binding(
                    get: { launchAtLogin.isEnabled },
                    set: { launchAtLogin.set($0) }
                ))
                if let note = launchAtLogin.note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            ExternalToolsSection()
            ForEach(host.widgets, id: \.id) { widget in
                Section {
                    Toggle(isOn: Binding(
                        get: { widget.isEnabled },
                        set: { host.setEnabled($0, for: widget) }
                    )) {
                        Label(widget.title, systemImage: widget.symbol)
                    }
                    if widget.isEnabled && widget.hasSettings {
                        widget.settingsView
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .frame(minHeight: 360)
    }
}
