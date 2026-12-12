import AppKit
import CoreImage
import Testing
@testable import Gili

struct ScreenHelpersTests {
    private func png(_ image: CGImage) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "gili-\(UUID().uuidString).png")
        try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: url)
        return url
    }

    @MainActor
    private func textImage(_ text: String) throws -> CGImage {
        let size = NSSize(width: 900, height: 160)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            (text as NSString).draw(at: NSPoint(x: 30, y: 50), withAttributes: [
                .font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black,
            ])
            return true
        }
        return try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    }

    @MainActor
    @Test func readsTextInIndonesianToo() async throws {
        let url = try png(try textImage("Selamat pagi, Malang"))
        let text = try await VisionReader.text(in: url)
        #expect(text == "Selamat pagi, Malang")
    }

    @Test func readsAQRCode() async throws {
        let filter = try #require(CIFilter(name: "CIQRCodeGenerator"))
        filter.setValue(Data("https://github.com/ahargunyllib/gili".utf8), forKey: "inputMessage")
        let output = try #require(filter.outputImage).transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let image = try #require(CIContext().createCGImage(output, from: output.extent.insetBy(dx: -20, dy: -20)))
        let payloads = try await VisionReader.barcodes(in: try png(image))
        #expect(payloads == ["https://github.com/ahargunyllib/gili"])
    }

    @Test func hexIsSRGB() {
        #expect(ScreenHelpers.hex(NSColor(srgbRed: 1, green: 0.5, blue: 0, alpha: 1)) == "#FF8000")
        #expect(ScreenHelpers.hex(NSColor.black) == "#000000")
    }

    @MainActor
    @Test func swatchesAreRememberedNewestFirst() throws {
        let defaults = try #require(UserDefaults(suiteName: "gili-tests-\(UUID().uuidString)"))
        let storage = WidgetStorage(widgetID: "tools", defaults: defaults)
        let pasteboard = NSPasteboard(name: .init("gili-tests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let helpers = ScreenHelpers(island: Island(), storage: storage, pasteboard: pasteboard)
        helpers.copySwatch("#111111")
        helpers.copySwatch("#222222")
        helpers.copySwatch("#111111")
        #expect(helpers.swatches == ["#111111", "#222222"])
        #expect(pasteboard.string(forType: .string) == "#111111")
        #expect(ScreenHelpers(island: Island(), storage: storage).swatches == ["#111111", "#222222"])
    }
}
