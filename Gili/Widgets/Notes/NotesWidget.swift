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
    /// The capture shortcut.
    let shortcut: ShortcutSlot
    private var servicesProvider: NotesServicesProvider?

    static let defaultShortcut = HotKeyCombo(keyCode: kVK_ANSI_N, modifiers: cmdKey | optionKey, key: "N")

    var isEnabled: Bool {
        didSet { storage.set(isEnabled, for: "enabled") }
    }

    init(_ context: WidgetContext) {
        let storage = WidgetStorage(widgetID: id)
        let service = NotesService(storage: storage, island: context.island)
        let tab = id
        self.storage = storage
        self.service = service
        isEnabled = storage.bool("enabled", default: true)
        shortcut = ShortcutSlot(
            key: storage.key("shortcut"),
            default: Self.defaultShortcut,
            fallback: "Use the Notes tab instead.",
            defaults: storage.defaults
        ) { [weak service] in
            service?.captureFromHotKey(tab: tab)
        }
    }

    func start() async {
        service.reload()
        if servicesProvider == nil {
            let provider = NotesServicesProvider(notes: service)
            NSApp.servicesProvider = provider
            NSUpdateDynamicServices()
            servicesProvider = provider
        }
        shortcut.register()
    }

    func stop() {
        shortcut.unregister()
        if NSApp.servicesProvider as? NotesServicesProvider === servicesProvider {
            NSApp.servicesProvider = nil
        }
        servicesProvider = nil
    }

    func page() -> some View { NotesPage(service: service, shortcut: shortcut.combo) }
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
                            NoteRow(note: note) { service.setDone($0, for: note) } remove: { service.remove(note) }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .undoBar(service.undo)
        .onAppear {
            service.reload()
            service.beginCapture()
            isFocused = true
        }
        .onChange(of: service.focusRequest) { isFocused = true }
        .onDisappear { service.endCapture() }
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
    let remove: () -> Void
    @State private var isHovered = false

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
            if isHovered {
                Button(action: remove) {
                    Image(systemName: "trash")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove the note from inbox.md")
            } else if let date = note.date {
                Text(date)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.callout)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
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
                ShortcutRecorder(combo: widget.shortcut.combo, record: widget.shortcut.set)
                if widget.shortcut.combo != NotesWidget.defaultShortcut {
                    Button("Reset") { widget.shortcut.set(NotesWidget.defaultShortcut) }
                }
            }
        }
        if let note = widget.shortcut.note {
            Text(note)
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

extension NotesWidget {
    func loadSample() { service.loadSample() }
}
