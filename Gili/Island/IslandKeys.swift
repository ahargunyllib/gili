import AppKit
import Carbon.HIToolbox

/// A key that a widget's page answers while the open island has the keyboard.
/// Arrow keys left and right belong to the island: they switch tabs.
struct KeyCommand {
    enum Key: Hashable {
        case space
        case `return`
        case delete
        case up
        case down
        /// A letter, digit or sign, in lower case.
        case character(Character)
        /// ⌘ with a letter, digit or sign, in lower case, like ⌘R.
        case command(Character)

        /// How the key shows in the list of keys.
        var label: String {
            switch self {
            case .space: "Space"
            case .return: "↩"
            case .delete: "⌫"
            case .up: "↑"
            case .down: "↓"
            case .character(let character): String(character).uppercased()
            case .command(let character): "⌘" + String(character).uppercased()
            }
        }
    }

    var key: Key
    /// What the key does, for the list of keys: "Play or pause".
    var title: String
    var perform: @MainActor () -> Void

    init(_ key: Key, _ title: String, perform: @escaping @MainActor () -> Void) {
        self.key = key
        self.title = title
        self.perform = perform
    }
}

/// What a key press does in the open island.
enum IslandCommand: Equatable {
    case close
    case nextTab
    case previousTab
    /// A tab by its place in the dock, from 0.
    case tab(Int)
    case lastTab
    case settings
    case toggleKeyList
    /// A key for the selected page's widget.
    case page(KeyCommand.Key)

    private static let digits: [Int: Int] = [
        kVK_ANSI_1: 0, kVK_ANSI_2: 1, kVK_ANSI_3: 2, kVK_ANSI_4: 3,
        kVK_ANSI_5: 4, kVK_ANSI_6: 5, kVK_ANSI_7: 6, kVK_ANSI_8: 7,
    ]

    /// The command for a key press, or nil to let the page have it. While a text field
    /// is editing, only keys with ⌘ or ⌃, and Escape, belong to the island.
    /// Any other ⌘ key goes to the page's keys, and on to the app when the page has none for it.
    static func of(keyCode: Int, flags: NSEvent.ModifierFlags, characters: String?, editingText: Bool) -> IslandCommand? {
        let flags = flags.intersection([.command, .control, .option, .shift])
        if keyCode == kVK_Escape { return .close }

        switch flags {
        case [.control] where keyCode == kVK_Tab: return .nextTab
        case [.control, .shift] where keyCode == kVK_Tab: return .previousTab
        case [.command, .shift] where keyCode == kVK_ANSI_RightBracket: return .nextTab
        case [.command, .shift] where keyCode == kVK_ANSI_LeftBracket: return .previousTab
        case [.command]:
            if let index = digits[keyCode] { return .tab(index) }
            switch keyCode {
            case kVK_ANSI_9: return .lastTab
            case kVK_ANSI_Comma: return .settings
            case kVK_ANSI_W: return .close
            default:
                guard let character = characters?.first, !character.isWhitespace else { return nil }
                return .page(.command(Character(character.lowercased())))
            }
        case [], [.shift]:
            guard !editingText else { return nil }
            switch keyCode {
            case kVK_LeftArrow: return .previousTab
            case kVK_RightArrow: return .nextTab
            case kVK_Space: return .page(.space)
            case kVK_Return, kVK_ANSI_KeypadEnter: return .page(.return)
            case kVK_Delete, kVK_ForwardDelete: return .page(.delete)
            case kVK_UpArrow: return .page(.up)
            case kVK_DownArrow: return .page(.down)
            default:
                guard let character = characters?.first, !character.isWhitespace else { return nil }
                if character == "?" { return .toggleKeyList }
                return .page(.character(Character(character.lowercased())))
            }
        default:
            return nil
        }
    }

    /// The tab `offset` places from `current`, wrapping around the dock.
    static func neighbor(of current: String?, by offset: Int, in tabs: [String]) -> String? {
        guard !tabs.isEmpty else { return nil }
        let index = current.flatMap(tabs.firstIndex(of:)) ?? 0
        let count = tabs.count
        return tabs[((index + offset) % count + count) % count]
    }
}

/// The island's own keys, for the list of keys and for Settings.
enum IslandKeyList {
    static let rows: [(keys: String, title: String)] = [
        ("⌘1 – ⌘9", "Go to a tab"),
        ("← →", "Previous or next tab"),
        ("⌘,", "Settings for this tab"),
        ("?", "Show or hide these keys"),
        ("Esc", "Close"),
    ]
}
