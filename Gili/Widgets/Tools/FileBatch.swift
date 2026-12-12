import SwiftUI
import UniformTypeIdentifiers

/// The files a tool works on, in order. A model, so the list survives the island closing,
/// for example while the file picker is open.
@Observable
final class FileBatch {
    let types: [UTType]
    /// True when the tool takes one file at a time.
    let single: Bool
    private(set) var files: [URL] = []

    init(types: [UTType], single: Bool = false) {
        self.types = types
        self.single = single
    }

    /// Adds the matching files. A single-file tool keeps only the last one.
    func receive(_ urls: [URL]) {
        let accepted = ToolFiles.accepted(urls, by: types)
        guard !accepted.isEmpty else { return }
        if single {
            files = [accepted[accepted.count - 1]]
        } else {
            for url in accepted where !files.contains(url) {
                files.append(url)
            }
        }
    }

    func choose() {
        ToolFiles.choose(types, multiple: !single) { [weak self] in self?.receive($0) }
    }

    func remove(_ url: URL) {
        files.removeAll { $0 == url }
    }

    func move(_ url: URL, by offset: Int) {
        guard let index = files.firstIndex(of: url) else { return }
        let target = index + offset
        guard files.indices.contains(target) else { return }
        files.swapAt(index, target)
    }

    func clear() { files = [] }
}

/// The file list for a tool: drop files here or choose them, reorder, remove.
struct FileBatchList: View {
    let batch: FileBatch
    var prompt: String
    @State private var isTargeted = false

    var body: some View {
        Group {
            if batch.files.isEmpty {
                Button(action: batch.choose) {
                    VStack(spacing: 6) {
                        Image(systemName: "plus.circle")
                            .font(.title2)
                        Text(prompt)
                            .font(.callout)
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(Array(batch.files.enumerated()), id: \.element) { index, url in
                            FileRow(url: url, index: index, batch: batch)
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(isTargeted ? 0.14 : 0.05), in: RoundedRectangle(cornerRadius: 10))
        .dropDestination(for: URL.self) { urls, _ in
            let before = batch.files
            batch.receive(urls)
            return batch.files != before
        } isTargeted: { isTargeted = $0 }
    }
}

private struct FileRow: View {
    let url: URL
    let index: Int
    let batch: FileBatch

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 18, height: 18)
            Text(url.lastPathComponent)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            Text(FileSize.text(for: url))
                .font(.caption)
                .foregroundStyle(.secondary)
            if !batch.single {
                iconButton("chevron.up", "Move up") { batch.move(url, by: -1) }
                    .disabled(index == 0)
                iconButton("chevron.down", "Move down") { batch.move(url, by: 1) }
                    .disabled(index == batch.files.count - 1)
            }
            iconButton("xmark", "Remove") { batch.remove(url) }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private func iconButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
    }
}

/// A row of actions under a tool's file list.
struct ToolActionBar<Leading: View>: View {
    let batch: FileBatch
    let actionTitle: String
    var canRun = true
    let run: () -> Void
    @ViewBuilder var leading: Leading

    var body: some View {
        HStack(spacing: 10) {
            leading
            Spacer(minLength: 0)
            if !batch.files.isEmpty {
                Button(batch.single ? "Choose…" : "Add…", action: batch.choose)
                    .controlSize(.small)
            }
            Button(actionTitle, action: run)
                .buttonStyle(.borderedProminent)
                .tint(.white.opacity(0.2))
                .disabled(batch.files.isEmpty || !canRun)
        }
    }
}

nonisolated enum FileSize {
    static func bytes(of url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
    }

    static func text(for url: URL) -> String {
        bytes(of: url).map(text(bytes:)) ?? ""
    }

    static func text(bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
