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

    @Test func cancellingAlsoStopsChildren() async throws {
        let pid = Mutex<pid_t?>(nil)
        // Perl doesn't pass SIGTERM on to its child, unlike sh, so the child outlives
        // it unless the whole process group gets the signal, as yt-dlp's ffmpeg would.
        let script = #"$|=1; my $c = fork(); if (!$c) { exec("/bin/sleep", "30") } print "$c\n"; waitpid($c, 0);"#
        let task = Task {
            try await ProcessRunner.run(URL(filePath: "/usr/bin/perl"), arguments: ["-e", script]) { line in
                pid.withLock { $0 = pid_t(line) }
            }
        }
        while pid.withLock({ $0 }) == nil { try await Task.sleep(for: .milliseconds(20)) }
        let child = try #require(pid.withLock { $0 })
        let start = ContinuousClock.now
        task.cancel()
        _ = await task.result
        // An orphaned child would hold the output pipe open until it exits.
        #expect(ContinuousClock.now - start < .seconds(5))
        // The orphaned child is reaped by launchd, so give it a moment to disappear.
        let deadline = ContinuousClock.now + .seconds(2)
        while kill(child, 0) == 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(kill(child, 0) != 0)
        kill(child, SIGKILL)
    }
}
