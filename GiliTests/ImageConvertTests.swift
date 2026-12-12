import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Gili

struct ImageConvertTests {
    private let folder: URL = {
        let url = FileManager.default.temporaryDirectory.appending(path: "gili-image-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// A `width`×`height` image saved as `type`, with an EXIF orientation.
    private func makeImage(_ name: String, type: UTType, width: Int, height: Int, orientation: Int = 1) throws -> URL {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let url = folder.appending(path: name)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    private func size(of url: URL) -> (Int, Int, String?) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return (0, 0, nil) }
        return (
            (props[kCGImagePropertyPixelWidth] as? Int) ?? 0,
            (props[kCGImagePropertyPixelHeight] as? Int) ?? 0,
            CGImageSourceGetType(source) as String?
        )
    }

    @Test func heicBecomesJPG() async throws {
        let input = try makeImage("photo.heic", type: .heic, width: 400, height: 300)
        let output = folder.appending(path: "photo.jpg")
        try await ImageConvert.convert(input, to: output, format: .jpg, quality: 0.8, maxWidth: nil, ffmpeg: nil)
        let (width, height, type) = size(of: output)
        #expect(width == 400 && height == 300)
        #expect(type == UTType.jpeg.identifier)
    }

    @Test func maxWidthShrinksButNeverEnlarges() async throws {
        let input = try makeImage("wide.png", type: .png, width: 2000, height: 1000)
        let small = folder.appending(path: "small.png")
        try await ImageConvert.convert(input, to: small, format: .png, quality: 1, maxWidth: 1000, ffmpeg: nil)
        #expect(size(of: small).0 == 1000)
        #expect(size(of: small).1 == 500)

        let same = folder.appending(path: "same.png")
        try await ImageConvert.convert(input, to: same, format: .png, quality: 1, maxWidth: 3840, ffmpeg: nil)
        #expect(size(of: same).0 == 2000)
    }

    @Test func rotatedPhotoComesOutUpright() async throws {
        // Orientation 6: stored 400×300, shown 300×400.
        let input = try makeImage("portrait.jpg", type: .jpeg, width: 400, height: 300, orientation: 6)
        let output = folder.appending(path: "upright.png")
        try await ImageConvert.convert(input, to: output, format: .png, quality: 1, maxWidth: 150, ffmpeg: nil)
        #expect(size(of: output).0 == 150)
        #expect(size(of: output).1 == 200)
    }

    @Test(.enabled(if: ToolLocator().locate(.ffmpeg) != nil, "needs ffmpeg"))
    func heicBecomesWebP() async throws {
        let input = try makeImage("photo.heic", type: .heic, width: 400, height: 300)
        let output = folder.appending(path: "photo.webp")
        try await ImageConvert.convert(input, to: output, format: .webp, quality: 0.8, maxWidth: nil, ffmpeg: ToolLocator().locate(.ffmpeg))
        let (width, height, type) = size(of: output)
        #expect(width == 400 && height == 300)
        #expect(type == UTType.webP.identifier)
    }

    @Test func webpWithoutFfmpegExplains() async throws {
        let input = try makeImage("a.png", type: .png, width: 10, height: 10)
        await #expect(throws: JobError("WebP needs ffmpeg. Install it with brew install ffmpeg.")) {
            try await ImageConvert.convert(input, to: self.folder.appending(path: "a.webp"), format: .webp, quality: 0.8, maxWidth: nil, ffmpeg: nil)
        }
    }

    @Test func notAnImage() async throws {
        let input = folder.appending(path: "fake.png")
        try Data("nope".utf8).write(to: input)
        await #expect(throws: JobError("fake.png isn't an image Gili can read.")) {
            try await ImageConvert.convert(input, to: self.folder.appending(path: "b.jpg"), format: .jpg, quality: 0.8, maxWidth: nil, ffmpeg: nil)
        }
    }
}
