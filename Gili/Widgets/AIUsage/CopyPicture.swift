import AppKit
import SwiftUI

/// A card's name and the line under it, like an account's email.
nonisolated struct CardLabel: Equatable, Sendable {
    var name: String
    var account: String?
}

extension EnvironmentValues {
    /// True while a view draws into a copied picture. Buttons, hover-only bits and anything
    /// to click stay out of it.
    @Entry var drawsPicture = false
}

/// Copy as picture: a card or the priority column, drawn on the island's black with a short
/// caption, then put on the pasteboard as a PNG, with a TIFF beside it for apps that want one.
///
/// What the picture shows comes from the page's own views, given names left out:
/// `AIUsageService.label(of:forPicture:)` and `priority(now:forPicture:)`. Money stays,
/// blurred only while privacy mode blurs the page.
enum UsagePicture {
    /// Twice the points, so the picture stays sharp on a Retina screen and in Slack.
    static let scale: CGFloat = 2
    static let padding: CGFloat = 12
    static let cornerRadius: CGFloat = 18

    /// "Gili · AI usage · 31 Dec 2026".
    static func caption(_ date: Date, locale: Locale = .current) -> String {
        "Gili · AI usage · \(date.formatted(.dateTime.day().month(.abbreviated).year().locale(locale)))"
    }

    /// Draws `content` as a PNG, framed and captioned, at twice the scale. `size` is the
    /// content's size in points, like the card's size on the page; nil lets it pick its own.
    static func png<Content: View>(
        _ content: Content,
        size: CGSize?,
        display: UsageDisplay,
        blurs: Bool,
        now: Date = .now
    ) -> Data? {
        let frame = UsagePictureFrame(caption: caption(now)) {
            content.frame(width: size?.width, height: size?.height)
        }
        .environment(display)
        .environment(\.blursPrivate, blurs)
        .environment(\.drawsPicture, true)
        let renderer = ImageRenderer(content: frame)
        renderer.scale = scale
        renderer.isOpaque = false
        guard let image = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// Puts a PNG on the pasteboard, as PNG and as TIFF. Returns false when nothing was put there.
    @discardableResult
    static func copy(_ png: Data, to pasteboard: NSPasteboard = .general) -> Bool {
        guard let tiff = NSBitmapImageRep(data: png)?.tiffRepresentation else { return false }
        pasteboard.clearContents()
        pasteboard.declareTypes([.png, .tiff], owner: nil)
        return pasteboard.setData(png, forType: .png) && pasteboard.setData(tiff, forType: .tiff)
    }
}

/// The picture's frame: the content on the island's black with rounded corners, and the
/// caption under it.
struct UsagePictureFrame<Content: View>: View {
    let caption: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            content
            Text(caption)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
        }
        .padding(UsagePicture.padding)
        .background(Color.black, in: RoundedRectangle(cornerRadius: UsagePicture.cornerRadius, style: .continuous))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }
}

/// "Copied", for a moment after a picture lands on the pasteboard.
struct CopiedBadge: View {
    var body: some View {
        Label("Copied", systemImage: "checkmark")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.green)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.black.opacity(0.85), in: Capsule())
            .overlay(Capsule().stroke(.green.opacity(0.4), lineWidth: 1))
            .transition(.opacity)
    }
}
