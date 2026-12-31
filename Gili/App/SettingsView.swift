import SwiftUI

/// A page in the Settings sidebar.
enum SettingsPage: Hashable {
    case general
    case tabs
    case appearance
    case behavior
    case usage
    case widget(String)
}

/// Which Settings page shows. Shared, so the island can open Settings on a widget's page.
@Observable
final class SettingsRouter {
    var page: SettingsPage? = .general
}

/// The Settings window: a sidebar with General and Tabs, then a page per widget.
struct SettingsView: View {
    let host: WidgetHost
    let settings: AppSettings
    let usage: UsageLog
    let island: Island
    let islandShortcut: ShortcutSlot
    let launchAtLogin: LaunchAtLogin
    @Bindable var router: SettingsRouter

    var body: some View {
        NavigationSplitView {
            List(selection: $router.page) {
                Section {
                    Label("General", systemImage: "gearshape").tag(SettingsPage.general)
                    Label("Tabs", systemImage: "rectangle.3.group").tag(SettingsPage.tabs)
                    Label("Appearance", systemImage: "paintbrush").tag(SettingsPage.appearance)
                    Label("Behavior", systemImage: "cursorarrow.motionlines").tag(SettingsPage.behavior)
                    Label("Usage", systemImage: "chart.bar.xaxis").tag(SettingsPage.usage)
                }
                Section("Widgets") {
                    ForEach(host.widgets, id: \.id) { widget in
                        Label(widget.title, systemImage: widget.symbol)
                            .foregroundStyle(widget.isEnabled ? .primary : .tertiary)
                            .tag(SettingsPage.widget(widget.id))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            detail
                .formStyle(.grouped)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(minWidth: 700, minHeight: 500)
    }

    @ViewBuilder
    private var detail: some View {
        switch router.page ?? .general {
        case .general:
            GeneralSettings(settings: settings, launchAtLogin: launchAtLogin)
        case .tabs:
            TabsSettings(host: host)
        case .appearance:
            AppearanceSettings(settings: settings, island: island, host: host)
        case .behavior:
            BehaviorSettings(settings: settings, host: host, shortcut: islandShortcut)
        case .usage:
            UsageSettings(usage: usage, host: host, router: router)
        case .widget(let id):
            if let widget = host.widget(id: id) {
                WidgetSettingsPage(widget: widget, host: host, settings: settings, usage: usage)
                    .id(id)
            }
        }
    }
}

private struct GeneralSettings: View {
    @Bindable var settings: AppSettings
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
                Picker(selection: $settings.clock) {
                    ForEach(ClockStyle.allCases) { Text($0.label).tag($0) }
                } label: {
                    Text("Clock")
                    Text("Every time in Gili follows this.")
                }
                Toggle(isOn: $settings.popSounds) {
                    Text("Play a sound with pops")
                    Text("Prayer times keep their own sound switch.")
                }
            }
            ExternalToolsSection()
        }
        .navigationTitle("General")
    }
}

/// One widget's page: its switches, then its own settings.
private struct WidgetSettingsPage: View {
    let widget: any GiliWidget
    let host: WidgetHost
    let settings: AppSettings
    let usage: UsageLog

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(
                    get: { widget.isEnabled },
                    set: { host.setEnabled($0, for: widget) }
                )) {
                    Text("On")
                    Text("Off stops the widget: no tab, no peek, no pops.")
                }
                Toggle(isOn: Binding(
                    get: { host.showsTab(widget.id) },
                    set: { host.setShowsTab($0, for: widget.id) }
                )) {
                    Text("Show a tab")
                    Text("Without a tab, it still runs, and its peeks and pops still show.")
                }
                .disabled(!widget.isEnabled)
                if widget.canPeek {
                    Toggle(isOn: Binding(
                        get: { settings.showsPeek(for: widget.id) },
                        set: { settings.setShowsPeek($0, for: widget.id) }
                    )) {
                        Text("Show in peek")
                        Text("Its live thing shows on the closed island.")
                    }
                    .disabled(!widget.isEnabled || !settings.showsPeeks)
                }
            }
            if widget.hasSettings {
                Section("Settings") {
                    widget.settingsView
                }
                .disabled(!widget.isEnabled)
            }
            WidgetUsageSection(usage: usage, widgetID: widget.id)
        }
        .navigationTitle(widget.title)
    }
}
