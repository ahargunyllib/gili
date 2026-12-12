import Carbon.HIToolbox
import SwiftUI

/// Capture an idea in two seconds: ⌥⌘N (or the shortcut chosen in Settings), type, Enter.
/// Notes go to a plain Markdown inbox.
@Observable
final class NotesWidget: GiliWidget {
    nonisolated let id = "notes"
    let title = "Notes"
    let symbol = "square.and.pencil"

    let service: NotesService
    private let storage: WidgetStorage
    private var hotKey: GlobalHotKey?
    private var servicesProvider: NotesServicesProvider?
    /// Set when the shortcut couldn't be registered.
    private(set) var hotKeyNote: String?
    /// The capture shortcut.
    private(set) var shortcut: HotKeyCombo

    static let defaultShortcut = HotKeyCombo(keyCode: kVK_ANSI_N, modifiers: cmdKey | optionKey, key: "N")

    var isEnabled: Bool {
        didSet { storage.set(isEnabled, for: "enabled") }
    }

    init(_ context: WidgetContext) {
        storage = WidgetStorage(widgetID: id)
        isEnabled = storage.bool("enabled", default: true)
        service = NotesService(storage: storage, island: context.island)
        shortcut = storage.decoded(HotKeyCombo.self, for: "shortcut") ?? Self.defaultShortcut
    }

    func start() async {
        service.reload()
        if servicesProvider == nil {
            let provider = NotesServicesProvider(notes: service)
            NSApp.servicesProvider = provider
            NSUpdateDynamicServices()
            servicesProvider = provider
        }
        guard hotKey == nil else { return }
        register()
    }

    /// Switches to a new shortcut. If another app owns it, the old one stays.
    func setShortcut(_ combo: HotKeyCombo) {
        guard combo != shortcut else { return }
        let previous = shortcut
        hotKey?.unregister()
        hotKey = nil
        shortcut = combo
        register()
        if hotKey == nil {
            shortcut = previous
            register()
            hotKeyNote = "\(combo.display) is taken by another app. Kept \(previous.display)."
            return
        }
        storage.encode(combo, for: "shortcut")
    }

    private func register() {
        let tab = id
        hotKey = GlobalHotKey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers) { [weak self] in
            self?.service.captureFromHotKey(tab: tab)
        }
        hotKeyNote = hotKey == nil ? "\(shortcut.display) is taken by another app. Use the Notes tab instead." : nil
    }

    func stop() {
        hotKey?.unregister()
        hotKey = nil
        if NSApp.servicesProvider as? NotesServicesProvider === servicesProvider {
            NSApp.servicesProvider = nil
        }
        servicesProvider = nil
    }

    func page() -> some View { NotesPage(service: service, shortcut: shortcut) }
    func settings() -> some View { NotesSettings(widget: self, service: service) }
}

private struct NotesPage: View {
    @Bindable var service: NotesService
    let shortcut: HotKeyCombo
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "square.and.pencil")
                    .foregroundStyle(.secondary)
                TextField("Capture an idea, then press Enter", text: $service.draft)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .focused($isFocused)
                    .onSubmit { service.save() }
                    .onExitCommand { service.cancel() }
                if let link = service.draftLink {
                    LinkChip(link: link) { service.draftLink = nil }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

            HStack {
                Picker("Show", selection: $service.showsOnlyGili) {
                    Text("All").tag(false)
                    Text("#gili").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                if let error = service.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            if service.recent.isEmpty {
                Text(service.showsOnlyGili ? "No #gili ideas yet." : "No notes yet. Press \(shortcut.display) anywhere to capture one.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(service.recent) { note in
                            NoteRow(note: note) { service.setDone($0, for: note) }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            service.reload()
            service.beginCapture()
            isFocused = true
        }
        .onChange(of: service.focusRequest) { isFocused = true }
    }
}

private struct LinkChip: View {
    let link: URL
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "link")
            Text(link.host() ?? link.absoluteString)
                .lineLimit(1)
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain)
            .help("Don't save the link")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.white.opacity(0.1), in: Capsule())
        .fixedSize()
    }
}

private struct NoteRow: View {
    let note: Note
    let setDone: (Bool) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button { setDone(!note.isDone) } label: {
                Image(systemName: note.isDone ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(note.isDone ? .green : .secondary)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 1) {
                Text(note.displayText)
                    .strikethrough(note.isDone)
                    .foregroundStyle(note.isDone ? .secondary : .primary)
                    .lineLimit(1)
                if let link = note.link {
                    Button {
                        NSWorkspace.shared.open(link)
                    } label: {
                        Text(note.text.isEmpty ? link.absoluteString : (note.linkTitle ?? link.absoluteString))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.blue)
                    .font(.caption)
                }
            }
            Spacer(minLength: 4)
            if let date = note.date {
                Text(date)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.callout)
    }
}

private struct NotesSettings: View {
    let widget: NotesWidget
    @Bindable var service: NotesService

    var body: some View {
        LabeledContent("Inbox folder") {
            HStack {
                Text((service.folderPath as NSString).abbreviatingWithTildeInPath)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Button("Choose…", action: choose)
            }
        }
        LabeledContent("Shortcut") {
            HStack {
                ShortcutRecorder(combo: widget.shortcut, record: widget.setShortcut)
                if widget.shortcut != NotesWidget.defaultShortcut {
                    Button("Reset") { widget.setShortcut(NotesWidget.defaultShortcut) }
                }
            }
        }
        if let hotKeyNote = widget.hotKeyNote {
            Text(hotKeyNote)
                .font(.caption)
                .foregroundStyle(.orange)
        }
        Button("Show inbox.md in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([service.inbox.fileURL])
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(filePath: (service.folderPath as NSString).expandingTildeInPath)
        if panel.runModal() == .OK, let url = panel.url {
            service.folderPath = url.path
        }
    }
}
