import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Gili

struct OutputPathTests {
    @Test func freePathIsKept() {
        let url = URL(filePath: "/x/a.pdf")
        #expect(OutputPath.unique(url) { _ in false } == url)
    }

    @Test func takenPathGetsANumber() {
        let taken: Set = ["/x/a.pdf", "/x/a (1).pdf"]
        #expect(OutputPath.unique(URL(filePath: "/x/a.pdf")) { taken.contains($0) }.path == "/x/a (2).pdf")
        #expect(OutputPath.unique(URL(filePath: "/x/notes")) { $0 == "/x/notes" }.path == "/x/notes (1)")
    }

    @Test func nextToTheInput() {
        let input = URL(filePath: "/x/photo.heic")
        #expect(OutputPath.nextTo(input, extension: "jpg") { _ in false }.path == "/x/photo.jpg")
        #expect(OutputPath.nextTo(URL(filePath: "/x/r.pdf"), extension: "pdf", suffix: "compressed") { _ in false }.path == "/x/r compressed.pdf")
        #expect(OutputPath.nextTo(URL(filePath: "/x/r.pdf"), extension: "pdf") { $0 == "/x/r.pdf" }.path == "/x/r (1).pdf")
    }
}

@MainActor
struct JobRunnerTests {
    @Test func jobShowsInPeekThenPops() async throws {
        let island = Island()
        let runner = JobRunner(island: island)
        let output = URL(filePath: "/x/out.pdf")
        let job = runner.run("Merge", symbol: "doc") { progress in
            progress(0.5)
            try await Task.sleep(for: .milliseconds(50))
            return JobOutput([output])
        }
        #expect(island.tasks.count == 1)
        #expect(island.activeCandidate?.priority == PeekPriority.runningTask)

        try await waitUntil { job.state != .running }
        #expect(job.state == .done(JobOutput([output])))
        #expect(island.tasks.isEmpty)
        #expect(island.currentPop?.title == "Merge done")
        #expect(island.currentPop?.detail == "out.pdf")
        #expect(island.currentPop?.action != nil)
    }

    @Test func failureBecomesAMessage() async throws {
        let island = Island()
        let runner = JobRunner(island: island)
        let job = runner.run("Convert", symbol: "photo") { _ in throw JobError("Not an image") }
        try await waitUntil { job.state != .running }
        #expect(job.state == .failed("Not an image"))
        #expect(island.currentPop?.title == "Convert failed")
        #expect(island.tasks.isEmpty)
    }

    @Test func cancelledJobDoesNotPop() async throws {
        let island = Island()
        let runner = JobRunner(island: island)
        let job = runner.run("Download", symbol: "arrow.down") { _ in
            try await Task.sleep(for: .seconds(30))
            return JobOutput()
        }
        job.cancel()
        try await waitUntil { job.state != .running }
        #expect(job.state == .cancelled)
        #expect(island.currentPop == nil)
        #expect(island.tasks.isEmpty)
    }

    @Test func aQueueRunsTwoAtATimeInOrder() async throws {
        let island = Island()
        let runner = JobRunner(island: island)
        var gates: [CheckedContinuation<Void, Never>] = []
        func download(_ name: String) -> Job {
            runner.run("Download", symbol: "arrow.down", subtitle: name, queue: .downloads) { _ in
                await withCheckedContinuation { gates.append($0) }
                return JobOutput([URL(filePath: "/x/\(name)")])
            }
        }
        let jobs = ["a", "b", "c", "d"].map(download)
        #expect(jobs.map(\.state) == [.running, .running, .waiting, .waiting])
        #expect(island.tasks.count == 2)

        // Cancelling a waiting job takes it out of the line; it never starts.
        jobs[2].cancel()
        #expect(jobs[2].state == .cancelled)

        try await waitUntil { gates.count == 2 }
        gates.removeFirst().resume()
        try await waitUntil { jobs[0].state != .running }
        #expect(jobs[3].state == .running)
        #expect(island.tasks.count == 2)

        try await waitUntil { gates.count == 2 }
        gates.forEach { $0.resume() }
        try await waitUntil { jobs[1].state != .running && jobs[3].state != .running }
        #expect(jobs[3].state == .done(JobOutput([URL(filePath: "/x/d")])))
        #expect(island.tasks.isEmpty)
    }

    @Test func jobsOutsideAQueueNeverWait() {
        let runner = JobRunner(island: Island())
        let jobs = (0..<3).map { _ in
            runner.run("Convert", symbol: "photo") { _ in
                try await Task.sleep(for: .seconds(30))
                return JobOutput()
            }
        }
        #expect(jobs.allSatisfy { $0.state == .running })
        jobs.forEach { $0.cancel() }
    }

    @Test func toolFilesMatchTheirTypes() {
        let urls = [URL(filePath: "/x/a.pdf"), URL(filePath: "/x/b.png"), URL(filePath: "/x/c.txt")]
        #expect(ToolFiles.accepted(urls, by: [.pdf]).map(\.lastPathComponent) == ["a.pdf"])
        #expect(ToolFiles.accepted(urls, by: [.image]).map(\.lastPathComponent) == ["b.png"])
    }

    @Test func toolLinksAreWebLinksOnly() {
        let urls = [URL(string: "https://youtu.be/abc")!, URL(filePath: "/x/a.pdf"), URL(string: "ftp://x.com/f")!]
        #expect(ToolFiles.webLinks(urls).map(\.absoluteString) == ["https://youtu.be/abc"])
    }

    @Test func droppedLinkFillsTheDownloader() {
        let downloader = MediaDownloader(runner: JobRunner(island: Island()))
        downloader.receive(URL(string: "https://x.com/a/status/1")!)
        #expect(downloader.link == "https://x.com/a/status/1")
    }

    @Test func dropsGoToThePageOnlyOnItsTab() {
        let island = Island()
        island.pageDropTabs = ["tools"]
        island.open(tab: "shelf")
        #expect(!island.pageTakesDrops)
        island.selectedTab = "tools"
        #expect(island.pageTakesDrops)
        island.close()
        #expect(!island.pageTakesDrops)
        island.tabFrames = ["tools": CGRect(x: 10, y: 0, width: 50, height: 20)]
        #expect(island.tab(at: CGPoint(x: 20, y: 10)) == "tools")
        #expect(island.tab(at: CGPoint(x: 80, y: 10)) == nil)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}
