import Foundation

/// An outside command-line tool that Gili runs with `Process`.
nonisolated enum ExternalTool: String, CaseIterable, Identifiable, Sendable {
    case ytDLP = "yt-dlp"
    case ffmpeg

    var id: String { rawValue }

    /// The executable's file name.
    var name: String { rawValue }

    /// What it is for, shown in Settings.
    var purpose: String {
        switch self {
        case .ytDLP: "Media downloader"
        case .ffmpeg: "Downloads, WebP and video conversion"
        }
    }

    /// How to install it, shown when it is missing.
    var installCommand: String { "brew install \(name)" }
}

/// Finds outside tools by absolute path. GUI apps don't inherit the shell's PATH,
/// so Gili checks the places Homebrew and Nix put them.
nonisolated struct ToolLocator: Sendable {
    var searchFolders: [String]
    var isExecutable: @Sendable (String) -> Bool

    init(
        searchFolders: [String] = ToolLocator.defaultFolders,
        isExecutable: @escaping @Sendable (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) {
        self.searchFolders = searchFolders
        self.isExecutable = isExecutable
    }

    /// Homebrew, nix-darwin, Nix per-user profiles, then the classic Homebrew folder.
    static let defaultFolders: [String] = [
        "/opt/homebrew/bin",
        "/run/current-system/sw/bin",
        "/etc/profiles/per-user/\(NSUserName())/bin",
        "\(NSHomeDirectory())/.nix-profile/bin",
        "/usr/local/bin",
    ]

    /// The tool's absolute path, or nil when it isn't installed in any known folder.
    func locate(_ tool: ExternalTool) -> URL? {
        for folder in searchFolders {
            let path = (folder as NSString).appendingPathComponent(tool.name)
            if isExecutable(path) { return URL(filePath: path) }
        }
        return nil
    }
}
