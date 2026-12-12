import AppKit
import SwiftUI

/// The Settings rows for outside tools: where each one is, or how to install it.
struct ExternalToolsSection: View {
    var locator = ToolLocator()
    @State private var paths: [ExternalTool: URL] = [:]

    var body: some View {
        Section {
            ForEach(ExternalTool.allCases) { tool in
                LabeledContent {
                    if let path = paths[tool] {
                        Text(path.path)
                            .textSelection(.enabled)
                            .foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: 6) {
                            Text("Missing. Run \(Text(tool.installCommand).monospaced())")
                                .foregroundStyle(.secondary)
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(tool.installCommand, forType: .string)
                            }
                            .controlSize(.small)
                        }
                    }
                } label: {
                    Label {
                        VStack(alignment: .leading) {
                            Text(tool.name)
                            Text(tool.purpose)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: paths[tool] == nil ? "xmark.circle" : "checkmark.circle.fill")
                            .foregroundStyle(paths[tool] == nil ? .orange : .green)
                    }
                }
            }
        } header: {
            HStack {
                Text("Outside tools")
                Spacer()
                Button("Check again", action: refresh)
                    .controlSize(.small)
            }
        }
        .onAppear(perform: refresh)
    }

    private func refresh() {
        var found: [ExternalTool: URL] = [:]
        for tool in ExternalTool.allCases {
            found[tool] = locator.locate(tool)
        }
        paths = found
    }
}
