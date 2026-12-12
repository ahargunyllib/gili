import AppKit
import PDFKit
import Testing
@testable import Gili

struct PDFToolsTests {
    private let folder: URL = {
        let url = FileManager.default.temporaryDirectory.appending(path: "gili-pdf-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// A PDF with `pages` pages, each with a noisy picture so compression has work to do.
    private func makePDF(_ name: String, pages: Int) throws -> URL {
        let url = folder.appending(path: name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        for page in 0..<pages {
            context.beginPage(mediaBox: &box)
            let image = try noiseImage(seed: page)
            context.draw(image, in: box.insetBy(dx: 40, dy: 40))
            context.endPage()
        }
        context.closePDF()
        return url
    }

    private func noiseImage(seed: Int, size: Int = 600) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        var generator = SystemRandomNumberGenerator()
        for y in stride(from: 0, to: size, by: 4) {
            for x in stride(from: 0, to: size, by: 4) {
                context.setFillColor(CGColor(
                    red: .random(in: 0...1, using: &generator), green: Double(seed % 3) / 3,
                    blue: .random(in: 0...1, using: &generator), alpha: 1
                ))
                context.fill(CGRect(x: x, y: y, width: 4, height: 4))
            }
        }
        return try #require(context.makeImage())
    }

    private func pageCount(_ url: URL) -> Int { PDFDocument(url: url)?.pageCount ?? -1 }

    @Test func mergeKeepsOrderAndAllPages() async throws {
        let a = try makePDF("a.pdf", pages: 2), b = try makePDF("b.pdf", pages: 3)
        let output = folder.appending(path: "merged.pdf")
        try await PDFTools.merge([a, b], to: output)
        #expect(pageCount(output) == 5)
    }

    @Test func extractTakesTheTypedPages() async throws {
        let input = try makePDF("long.pdf", pages: 10)
        let output = folder.appending(path: "some.pdf")
        try await PDFTools.extract(input, pages: "3-5, 8", to: output)
        #expect(pageCount(output) == 4)
    }

    @Test func compressMakesASmallerPDFAndKeepsTheOriginal() async throws {
        let input = try makePDF("big.pdf", pages: 2)
        let before = try #require(FileSize.bytes(of: input))
        let output = folder.appending(path: "small.pdf")
        try await PDFTools.compress(input, to: output, quality: 0.3, dpi: 72, progress: JobProgress { _ in })
        let after = try #require(FileSize.bytes(of: output))
        #expect(pageCount(output) == 2)
        #expect(after < before)
        #expect(FileSize.bytes(of: input) == before)
    }

    @Test func imagesBecomePages() async throws {
        let rep = NSBitmapImageRep(cgImage: try noiseImage(seed: 1, size: 100))
        let png = folder.appending(path: "photo.png")
        try #require(rep.representation(using: .png, properties: [:])).write(to: png)
        let output = folder.appending(path: "photo.pdf")
        try await PDFTools.imagesToPDF([png, png], to: output)
        #expect(pageCount(output) == 2)
    }

    @Test func notAPDFIsAReadableError() async throws {
        let text = folder.appending(path: "note.pdf")
        try Data("hello".utf8).write(to: text)
        await #expect(throws: JobError("note.pdf isn't a PDF Gili can read.")) {
            try await PDFTools.merge([text], to: self.folder.appending(path: "x.pdf"))
        }
    }

    @Test func pageRanges() throws {
        #expect(try PageRange.parse("3-5, 8", pageCount: 10) == [3, 4, 5, 8])
        #expect(try PageRange.parse(" 2 ", pageCount: 2) == [2])
        #expect(throws: JobError("This PDF has 4 pages.")) { try PageRange.parse("3-5", pageCount: 4) }
        #expect(throws: JobError("\"5-3\" isn't a page or a range, like 3-5.")) { try PageRange.parse("5-3", pageCount: 9) }
        #expect(throws: JobError("\"a\" isn't a page or a range, like 3-5.")) { try PageRange.parse("a", pageCount: 9) }
        #expect(throws: JobError("Type the pages to extract, like 3-5, 8.")) { try PageRange.parse(" , ", pageCount: 9) }
    }

    @MainActor
    @Test func batchKeepsOrderAndMatchingFiles() {
        let batch = FileBatch(types: [.pdf])
        let a = URL(filePath: "/x/a.pdf"), b = URL(filePath: "/x/b.pdf")
        batch.receive([a, URL(filePath: "/x/c.png"), b, a])
        #expect(batch.files == [a, b])
        batch.move(b, by: -1)
        #expect(batch.files == [b, a])
        let single = FileBatch(types: [.pdf], single: true)
        single.receive([a, b])
        #expect(single.files == [b])
    }
}
