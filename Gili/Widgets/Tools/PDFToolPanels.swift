import SwiftUI

/// Starts the PDF jobs. Output goes next to the first input and never overwrites a file.
extension ToolsWidget {
    func runMerge() {
        let inputs = merge.files
        guard let first = inputs.first else { return }
        let output = OutputPath.nextTo(first, extension: "pdf", suffix: "merged")
        runner.run("Merge PDFs", symbol: "doc.on.doc") { _ in
            try await PDFTools.merge(inputs, to: output)
            return JobOutput([output])
        }
        merge.clear()
    }

    func runImagesToPDF() {
        let inputs = imagesToPDF.files
        guard let first = inputs.first else { return }
        let output = OutputPath.nextTo(first, extension: "pdf")
        runner.run("Images to PDF", symbol: "photo.on.rectangle") { _ in
            try await PDFTools.imagesToPDF(inputs, to: output)
            return JobOutput([output])
        }
        imagesToPDF.clear()
    }

    func runCompress() {
        guard let input = compress.files.first else { return }
        let output = OutputPath.nextTo(input, extension: "pdf", suffix: "compressed")
        let quality = compressQuality
        runner.run("Compress PDF", symbol: "arrow.down.right.and.arrow.up.left") { progress in
            do {
                try await PDFTools.compress(input, to: output, quality: quality, progress: progress)
            } catch {
                try? FileManager.default.removeItem(at: output)
                throw error
            }
            // Text-only PDFs grow when their pages become images. Keep only the original then.
            if let before = FileSize.bytes(of: input), let after = FileSize.bytes(of: output), after >= before {
                try? FileManager.default.removeItem(at: output)
                throw JobError("It would grow to \(FileSize.text(bytes: after)), so the original stays as it is.")
            }
            return JobOutput([output], detail: Self.sizeChange(from: input, to: output))
        }
        compress.clear()
    }

    func runExtract() {
        guard let input = extract.files.first else { return }
        let spec = extractPages
        let output = OutputPath.nextTo(input, extension: "pdf", suffix: "pages \(spec.replacingOccurrences(of: " ", with: ""))")
        runner.run("Extract pages", symbol: "doc.text.magnifyingglass") { _ in
            try await PDFTools.extract(input, pages: spec, to: output)
            return JobOutput([output])
        }
    }

    /// "2.4 MB → 812 KB".
    static func sizeChange(from input: URL, to output: URL) -> String? {
        guard let before = FileSize.bytes(of: input), let after = FileSize.bytes(of: output) else { return nil }
        return "\(FileSize.text(bytes: before)) → \(FileSize.text(bytes: after))"
    }
}

struct MergePDFPanel: View {
    let tools: ToolsWidget

    var body: some View {
        VStack(spacing: 8) {
            FileBatchList(batch: tools.merge, prompt: "Drop PDFs here, or click to choose")
            ToolActionBar(batch: tools.merge, actionTitle: "Merge", run: tools.runMerge) {
                hint("Pages join in this order.")
            }
        }
    }
}

struct ImagesToPDFPanel: View {
    let tools: ToolsWidget

    var body: some View {
        VStack(spacing: 8) {
            FileBatchList(batch: tools.imagesToPDF, prompt: "Drop images here, or click to choose")
            ToolActionBar(batch: tools.imagesToPDF, actionTitle: "Make PDF", run: tools.runImagesToPDF) {
                hint("One page per image, in this order.")
            }
        }
    }
}

struct CompressPDFPanel: View {
    @Bindable var tools: ToolsWidget

    var body: some View {
        VStack(spacing: 8) {
            FileBatchList(batch: tools.compress, prompt: "Drop a PDF here, or click to choose")
            ToolActionBar(batch: tools.compress, actionTitle: "Compress", run: tools.runCompress) {
                Text("Quality")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Slider(value: $tools.compressQuality, in: 0.2...0.9)
                    .frame(width: 110)
                    .controlSize(.small)
                Text("\(Int((tools.compressQuality * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 32, alignment: .leading)
            }
            hint("Pages become images, so text can't be selected afterwards. The original stays.")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ExtractPagesPanel: View {
    @Bindable var tools: ToolsWidget

    var body: some View {
        VStack(spacing: 8) {
            FileBatchList(batch: tools.extract, prompt: "Drop a PDF here, or click to choose")
            ToolActionBar(
                batch: tools.extract,
                actionTitle: "Extract",
                canRun: !tools.extractPages.trimmingCharacters(in: .whitespaces).isEmpty,
                run: tools.runExtract
            ) {
                Text("Pages")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                TextField("3-5, 8", text: $tools.extractPages)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                    .onSubmit(tools.runExtract)
            }
        }
    }
}

private func hint(_ text: String) -> some View {
    Text(text)
        .font(.caption)
        .foregroundStyle(.tertiary)
        .lineLimit(1)
}
