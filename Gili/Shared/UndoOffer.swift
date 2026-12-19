import SwiftUI

/// The last removal on a page, which can be taken back for a few seconds. A new removal
/// replaces the offer, and the one before it stays removed.
@Observable
final class UndoOffer {
    struct Offer: Identifiable {
        let id = UUID()
        /// What was removed, like "Removed “report.pdf”".
        var title: String
        var undo: () -> Void
    }

    static let window: Duration = .seconds(5)

    private(set) var current: Offer?
    @ObservationIgnored private var timer: Task<Void, Never>?
    private let window: Duration

    init(window: Duration = UndoOffer.window) {
        self.window = window
    }

    /// Shows Undo for `title` until the window ends or another removal comes.
    func offer(_ title: String, undo: @escaping () -> Void) {
        let offer = Offer(title: title, undo: undo)
        current = offer
        timer?.cancel()
        timer = Task { [weak self, window] in
            try? await Task.sleep(for: window)
            guard !Task.isCancelled, self?.current?.id == offer.id else { return }
            self?.current = nil
        }
    }

    /// Takes the removal back and closes the offer.
    func undo() {
        guard let offer = current else { return }
        current = nil
        timer?.cancel()
        offer.undo()
    }

    func dismiss() {
        current = nil
        timer?.cancel()
    }
}

/// The Undo bar along the bottom of a page.
struct UndoBar: View {
    let offer: UndoOffer

    var body: some View {
        ZStack {
            if let current = offer.current {
                HStack(spacing: 10) {
                    Text(current.title)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("Undo") { offer.undo() }
                        .buttonStyle(.islandProminent)
                }
                .font(.callout.weight(.medium))
                .padding(.leading, 14)
                .padding(.trailing, 6)
                .padding(.vertical, 5)
                .background(Color(white: 0.16), in: Capsule())
                .shadow(color: .black.opacity(0.5), radius: 8, y: 2)
                .id(current.id)
                .transition(.opacity.combined(with: .offset(y: 8)))
            }
        }
        .animation(.smooth(duration: 0.25), value: offer.current?.id)
    }
}

extension View {
    /// Puts the Undo bar for `offer` along the bottom of the view.
    func undoBar(_ offer: UndoOffer) -> some View {
        overlay(alignment: .bottom) { UndoBar(offer: offer) }
    }
}
