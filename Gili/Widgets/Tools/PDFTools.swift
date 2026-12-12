import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// PDF jobs with PDFKit and Core Graphics. They run off the main actor.
nonisolated enum PDFTools {
    /// Joins `inputs`, in order, into one PDF.
    @concurrent
    static func merge(_ inputs: [URL], to output: URL) async throws {
        let merged = PDFDocument()
        for input in inputs {
            let document = try open(input)
            for index in 0..<document.pageCount {
                guard let page = document.page(at: index)?.copy() as? PDFPage else { continue }
                merged.insert(page, at: merged.pageCount)
            }
        }
        try write(merged, to: output)
    }

    /// One page per image, each page the size of its image.
    @concurrent
    static func imagesToPDF(_ images: [URL], to output: URL) async throws {
        let document = PDFDocument()
        for url in images {
            guard let image = NSImage(contentsOf: url), let page = PDFPage(image: image) else {
                throw JobError("\(url.lastPathComponent) isn't an image Gili can read.")
            }
            document.insert(page, at: document.pageCount)
        }
        try write(document, to: output)
    }

    /// Copies the pages in `spec`, like "3-5, 8", into a new PDF.
    @concurrent
    static func extract(_ input: URL, pages spec: String, to output: URL) async throws {
        let document = try open(input)
        let pages = try PageRange.parse(spec, pageCount: document.pageCount)
        let extracted = PDFDocument()
        for number in pages {
            guard let page = document.page(at: number - 1)?.copy() as? PDFPage else { continue }
            extracted.insert(page, at: extracted.pageCount)
        }
        try write(extracted, to: output)
    }

    /// The longest side of a compressed page, in pixels.
    static let maxPixels: Double = 2400

    /// Draws every page again as a JPEG at `quality` (0 to 1) and `dpi`.
    /// Text becomes part of the image, so it can't be selected afterwards.
    @concurrent
    static func compress(
        _ input: URL,
        to output: URL,
        quality: Double,
        dpi: Double = 150,
        progress: JobProgress
    ) async throws {
        guard let source = CGPDFDocument(input as CFURL), source.numberOfPages > 0 else {
            throw JobError("\(input.lastPathComponent) isn't a PDF Gili can read.")
        }
        guard let context = CGContext(output as CFURL, mediaBox: nil, nil) else {
            throw JobError("Couldn't write \(output.lastPathComponent).")
        }
        for number in 1...source.numberOfPages {
            try Task.checkCancellation()
            guard let page = source.page(at: number) else { continue }
            var box = page.getBoxRect(.cropBox)
            // Very large pages, like a photo placed at 72 dpi, are capped in pixels.
            let scale = min(dpi / 72, maxPixels / max(box.width, box.height, 1))
            let image = try jpegPage(page, box: box, scale: scale, quality: quality)
            context.beginPage(mediaBox: &box)
            context.draw(image, in: box)
            context.endPage()
            progress(Double(number) / Double(source.numberOfPages))
        }
        context.closePDF()
    }

    /// Renders one page, then reads it back as JPEG data, so the PDF keeps it compressed.
    private static func jpegPage(_ page: CGPDFPage, box: CGRect, scale: Double, quality: Double) throws -> CGImage {
        let width = Int((box.width * scale).rounded()), height = Int((box.height * scale).rounded())
        guard width > 0, height > 0,
              let bitmap = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { throw JobError("A page is too large to compress.") }
        bitmap.setFillColor(.white)
        bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
        bitmap.interpolationQuality = .high
        bitmap.scaleBy(x: scale, y: scale)
        bitmap.translateBy(x: -box.minX, y: -box.minY)
        bitmap.drawPDFPage(page)
        guard let rendered = bitmap.makeImage() else { throw JobError("Couldn't draw a page.") }

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw JobError("Couldn't encode a page.")
        }
        CGImageDestinationAddImage(destination, rendered, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination),
              let provider = CGDataProvider(data: data),
              let jpeg = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw JobError("Couldn't encode a page.") }
        return jpeg
    }

    private static func open(_ url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else {
            throw JobError("\(url.lastPathComponent) isn't a PDF Gili can read.")
        }
        if document.isLocked {
            throw JobError("\(url.lastPathComponent) is locked with a password.")
        }
        return document
    }

    private static func write(_ document: PDFDocument, to output: URL) throws {
        guard document.pageCount > 0 else { throw JobError("There are no pages to save.") }
        guard document.write(to: output) else { throw JobError("Couldn't write \(output.lastPathComponent).") }
    }
}

/// Page numbers typed by hand, like "3-5, 8".
nonisolated enum PageRange {
    /// The page numbers, from 1, in the order typed.
    static func parse(_ spec: String, pageCount: Int) throws(JobError) -> [Int] {
        var pages: [Int] = []
        let parts = spec.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else { throw JobError("Type the pages to extract, like 3-5, 8.") }
        for part in parts {
            let bounds = part.split(separator: "-", omittingEmptySubsequences: false)
                .map { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard (1...2).contains(bounds.count), let first = bounds[0], let last = bounds.last ?? nil, first <= last else {
                throw JobError("\"\(part)\" isn't a page or a range, like 3-5.")
            }
            guard first >= 1, last <= pageCount else {
                throw JobError("This PDF has \(pageCount) \(pageCount == 1 ? "page" : "pages").")
            }
            pages += Array(first...last)
        }
        return pages
    }
}
