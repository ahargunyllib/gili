import Foundation

/// One global shortcut that the owner can change in Settings. It is saved in UserDefaults.
/// When the new shortcut is taken by another app, the old one stays.
@Observable
final class ShortcutSlot {
    private(set) var combo: HotKeyCombo
    /// Set when the shortcut couldn't be registered.
    private(set) var note: String?
    let defaultCombo: HotKeyCombo

    @ObservationIgnored private var hotKey: GlobalHotKey?
    @ObservationIgnored private let key: String
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fallback: String
    @ObservationIgnored private let action: () -> Void

    /// `fallback` tells the owner what to do when the shortcut is taken, like
    /// "Use the Notes tab instead."
    init(key: String, default defaultCombo: HotKeyCombo, fallback: String, defaults: UserDefaults = RuntimeEnvironment.defaults, action: @escaping () -> Void) {
        self.key = key
        self.defaults = defaults
        self.defaultCombo = defaultCombo
        self.fallback = fallback
        self.action = action
        combo = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(HotKeyCombo.self, from: $0) } ?? defaultCombo
    }

    var isRegistered: Bool { hotKey != nil }

    func register() {
        guard hotKey == nil else { return }
        let action = action
        hotKey = GlobalHotKey(keyCode: combo.keyCode, modifiers: combo.modifiers) { action() }
        note = hotKey == nil ? "\(combo.display) is taken by another app. \(fallback)" : nil
    }

    func unregister() {
        hotKey?.unregister()
        hotKey = nil
    }

    /// Switches to a new shortcut. If another app owns it, the old one stays.
    func set(_ new: HotKeyCombo) {
        guard new != combo else { return }
        let previous = combo
        unregister()
        combo = new
        register()
        if hotKey == nil {
            combo = previous
            register()
            note = "\(new.display) is taken by another app. Kept \(previous.display)."
            return
        }
        if let data = try? JSONEncoder().encode(new) { defaults.set(data, forKey: key) }
    }
}
