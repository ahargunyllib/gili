import Foundation

/// Where a tool writes its output. Output goes next to the input file, or to Downloads
/// for downloads, and never overwrites a file: a " (1)" suffix is added instead.
nonisolated enum OutputPath {
    static var downloads: URL { URL.downloadsDirectory }

    /// `url`, or the first "name (n).ext" beside it that doesn't exist yet.
    static func unique(
        _ url: URL,
        exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> URL {
        guard exists(url.path) else { return url }
        let folder = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        var n = 1
        while true {
            let name = ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
            let candidate = folder.appending(path: name)
            if !exists(candidate.path) { return candidate }
            n += 1
        }
    }

    /// A free path beside `input`, named after it, with a new extension and an optional suffix.
    /// For example `photo.heic` → `photo.jpg`, or `report.pdf` → `report compressed.pdf`.
    static func nextTo(
        _ input: URL,
        extension ext: String,
        suffix: String? = nil,
        exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> URL {
        var base = input.deletingPathExtension().lastPathComponent
        if let suffix { base += " \(suffix)" }
        let url = input.deletingLastPathComponent().appending(path: base).appendingPathExtension(ext)
        return unique(url, exists: exists)
    }
}
