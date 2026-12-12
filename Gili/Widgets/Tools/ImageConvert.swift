import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// What an image becomes.
nonisolated enum ImageFormat: String, CaseIterable, Identifiable, Sendable {
    case jpg, png, webp

    var id: String { rawValue }
    var label: String { self == .webp ? "WebP" : rawValue.uppercased() }
    var usesQuality: Bool { self != .png }
}

/// Image convert and compress. JPG and PNG go through ImageIO. WebP goes through ffmpeg,
/// because ImageIO can read WebP but not reliably write it.
nonisolated enum ImageConvert {
    /// Converts `input` to `output`. `maxWidth` shrinks wider images and never enlarges.
    @concurrent
    static func convert(
        _ input: URL,
        to output: URL,
        format: ImageFormat,
        quality: Double,
        maxWidth: Int?,
        ffmpeg: URL?
    ) async throws {
        let image = try load(input, maxWidth: maxWidth)
        switch format {
        case .jpg:
            try write(image, to: output, type: .jpeg, quality: quality)
        case .png:
            try write(image, to: output, type: .png, quality: nil)
        case .webp:
            guard let ffmpeg else {
                throw JobError("WebP needs ffmpeg. Install it with \(ExternalTool.ffmpeg.installCommand).")
            }
            let temporary = FileManager.default.temporaryDirectory.appending(path: "gili-\(UUID().uuidString).png")
            defer { try? FileManager.default.removeItem(at: temporary) }
            try write(image, to: temporary, type: .png, quality: nil)
            try await ProcessRunner.run(ffmpeg, arguments: webpArguments(input: temporary, output: output, quality: quality))
        }
    }

    static func webpArguments(input: URL, output: URL, quality: Double) -> [String] {
        [
            "-hide_banner", "-loglevel", "error", "-nostdin",
            "-i", input.path,
            "-c:v", "libwebp", "-quality", String(Int((quality * 100).rounded())),
            "-n", output.path,
        ]
    }

    /// The image, upright, and no wider than `maxWidth`.
    static func load(_ url: URL, maxWidth: Int?) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue
        else { throw JobError("\(url.lastPathComponent) isn't an image Gili can read.") }

        // EXIF orientations 5–8 swap width and height once the image is upright.
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let uprightWidth = orientation >= 5 ? height : width
        let longSide = max(width, height)
        let scale = maxWidth.map { min(1, Double($0) / uprightWidth) } ?? 1
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int((longSide * scale).rounded()),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw JobError("Couldn't read \(url.lastPathComponent).")
        }
        return image
    }

    private static func write(_ image: CGImage, to url: URL, type: UTType, quality: Double?) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw JobError("Couldn't write \(url.lastPathComponent).")
        }
        var options: [CFString: Any] = [:]
        if let quality { options[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw JobError("Couldn't write \(url.lastPathComponent).")
        }
    }
}

/// The settings for Image convert.
@Observable
final class ImageConvertModel {
    let batch = FileBatch(types: [.image])
    var format: ImageFormat = .jpg
    var quality = 0.8
    /// The widest an image may be, or nil to keep its size.
    var maxWidth: Int?

    static let widths = [3840, 2560, 1920, 1280, 1024, 640]
}

extension ToolsWidget {
    func runImageConvert() {
        let model = imageConvert
        let inputs = model.batch.files
        guard !inputs.isEmpty else { return }
        let format = model.format, quality = model.quality, maxWidth = model.maxWidth
        let ffmpeg = format == .webp ? ToolLocator().locate(.ffmpeg) : nil
        // Same format and size: add a suffix, so the output doesn't look like the original.
        let outputs = inputs.map { input in
            let sameFormat = UTType(filenameExtension: input.pathExtension)?.conforms(to: utType(format)) == true
            return OutputPath.nextTo(input, extension: format.rawValue, suffix: sameFormat ? "converted" : nil)
        }
        runner.run(inputs.count == 1 ? "Convert image" : "Convert \(inputs.count) images", symbol: "photo") { progress in
            var made: [URL] = []
            for (index, input) in inputs.enumerated() {
                try Task.checkCancellation()
                try await ImageConvert.convert(
                    input, to: outputs[index], format: format, quality: quality, maxWidth: maxWidth, ffmpeg: ffmpeg
                )
                made.append(outputs[index])
                progress(Double(index + 1) / Double(inputs.count))
            }
            let detail = made.count == 1 ? Self.sizeChange(from: inputs[0], to: made[0]).map { "\(made[0].lastPathComponent) · \($0)" } : nil
            return JobOutput(made, detail: detail)
        }
        model.batch.clear()
    }

    private func utType(_ format: ImageFormat) -> UTType {
        switch format {
        case .jpg: .jpeg
        case .png: .png
        case .webp: .webP
        }
    }
}

struct ImageConvertPanel: View {
    let tools: ToolsWidget
    @Bindable var model: ImageConvertModel

    var body: some View {
        VStack(spacing: 8) {
            FileBatchList(batch: model.batch, prompt: "Drop HEIC, PNG or JPG images here, or click to choose")
            HStack(spacing: 10) {
                Picker("Format", selection: $model.format) {
                    ForEach(ImageFormat.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Picker("Width", selection: $model.maxWidth) {
                    Text("Original size").tag(Int?.none)
                    ForEach(ImageConvertModel.widths, id: \.self) { Text("Max \($0) px").tag(Int?.some($0)) }
                }
                .labelsHidden()
                .fixedSize()
                if model.format.usesQuality {
                    Slider(value: $model.quality, in: 0.3...1)
                        .frame(width: 80)
                        .controlSize(.small)
                    Text("\(Int((model.quality * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 32, alignment: .leading)
                }
                Spacer(minLength: 0)
            }
            ToolActionBar(batch: model.batch, actionTitle: "Convert", run: tools.runImageConvert) {
                Text("Saves next to each image. Originals stay.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
    }
}
