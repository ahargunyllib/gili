import AppKit
import CoreGraphics
import SwiftUI
import Vision

/// Reads text and barcodes from an image with Vision.
nonisolated enum VisionReader {
    /// The text in the image, line by line. Vision has no Indonesian, but Indonesian
    /// is plain Latin script, so en-US reads it fine.
    @concurrent
    static func text(in url: URL) async throws -> String {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = [Locale.Language(identifier: "en-US")]
        request.usesLanguageCorrection = true
        let observations = try await request.perform(on: url)
        return observations
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    /// The payloads of the QR codes and barcodes in the image.
    @concurrent
    static func barcodes(in url: URL) async throws -> [String] {
        let request = DetectBarcodesRequest()
        let observations = try await request.perform(on: url)
        return observations.compactMap(\.payloadString)
    }
}

/// Selects an area of the screen with `screencapture -i`, which draws the system's own
/// crosshair. Gili needs Screen Recording for the capture to include other apps' windows.
nonisolated enum ScreenCapture {
    static let tool = URL(filePath: "/usr/sbin/screencapture")

    /// The captured area as a PNG, or nil when the selection was cancelled with Escape.
    static func selectArea() async throws -> URL? {
        let url = FileManager.default.temporaryDirectory.appending(path: "gili-capture-\(UUID().uuidString).png")
        try await ProcessRunner.run(tool, arguments: ["-i", "-x", "-t", "png", url.path])
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

/// Copy text from the screen, read a QR code, and pick a color.
@Observable
final class ScreenHelpers {
    /// Recently picked colors as hex, newest first.
    private(set) var swatches: [String]
    static let swatchLimit = 12

    private let island: Island
    private let storage: WidgetStorage
    private let pasteboard: NSPasteboard

    init(island: Island, storage: WidgetStorage, pasteboard: NSPasteboard = .general) {
        self.island = island
        self.storage = storage
        self.pasteboard = pasteboard
        swatches = storage.decoded([String].self, for: "swatches") ?? []
    }

    // MARK: Text

    func copyTextFromScreen() {
        Usage.record("tools", "Copy text from screen")
        captureThen { [weak self] url in await self?.copyText(in: url) }
    }

    func copyText(in url: URL) async {
        do {
            let text = try await VisionReader.text(in: url)
            guard !text.isEmpty else {
                island.pop(Pop(source: "tools", symbol: "text.viewfinder", title: "No text found", detail: "Try a larger area."))
                return
            }
            copy(text)
            let firstLine = text.split(separator: "\n").first.map(String.init) ?? text
            island.pop(Pop(source: "tools", symbol: "doc.on.clipboard", title: "Text copied", detail: firstLine))
        } catch {
            island.pop(Pop(source: "tools", symbol: "exclamationmark.triangle.fill", title: "Couldn't read text", detail: error.localizedDescription))
        }
    }

    // MARK: QR codes

    func readQRFromScreen() {
        Usage.record("tools", "Read QR code")
        captureThen { [weak self] url in await self?.readQR(in: url) }
    }

    func readQR(in url: URL) async {
        do {
            guard let payload = try await VisionReader.barcodes(in: url).first else {
                island.pop(Pop(source: "tools", symbol: "qrcode.viewfinder", title: "No QR code found", detail: "Select the whole code."))
                return
            }
            copy(payload)
            let link = MediaDownloader.webLink(payload)
            island.pop(Pop(
                source: "tools",
                symbol: "qrcode",
                title: "QR code copied",
                detail: payload,
                duration: .seconds(6),
                action: link.map { link in PopAction(title: "Open") { NSWorkspace.shared.open(link) } }
            ))
        } catch {
            island.pop(Pop(source: "tools", symbol: "exclamationmark.triangle.fill", title: "Couldn't read the code", detail: error.localizedDescription))
        }
    }

    // MARK: Colors

    func pickColor() {
        Usage.record("tools", "Pick color")
        island.close()
        NSApp.activate()
        NSColorSampler().show { [weak self] color in
            guard let color else { return }
            MainActor.assumeIsolated { self?.picked(color) }
        }
    }

    func copySwatch(_ hex: String) {
        copy(hex)
        remember(hex)
        island.pop(Pop(source: "tools", symbol: "eyedropper", title: "Copied \(hex)"))
    }

    func clearSwatches() {
        swatches = []
        storage.encode(swatches, for: "swatches")
    }

    private func picked(_ color: NSColor) {
        guard let hex = Self.hex(color) else { return }
        copySwatch(hex)
    }

    private func remember(_ hex: String) {
        swatches.removeAll { $0 == hex }
        swatches.insert(hex, at: 0)
        if swatches.count > Self.swatchLimit { swatches.removeLast(swatches.count - Self.swatchLimit) }
        storage.encode(swatches, for: "swatches")
    }

    /// "#RRGGBB" in sRGB.
    nonisolated static func hex(_ color: NSColor) -> String? {
        guard let srgb = color.usingColorSpace(.sRGB) else { return nil }
        let channels = [srgb.redComponent, srgb.greenComponent, srgb.blueComponent]
            .map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return "#" + channels.map { String(format: "%02X", $0) }.joined()
    }

    nonisolated static func color(hex: String) -> Color {
        let value = Int(hex.dropFirst(), radix: 16) ?? 0
        return Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    // MARK: Capture

    /// Closes the island, asks for Screen Recording the first time, selects an area,
    /// then hands the image to `read`. Escape cancels without a message.
    private func captureThen(_ read: @escaping (URL) async -> Void) {
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            island.pop(Pop(
                source: "tools",
                symbol: "lock.shield",
                title: "Allow Screen Recording",
                detail: "Turn on Gili in Privacy & Security, then try again.",
                duration: .seconds(8),
                action: PopAction(title: "Open") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
            ))
            return
        }
        island.close()
        Task { [weak self] in
            do {
                guard let url = try await ScreenCapture.selectArea() else { return }
                defer { try? FileManager.default.removeItem(at: url) }
                await read(url)
            } catch {
                self?.island.pop(Pop(source: "tools", symbol: "exclamationmark.triangle.fill", title: "Capture failed", detail: JobRunner.message(for: error)))
            }
        }
    }

    private func copy(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}

/// The color picker's panel: pick, and the recent colors.
struct ColorPickerPanel: View {
    let helpers: ScreenHelpers

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button {
                    helpers.pickColor()
                } label: {
                    Label("Pick a color", systemImage: "eyedropper")
                }
                .buttonStyle(.borderedProminent)
                .tint(.white.opacity(0.2))
                Text("Click anywhere on screen. The hex code is copied.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
            }
            if helpers.swatches.isEmpty {
                Text("Colors you pick show up here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
                    ForEach(helpers.swatches, id: \.self) { hex in
                        Button {
                            helpers.copySwatch(hex)
                        } label: {
                            VStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(ScreenHelpers.color(hex: hex))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.2)))
                                    .frame(height: 28)
                                Text(hex)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .help("Copy \(hex)")
                    }
                }
                Button("Clear", action: helpers.clearSwatches)
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
