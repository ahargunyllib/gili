import AppKit
import Carbon.HIToolbox
import Testing
@testable import Gili

struct IslandKeysTests {
    private func command(_ keyCode: Int, _ flags: NSEvent.ModifierFlags = [], _ characters: String? = nil, editing: Bool = false) -> IslandCommand? {
        IslandCommand.of(keyCode: keyCode, flags: flags, characters: characters, editingText: editing)
    }

    @Test func escapeAlwaysCloses() {
        #expect(command(kVK_Escape) == .close)
        #expect(command(kVK_Escape, editing: true) == .close)
        #expect(command(kVK_ANSI_W, .command, "w") == .close)
    }

    @Test func commandDigitsPickATab() {
        #expect(command(kVK_ANSI_1, .command, "1") == .tab(0))
        #expect(command(kVK_ANSI_8, .command, "8") == .tab(7))
        #expect(command(kVK_ANSI_9, .command, "9") == .lastTab)
        #expect(command(kVK_ANSI_3, .command, "3", editing: true) == .tab(2))
    }

    @Test func arrowsSwitchTabsOnlyOutsideATextField() {
        // Arrow keys carry the function and numeric pad flags; they don't count.
        #expect(command(kVK_LeftArrow, [.function, .numericPad]) == .previousTab)
        #expect(command(kVK_RightArrow, [.function, .numericPad]) == .nextTab)
        #expect(command(kVK_RightArrow, [.function], editing: true) == nil)
        #expect(command(kVK_Tab, .control) == .nextTab)
        #expect(command(kVK_Tab, [.control, .shift], editing: true) == .previousTab)
    }

    @Test func plainKeysGoToThePage() {
        #expect(command(kVK_Space, [], " ") == .page(.space))
        #expect(command(kVK_Return, [], "\r") == .page(.return))
        #expect(command(kVK_Delete, [], "\u{7F}") == .page(.delete))
        #expect(command(kVK_DownArrow, [.function, .numericPad]) == .page(.down))
        #expect(command(kVK_ANSI_N, [], "n") == .page(.character("n")))
        #expect(command(kVK_ANSI_N, .shift, "N") == .page(.character("n")))
        #expect(command(kVK_Space, [], " ", editing: true) == nil)
    }

    @Test func questionMarkShowsTheKeys() {
        #expect(command(kVK_ANSI_Slash, .shift, "?") == .toggleKeyList)
        #expect(command(kVK_ANSI_Slash, .shift, "?", editing: true) == nil)
    }

    @Test func otherCommandKeysGoToThePage() {
        // The window lets ⌘C and ⌘V on to the app when the page has no key for them.
        #expect(command(kVK_ANSI_R, .command, "r") == .page(.command("r")))
        #expect(command(kVK_ANSI_C, .command, "c") == .page(.command("c")))
        #expect(command(kVK_ANSI_V, .command, "v", editing: true) == .page(.command("v")))
        #expect(KeyCommand.Key.command("r").label == "⌘R")
    }

    @Test func otherShortcutsPassThrough() {
        #expect(command(kVK_ANSI_N, [.command, .option], "n") == nil)
        #expect(command(kVK_ANSI_Comma, .command, ",") == .settings)
    }

    @Test func neighborTabsWrapAround() {
        let tabs = ["a", "b", "c"]
        #expect(IslandCommand.neighbor(of: "a", by: 1, in: tabs) == "b")
        #expect(IslandCommand.neighbor(of: "c", by: 1, in: tabs) == "a")
        #expect(IslandCommand.neighbor(of: "a", by: -1, in: tabs) == "c")
        #expect(IslandCommand.neighbor(of: nil, by: 1, in: tabs) == "b")
        #expect(IslandCommand.neighbor(of: "a", by: 1, in: []) == nil)
    }
}
