import Foundation
import Synchronization
import Testing
@testable import Gili

struct ToolLocatorTests {
    @Test func findsTheFirstFolderThatHasTheTool() {
        let locator = ToolLocator(searchFolders: ["/a", "/b", "/c"]) { $0 == "/b/ffmpeg" || $0 == "/c/ffmpeg" }
        #expect(locator.locate(.ffmpeg)?.path == "/b/ffmpeg")
    }

    @Test func missingToolIsNil() {
        let locator = ToolLocator(searchFolders: ["/a"]) { _ in false }
        #expect(locator.locate(.ytDLP) == nil)
        #expect(ExternalTool.ytDLP.installCommand == "brew install yt-dlp")
    }
}

struct ProcessRunnerTests {
    private let shell = URL(filePath: "/bin/sh")

    @Test func streamsLinesFromStdoutAndStderr() async throws {
        let lines = Mutex<[String]>([])
        try await ProcessRunner.run(shell, arguments: ["-c", "echo one; echo two >&2; printf 'a\\rb\\n'"]) { line in
            lines.withLock { $0.append(line) }
        }
        #expect(lines.withLock { $0 } == ["one", "two", "a", "b"])
    }

    @Test func nonZeroExitKeepsTheLastLines() async {
        await #expect(throws: ProcessFailure.failed(status: 3, output: ["boom"])) {
            try await ProcessRunner.run(self.shell, arguments: ["-c", "echo boom; exit 3"])
        }
        #expect(ProcessFailure.failed(status: 3, output: ["boom", ""]).message == "boom")
    }

    @Test func missingExecutableCannotStart() async {
        await #expect {
            try await ProcessRunner.run(URL(filePath: "/nonexistent/tool"), arguments: [])
        } throws: { error in
            if case .couldNotStart = error as? ProcessFailure { return true }
            return false
        }
    }

    @Test func cancellingStopsTheTool() async {
        let task = Task {
            try await ProcessRunner.run(shell, arguments: ["-c", "sleep 30"])
        }
        try? await Task.sleep(for: .milliseconds(200))
        let start = ContinuousClock.now
        task.cancel()
        let result = await task.result
        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(throws: ProcessFailure.cancelled) { try result.get() }
    }
}
