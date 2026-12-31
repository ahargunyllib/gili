import AppKit
import SwiftUI
import Testing
@testable import Gili

/// Copy as picture (#163): the picture leaves names and emails out, and the renderer draws a PNG.
struct CopyPictureTests {
    private let now = Date(timeIntervalSince1970: 1_798_700_400)

    private func storage() throws -> WidgetStorage {
        let defaults = try #require(UserDefaults(suiteName: "gili-picture-\(UUID().uuidString)"))
        return WidgetStorage(widgetID: "aiusage", defaults: defaults)
    }

    /// The made-up page: two Claude accounts with emails, Codex, Z.ai, OpenRouter and more.
    private func sampleService() throws -> AIUsageService {
        let service = AIUsageService(storage: try storage(), island: Island(), t3URL: URL(filePath: "/nonexistent"),
                                     providers: [CodexPlan(), ZaiPlan(), MiniMaxPlan()])
        service.loadSample()
        return service
    }

    // MARK: Names left out

    @Test func aPictureShowsTheCardsOwnNameAndNoEmail() throws {
        let service = try sampleService()
        service.rename("claude", to: "Work Claude")
        let second = "claude@1e91dd84"

        let page = CardLabel(name: "Work Claude", account: "me@example.com")
        #expect(service.label(of: "claude") == page)
        let picture = CardLabel(name: "Claude", account: nil)
        #expect(service.label(of: "claude", forPicture: true) == picture)
        let secondPicture = CardLabel(name: "Claude 2", account: nil)
        #expect(service.label(of: second, forPicture: true) == secondPicture)
        // A card with one account has no account line anyway.
        let codex = CardLabel(name: "Codex", account: nil)
        #expect(service.label(of: "codex", forPicture: true) == codex)
    }

    @Test func aMergedCardKeepsItsAccountCountWhichNamesNoOne() throws {
        let service = try sampleService()
        service.setMerged(true, provider: "claude")
        let merged = AIUsageService.mergedCard("claude")
        service.rename(merged, to: "All my Claude")

        let picture = CardLabel(name: "Claude", account: "2 accounts")
        #expect(service.label(of: merged, forPicture: true) == picture)
    }

    @Test func thePriorityPictureUsesEachCardsOwnNameAndNoMessages() throws {
        let service = try sampleService()
        service.rename("claude", to: "Work Claude")
        service.rename("codex", to: "Personal Codex")
        // The made-up resets count from the real clock.
        let now = Date.now

        let page = service.priority(now: now)
        let pageNames = Set(PriorityBoard.Group.allCases.flatMap(page.entries).map(\.cardName))
        #expect(pageNames.contains("Work Claude"))
        #expect(pageNames.contains("Personal Codex"))
        #expect(page.needsAttention.contains { $0.message != nil })

        let picture = service.priority(now: now, forPicture: true)
        let names = Set(PriorityBoard.Group.allCases.flatMap(picture.entries).map(\.cardName))
        let expected: Set<String> = ["Claude", "Claude 2", "OpenRouter", "Codex", "Z.ai"]
        #expect(names == expected)
        let attention = picture.needsAttention.map(\.cardName)
        let expectedAttention = ["Anthropic", "MiniMax"]
        #expect(attention == expectedAttention)
        #expect(picture.needsAttention.allSatisfy { $0.message == nil })
        // Only the names change: the groups are the page's.
        let pageGroups = page.groups
        #expect(picture.groups == pageGroups)
    }

    // MARK: Renderer

    @Test func theRendererDrawsAPNGAtTwiceTheSize() throws {
        let display = UsageDisplay(storage: try storage())
        let size = CGSize(width: 200, height: 100)
        let content = Color.white.opacity(0.06)
        let png = try #require(UsagePicture.png(content, size: size, display: display, blurs: false, now: now))

        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47]
        #expect(Array(png.prefix(4)) == signature)
        let image = try #require(NSBitmapImageRep(data: png))
        // The content plus padding on each side, at 2×; the caption adds height under it.
        let width = Int((size.width + 2 * UsagePicture.padding) * UsagePicture.scale)
        #expect(image.pixelsWide == width)
        let minimumHeight = Int((size.height + 2 * UsagePicture.padding) * UsagePicture.scale)
        #expect(image.pixelsHigh > minimumHeight)
        let maximumHeight = minimumHeight + 80
        #expect(image.pixelsHigh < maximumHeight)
    }

    @Test func thePriorityColumnDrawsAtItsOwnHeight() throws {
        let service = try sampleService()
        let page = AIUsagePage(service: service)
        let now = Date.now
        let folded = try #require(page.priorityPicture(now: now).flatMap(NSBitmapImageRep.init(data:)))
        let open = try #require(page.priorityPicture(unfolded: [.allClear], now: now).flatMap(NSBitmapImageRep.init(data:)))
        let width = Int((PriorityColumn.width + 2 * UsagePicture.padding) * UsagePicture.scale)
        #expect(folded.pixelsWide == width)
        // Every all clear limit drawn, with nothing to scroll.
        #expect(open.pixelsHigh > folded.pixelsHigh + 400)
    }

    @Test func copyPutsAPNGAndATIFFOnThePasteboard() throws {
        let display = UsageDisplay(storage: try storage())
        let png = try #require(UsagePicture.png(Color.red, size: CGSize(width: 40, height: 20), display: display, blurs: false, now: now))
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("gili-picture-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }

        #expect(UsagePicture.copy(png, to: pasteboard))
        #expect(pasteboard.data(forType: .png) == png)
        let tiff = try #require(pasteboard.data(forType: .tiff))
        #expect(NSBitmapImageRep(data: tiff)?.pixelsWide == NSBitmapImageRep(data: png)?.pixelsWide)
    }

    @Test func theCaptionNamesGiliAndTheDay() {
        let caption = UsagePicture.caption(now, locale: Locale(identifier: "en_GB"))
        #expect(caption.hasPrefix("Gili · AI usage · "))
        #expect(caption.contains("2026"))
    }
}
