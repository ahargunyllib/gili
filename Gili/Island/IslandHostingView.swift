import AppKit
import SwiftUI

/// Hosts the island's SwiftUI view and reports when the mouse enters or leaves it,
/// through an `NSTrackingArea` that follows the window as it resizes.
final class IslandHostingView: NSHostingView<IslandView> {
    var onHoverChange: (Bool) -> Void = { _ in }
    /// Called when files are dragged in (true) or leave without a drop (false).
    var onFileDragChange: (Bool) -> Void = { _ in }
    /// Returns true when the dropped files were taken.
    var onFileDrop: ([URL]) -> Bool = { _ in false }

    required init(rootView: IslandView) {
        super.init(rootView: rootView)
        sizingOptions = []
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
        registerForDraggedTypes([.fileURL])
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

    // MARK: File drops

    /// True when drags should go to SwiftUI drop targets on the open page, not `onFileDrop`.
    var pageTakesDrops: () -> Bool = { false }
    /// Called as a drag moves, with its point in this view's coordinates.
    var onFileDragMove: (CGPoint) -> Void = { _ in }
    /// True while the current drag is handed to SwiftUI.
    private var forwarding = false

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard !fileURLs(in: sender).isEmpty else { return [] }
        onFileDragChange(true)
        return route(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard !fileURLs(in: sender).isEmpty else { return [] }
        onFileDragMove(convert(sender.draggingLocation, from: nil))
        return route(sender)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        if forwarding {
            forwarding = false
            super.draggingExited(sender)
        }
        onFileDragChange(false)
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
        guard forwarding else { return .copy }
        // Keep the copy cursor over tabs, so a drag can rest on one to switch.
        let operation = super.draggingUpdated(sender)
        return operation.isEmpty ? .generic : operation
    }

    private func fileURLs(in info: any NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }

    /// Lets the first click act at once, without first activating the app.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
