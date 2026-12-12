import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A keyboard shortcut for `GlobalHotKey`: a virtual key code, Carbon modifier flags,
/// and the key's label for display.
nonisolated struct HotKeyCombo: Codable, Equatable, Sendable {
    var keyCode: Int
    var modifiers: Int
    var key: String

    /// "⌃⌥⇧⌘N", in Apple's modifier order.
    var display: String {
        var text = ""
        if modifiers & controlKey != 0 { text += "⌃" }
        if modifiers & optionKey != 0 { text += "⌥" }
        if modifiers & shiftKey != 0 { text += "⇧" }
        if modifiers & cmdKey != 0 { text += "⌘" }
        return text + key
    }

    /// Builds a combo from a key press. Nil unless it has ⌘, ⌥ or ⌃, so plain typing
    /// can't become a global shortcut.
    static func from(keyCode: Int, flags: NSEvent.ModifierFlags, characters: String?) -> HotKeyCombo? {
        var modifiers = 0
        if flags.contains(.command) { modifiers |= cmdKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        guard modifiers & (cmdKey | optionKey | controlKey) != 0 else { return nil }
        guard let key = label(keyCode: keyCode, characters: characters) else { return nil }
        return HotKeyCombo(keyCode: keyCode, modifiers: modifiers, key: key)
    }

    private static let specialKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    private static func label(keyCode: Int, characters: String?) -> String? {
        if let special = specialKeys[keyCode] { return special }
        guard let characters, let first = characters.first, !first.isWhitespace, !first.isNewline else { return nil }
        return String(first).uppercased()
    }
}

/// A Settings control that records a shortcut: click it, then press the keys.
/// Escape cancels.
struct ShortcutRecorder: View {
    let combo: HotKeyCombo
    let record: (HotKeyCombo) -> Void

    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        Button(isRecording ? "Type a shortcut…" : combo.display) {
            isRecording ? stop() : start()
        }
        .help("Click, then press the new shortcut. Escape cancels.")
        .onDisappear(perform: stop)
    }

    private func start() {
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stop()
                return nil
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard let combo = HotKeyCombo.from(
                keyCode: Int(event.keyCode), flags: flags, characters: event.charactersIgnoringModifiers
            ) else { return nil }
            stop()
            record(combo)
            return nil
        }
    }

    private func stop() {
        isRecording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
