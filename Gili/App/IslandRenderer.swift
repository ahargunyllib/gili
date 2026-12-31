import AppKit
import SwiftUI

/// Render mode: `Gili --render <folder>` draws every island state into PNG files, then quits.
/// The states are closed, each peek, each idle look, a pop and each page, then the AI page, an AI
/// pop and the AI limits idle look as a screen share sees them, with names and money blurred. A card and the priority column
/// are drawn as copy as picture puts them on the pasteboard, plain and private. Widgets show
/// made-up data from `loadSample()`, and settings come from an empty set, so nothing personal is drawn.
struct IslandRenderer {
    let island: Island
    let host: WidgetHost
    let settings: AppSettings

    /// A 14-inch MacBook Pro's notch, so every picture has the same size.
    static let geometry = NotchGeometry(
        screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        notchFrame: CGRect(x: 663, y: 950, width: 186, height: 32)
    )

    /// Writes the pictures and returns the file names, in the order they were drawn.
    func render(to folder: URL) throws -> [String] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for widget in host.widgets { widget.loadSample() }
        island.captureProbe = FixedCaptureProbe(captured: false)
        island.close()
        var written: [String] = []

        func draw(_ name: String) throws {
            try write(image(), to: folder.appending(path: "\(name).png"))
            written.append("\(name).png")
        }

        let ai = host.widgets.lazy.compactMap { $0 as? AIUsageWidget }.first
        let peeks = host.peekCandidates
        island.widgetPeeks = { [] }
        try draw("closed")
        for peek in peeks {
            island.widgetPeeks = { [peek] }
            try draw("peek-\(peek.widgetID ?? "task")")
        }
        for look in IdleLook.allCases {
            guard let idle = look.candidate(geometry: { Self.geometry }, aiLimits: { ai?.islandLimits }) else { continue }
            island.widgetPeeks = { [idle] }
            try draw("idle-\(look.rawValue)")
        }
        island.widgetPeeks = { [] }

        island.pop(Self.samplePop)
        try draw("pop")
        island.dismissPop()

        for widget in host.tabWidgets {
            island.open(tab: widget.id)
            try draw("page-\(widget.id)")
        }
        island.close()

        // Copy as picture: a card and the priority column, as they land on the pasteboard.
        func drawPictures(_ suffix: String) throws {
            guard let ai else { return }
            let page = AIUsagePage(service: ai.service)
            let pictures = [
                ("copy-card-claude", page.cardPicture(AIUsageService.Card.claude, size: Self.claudeCardSize)),
                ("copy-priority", page.priorityPicture(unfolded: [.allClear])),
            ]
            for (name, png) in pictures {
                guard let png else { throw RenderError.noImage }
                try png.write(to: folder.appending(path: "\(name)\(suffix).png"))
                written.append("\(name)\(suffix).png")
            }
        }
        try drawPictures("")

        // Privacy mode, as a screen share sees it. A picture copied then keeps money blurred.
        island.captureProbe = FixedCaptureProbe(captured: true)
        if host.tabWidgets.contains(where: { $0.id == AIUsageWidget.widgetID }) {
            island.open(tab: AIUsageWidget.widgetID)
            try draw("page-\(AIUsageWidget.widgetID)-private")
            try drawPictures("-private")
            island.close()
        }
        // The AI limits idle look with a money pin: the dollars blur, the percent stays.
        if let ai {
            ai.service.pin(LimitID("claude", ClaudeLimits.extraKey))
            if let idle = IdleLook.aiLimits.candidate(geometry: { Self.geometry }, aiLimits: { ai.islandLimits }) {
                island.widgetPeeks = { [idle] }
                try draw("idle-\(IdleLook.aiLimits.rawValue)-private")
                island.widgetPeeks = { [] }
            }
        }
        island.pop(Self.privatePop)
        try draw("pop-private")
        island.dismissPop()
        island.captureProbe = FixedCaptureProbe(captured: false)
        return written
    }

    /// The first Claude card's size on the open page, above the Anthropic card.
    static let claudeCardSize = CGSize(width: 236, height: 130)

    static let samplePop = Pop(
        symbol: "drop.fill",
        title: "Time for water",
        detail: "3 of 8 glasses today",
        duration: .seconds(30),
        action: PopAction(title: "+1 glass") {}
    )

    /// An AI notice whose detail is money, so it blurs while the screen is shared.
    static var privatePop: Pop {
        var pop = PlanNotice.lowBalance(amount: 0.62).pop(tool: "OpenRouter")
        pop.duration = .seconds(30)
        return pop
    }

    /// Draws the island through an offscreen window, so AppKit-backed controls like sliders
    /// draw too. `ImageRenderer` leaves those as placeholders.
    private func image() throws -> NSBitmapImageRep {
        let geometry = Self.geometry
        let size = IslandMetrics.size(for: island.mode, geometry: geometry, layout: settings.layout, peekBelow: island.peekHasBelow)
        let view = NSHostingView(rootView: IslandView(island: island, host: host, settings: settings, geometry: geometry))
        view.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw RenderError.noImage }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }

    private func write(_ bitmap: NSBitmapImageRep, to url: URL) throws {
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw RenderError.noImage }
        try data.write(to: url)
    }

    enum RenderError: Error {
        case noImage
    }
}
