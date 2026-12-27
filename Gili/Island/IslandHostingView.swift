import AppKit
import SwiftUI

/// What a drag over the island carries.
enum DragContents {
    case files
    /// A web link, for example from a browser's address bar.
    case link
}

/// Hosts the island's SwiftUI view and reports when the mouse enters or leaves it,
/// through an `NSTrackingArea` that follows the window as it resizes.
final class IslandHostingView: NSHostingView<IslandView> {
    var onHoverChange: (Bool) -> Void = { _ in }
    /// Called when files or a web link are dragged in, and with nil when the drag
    /// leaves without a drop.
    var onDragChange: (DragContents?) -> Void = { _ in }
    /// Returns true when the dropped files were taken.
    var onFileDrop: ([URL]) -> Bool = { _ in false }

    required init(rootView: IslandView) {
        super.init(rootView: rootView)
        sizingOptions = []
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self
        ))
        registerForDraggedTypes([.fileURL, .URL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChange(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChange(false)
    }

    /// Called as the mouse moves over the island.
    var onMouseMove: () -> Void = {}

    override func mouseMoved(with event: NSEvent) {
        onMouseMove()
        super.mouseMoved(with: event)
    }

    /// Called on a click anywhere on the island, before SwiftUI handles it.
    var onClick: () -> Void = {}

    override func mouseDown(with event: NSEvent) {
        onClick()
        super.mouseDown(with: event)
    }

    // MARK: File drops

    /// True when drags should go to SwiftUI drop targets on the open page, not `onFileDrop`.
    var pageTakesDrops: () -> Bool = { false }
    /// Called as a drag moves, with its point in this view's coordinates.
    var onFileDragMove: (CGPoint) -> Void = { _ in }
    /// True while the current drag is handed to SwiftUI.
    private var forwarding = false

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard let contents = contents(of: sender) else { return [] }
        onDragChange(contents)
        return route(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard contents(of: sender) != nil else { return [] }
        onFileDragMove(convert(sender.draggingLocation, from: nil))
        return route(sender)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        if forwarding {
            forwarding = false
            super.draggingExited(sender)
        }
        onDragChange(nil)
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        forwarding ? super.prepareForDragOperation(sender) : true
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if forwarding { return super.performDragOperation(sender) }
        return onFileDrop(fileURLs(in: sender))
    }

    override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {
        if forwarding { super.concludeDragOperation(sender) }
        forwarding = false
    }

    /// Hands the drag to SwiftUI while the open page takes drops, and back when it doesn't.
    private func route(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let toPage = pageTakesDrops()
        if toPage && !forwarding {
            forwarding = true
            _ = super.draggingEntered(sender)
        } else if !toPage && forwarding {
            forwarding = false
            super.draggingExited(sender)
        }
        // Outside a page that takes drops, only files have somewhere to go (the Shelf).
        guard forwarding else { return contents(of: sender) == .files ? .copy : [] }
        // Keep the copy cursor over tabs, so a drag can rest on one to switch.
        let operation = super.draggingUpdated(sender)
        return operation.isEmpty ? .generic : operation
    }

    /// What the drag carries, or nil when the island takes none of it.
    /// Files win, so a dragged file is never treated as a link.
    private func contents(of info: any NSDraggingInfo) -> DragContents? {
        if !fileURLs(in: info).isEmpty { return .files }
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        return urls.contains { ["http", "https"].contains($0.scheme?.lowercased()) } ? .link : nil
    }

    private func fileURLs(in info: any NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }

    /// Lets the first click act at once, without first activating the app.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
