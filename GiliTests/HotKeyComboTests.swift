import AppKit
import Carbon.HIToolbox
import Testing
@testable import Gili

struct HotKeyComboTests {
    @Test func displaysInAppleOrder() {
        let combo = HotKeyCombo(keyCode: kVK_ANSI_K, modifiers: cmdKey | shiftKey | optionKey | controlKey, key: "K")
        #expect(combo.display == "⌃⌥⇧⌘K")
        #expect(NotesWidget.defaultShortcut.display == "⌥⌘N")
    }

    @Test func recordsAKeyPress() {
        let combo = HotKeyCombo.from(keyCode: kVK_ANSI_J, flags: [.command, .shift], characters: "j")
        #expect(combo == HotKeyCombo(keyCode: kVK_ANSI_J, modifiers: cmdKey | shiftKey, key: "J"))
        #expect(HotKeyCombo.from(keyCode: kVK_Space, flags: [.control], characters: " ")?.display == "⌃Space")
        #expect(HotKeyCombo.from(keyCode: kVK_F5, flags: [.option], characters: nil)?.display == "⌥F5")
    }

    @Test func plainOrShiftOnlyKeysAreRefused() {
        #expect(HotKeyCombo.from(keyCode: kVK_ANSI_N, flags: [], characters: "n") == nil)
        #expect(HotKeyCombo.from(keyCode: kVK_ANSI_N, flags: [.shift], characters: "N") == nil)
    }

    @Test func survivesARoundTrip() throws {
        let combo = HotKeyCombo(keyCode: kVK_ANSI_I, modifiers: cmdKey | optionKey, key: "I")
        let decoded = try JSONDecoder().decode(HotKeyCombo.self, from: JSONEncoder().encode(combo))
        #expect(decoded == combo)
    }
}
