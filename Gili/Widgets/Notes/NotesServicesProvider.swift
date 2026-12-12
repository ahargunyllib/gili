import AppKit

/// "Save to Gili inbox" in the Services menu (right-click > Services in most apps).
/// The menu item is declared under `NSServices` in `Config/Info.plist`.
final class NotesServicesProvider: NSObject {
    private let notes: NotesService

    init(notes: NotesService) {
        self.notes = notes
    }

    /// Called by the Services menu. The name matches `NSMessage` in Info.plist.
    @objc func saveToInbox(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let text = pasteboard.string(forType: .string)
            ?? (pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL])?.first?.absoluteString
        guard let text, notes.saveShared(text) else {
            error.pointee = "Gili couldn't save that to the inbox." as NSString
            return
        }
    }
}
