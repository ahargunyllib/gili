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

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard !fileURLs(in: sender).isEmpty else { return [] }
        onFileDragChange(true)
        return .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        fileURLs(in: sender).isEmpty ? [] : .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        onFileDragChange(false)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onFileDrop(fileURLs(in: sender))
    }

    private func fileURLs(in info: any NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }

    /// Lets the first click act at once, without first activating the app.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
