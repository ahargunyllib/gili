import SwiftUI

/// How the island looks: tabs, sizes, colors and motion.
struct AppearanceSettings: View {
    @Bindable var settings: AppSettings
    let island: Island
    let host: WidgetHost
    @State private var previewTask: Task<Void, Never>?

    var body: some View {
        Form {
            Section {
                Picker("Tab bar", selection: $settings.tabStyle) {
                    ForEach(AppSettings.TabStyle.allCases) { Text($0.label).tag($0) }
                }
                Picker("Panel size", selection: $settings.panelSize) {
                    ForEach(AppSettings.PanelSize.allCases) { size in
                        Text("\(size.label) (\(Int(size.size.width)) × \(Int(size.size.height)))").tag(size)
                    }
                }
                .pickerStyle(.segmented)
                Picker("Peek width", selection: $settings.wingWidth) {
                    ForEach(AppSettings.WingWidth.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Layout")
            }

            Section("Style") {
                Picker("Surface", selection: $settings.surface) {
                    ForEach(AppSettings.Surface.allCases) { Text($0.label).tag($0) }
                }
                LabeledContent("Accent") {
                    HStack(spacing: 8) {
                        ForEach(AppSettings.Accent.allCases) { accent in
                            AccentSwatch(accent: accent, isSelected: settings.accent == accent) {
                                settings.accent = accent
                            }
                        }
                    }
                }
                Picker("Motion", selection: $settings.motion) {
                    ForEach(AppSettings.Motion.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("When idle", selection: $settings.idleLook) {
                    ForEach(IdleLook.allCases) { Text($0.label).tag($0) }
                }
                if settings.idleLook == .aiLimits, let hint = aiLimitsHint {
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                HStack {
                    Button("Preview the Island") { preview() }
                    Spacer()
                    Button("Reset All to Defaults", role: .destructive) { settings.reset() }
                }
            } footer: {
                Text("Changes apply at once. Preview opens the island for a few seconds.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Appearance")
    }

    /// What the AI limits look needs before it shows anything, or nil when it's ready.
    private var aiLimitsHint: String? {
        guard let ai = host.widget(id: AIUsageWidget.widgetID) as? AIUsageWidget, ai.isEnabled else {
            return "Turn on the AI widget to show its limits on the island."
        }
        guard ai.service.pins.shown(in: ai.service.layout).isEmpty else { return nil }
        return "Nothing is pinned, so the island stays a plain notch. On the AI page, right-click a limit and choose Show on Island. Up to two show, one on each side of the notch."
    }

    private func preview() {
        previewTask?.cancel()
        island.open()
        previewTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            island.close()
        }
    }
}

private struct AccentSwatch: View {
    let accent: AppSettings.Accent
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            Circle()
                .fill(accent.color)
                .frame(width: 18, height: 18)
                .overlay(Circle().strokeBorder(.black.opacity(0.25), lineWidth: 1))
                .padding(3)
                .overlay(Circle().strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .help(accent.label)
        .accessibilityLabel(accent.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// How the island opens and closes, which tab it opens on, pops and peeks.
struct BehaviorSettings: View {
    @Bindable var settings: AppSettings
    let host: WidgetHost
    let shortcut: ShortcutSlot

    var body: some View {
        Form {
            Section("Opening") {
                Picker("Open the island on", selection: $settings.openTrigger) {
                    ForEach(AppSettings.OpenTrigger.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                if settings.openTrigger == .hover {
                    LabeledContent("Hover delay") {
                        HStack {
                            Slider(value: $settings.openDelay, in: 0...600, step: 20)
                            Text("\(Int(settings.openDelay)) ms")
                                .monospacedDigit()
                                .frame(width: 56, alignment: .trailing)
                        }
                    }
                }
                Picker("Open on", selection: $settings.firstTab) {
                    ForEach(AppSettings.FirstTab.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Tap the trackpad when it opens", isOn: $settings.haptics)
            }

            Section("Closing") {
                Toggle(isOn: $settings.closesOnLeave) {
                    Text("Close when the mouse leaves")
                    Text("When off, only a click outside the island closes it.")
                }
                if settings.closesOnLeave {
                    LabeledContent("Close delay") {
                        HStack {
                            Slider(value: $settings.closeDelay, in: 0...1000, step: 50)
                            Text("\(Int(settings.closeDelay)) ms")
                                .monospacedDigit()
                                .frame(width: 56, alignment: .trailing)
                        }
                    }
                }
            }

            Section {
                LabeledContent("Open from any app") {
                    HStack {
                        ShortcutRecorder(combo: shortcut.combo, record: shortcut.set)
                        if shortcut.combo != shortcut.defaultCombo {
                            Button("Reset") { shortcut.set(shortcut.defaultCombo) }
                        }
                    }
                }
                if let note = shortcut.note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                ForEach(IslandKeyList.rows, id: \.keys) { row in
                    LabeledContent(row.title) {
                        Text(row.keys)
                            .monospaced()
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Keyboard")
            } footer: {
                Text("The shortcut opens the island with the keyboard, on the tab chosen above. The keys work while it has the keyboard: after the shortcut, or a click on the island. Pages add their own keys; press ? on a page to see them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Pops") {
                Picker("Pop length", selection: $settings.popLength) {
                    ForEach(AppSettings.PopLength.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            }

            Section {
                Toggle("Show peeks on the closed island", isOn: $settings.showsPeeks)
                ForEach(host.widgets.filter(\.canPeek), id: \.id) { widget in
                    Toggle(isOn: Binding(
                        get: { settings.showsPeek(for: widget.id) },
                        set: { settings.setShowsPeek($0, for: widget.id) }
                    )) {
                        Label(widget.title, systemImage: widget.symbol)
                    }
                    .disabled(!settings.showsPeeks || !widget.isEnabled)
                }
            } header: {
                Text("Peeks")
            } footer: {
                Text("Running tasks and pops always show.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Behavior")
    }
}
