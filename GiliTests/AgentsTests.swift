import Foundation
import Synchronization
import Testing
@testable import Gili

struct T3ThreadsTests {
    private let list = Data("""
    [{"threadId":"a","projectId":"p","title":"Fix login","link":"https://app.t3.codes/threads/x/a","status":"running","updatedAt":"2026-12-12T03:00:19.458Z","settled":false},
     {"threadId":"b","projectId":"p","title":"Docs","link":null,"status":"completed","updatedAt":"2026-12-11T01:00:00.000Z","settled":true}]
    """.utf8)

    @Test func decodesTheList() throws {
        let threads = try T3Threads.threads(from: list)
        #expect(threads.map(\.title) == ["Fix login", "Docs"])
        #expect(threads[0].isRunning)
        #expect(threads[1].link == nil)
        #expect(threads[0].updated == Date(timeIntervalSince1970: 1_797_044_419.458))
    }

    @Test func readsPendingRequests() throws {
        let show = Data(#"{"thread":{"threadId":"a","pendingRequestCount":2},"messages":[],"error":null}"#.utf8)
        #expect(try T3Threads.pendingRequests(from: show) == 2)
        #expect(try T3Threads.pendingRequests(from: Data(#"{"thread":{}}"#.utf8)) == 0)
    }

    @Test func finishedMeansItWasRunning() throws {
        let before = try T3Threads.threads(from: list)
        var now = before
        now[0].status = "completed"
        #expect(T3Threads.finished(before: before, now: now).map(\.threadId) == ["a"])
        #expect(T3Threads.finished(before: now, now: now).isEmpty)
    }
}

/// The CLI's list output, changed between polls.
private nonisolated final class ListOutput: Sendable {
    private let text: Mutex<String>
    init(_ text: String) { self.text = Mutex(text) }
    var value: String {
        get { text.withLock { $0 } }
        set { text.withLock { $0 = newValue } }
    }
}

@MainActor
struct AgentsServiceTests {
    private let cli = URL(filePath: "/t3")

    private func thread(_ id: String, _ status: String, updated: String = "2026-12-12T03:00:00.000Z") -> String {
        #"{"threadId":"\#(id)","title":"Thread \#(id)","link":"https://t3/\#(id)","status":"\#(status)","updatedAt":"\#(updated)"}"#
    }

    private func makeService(island: Island, list: ListOutput, pending: Int = 0) throws -> AgentsService {
        let defaults = try #require(UserDefaults(suiteName: "gili-tests-\(UUID().uuidString)"))
        let storage = WidgetStorage(widgetID: "agents", defaults: defaults)
        let service = AgentsService(storage: storage, island: island, cli: cli, cliExists: { true }) { _, arguments in
            if arguments[1] == "show" {
                return Data(#"{"thread":{"pendingRequestCount":\#(pending)}}"#.utf8)
            }
            return Data(list.value.utf8)
        }
        service.projects = ["/Users/me/projects/gili"]
        return service
    }

    @Test func aFinishedThreadPopsOnce() async throws {
        let island = Island()
        let list = ListOutput("[\(thread("a", "running"))]")
        let service = try makeService(island: island, list: list)

        await service.refresh()
        #expect(island.currentPop == nil)
        #expect(service.rows.first?.project == "gili")

        list.value = "[\(thread("a", "completed"))]"
        await service.refresh()
        #expect(island.currentPop?.title == "Agent done")
        #expect(island.currentPop?.detail == "Thread a")

        island.dismissPop()
        await service.refresh()
        #expect(island.currentPop == nil)
    }

    @Test func threadsDoneBeforeTheFirstPollDontPop() async throws {
        let island = Island()
        let service = try makeService(island: island, list: ListOutput("[\(thread("a", "completed"))]"))
        await service.refresh()
        #expect(island.currentPop == nil)
    }

    @Test func aWaitingThreadIsFirst() async throws {
        let island = Island()
        let list = ListOutput("[\(thread("a", "completed")),\(thread("b", "running"))]")
        let service = try makeService(island: island, list: list, pending: 1)
        await service.refresh()
        #expect(service.waiting?.thread.threadId == "b")
        #expect(service.rows.first?.thread.threadId == "b")
    }

    @Test func showsOnlyTodayAndRunning() {
        let calendar = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_797_044_419)
        func row(_ id: String, _ status: String, _ updated: String) -> AgentsService.Row {
            let thread = T3Threads.Thread(threadId: id, title: id, link: nil, status: status, updatedAt: updated)
            return AgentsService.Row(thread: thread, project: "p", needsYou: false)
        }
        let rows = [
            row("old", "completed", "2026-11-01T00:00:00.000Z"),
            row("today", "completed", "2026-12-12T01:00:00.000Z"),
            row("old-running", "running", "2026-11-01T00:00:00.000Z"),
        ]
        #expect(AgentsService.visible(rows, now: now, calendar: calendar).map(\.thread.threadId) == ["old-running", "today"])
    }

    @Test func missingCLIIsUnavailable() async throws {
        let defaults = try #require(UserDefaults(suiteName: "gili-tests-\(UUID().uuidString)"))
        let service = AgentsService(
            storage: WidgetStorage(widgetID: "agents", defaults: defaults),
            island: Island(), cli: cli, cliExists: { false }
        ) { _, _ in Data() }
        service.projects = ["/x"]
        await service.refresh()
        #expect(service.problem?.contains("~/.t3/bin/t3") == true)
    }

    @Test func aDownServerIsUnavailable() async throws {
        let defaults = try #require(UserDefaults(suiteName: "gili-tests-\(UUID().uuidString)"))
        let service = AgentsService(
            storage: WidgetStorage(widgetID: "agents", defaults: defaults),
            island: Island(), cli: cli, cliExists: { true }
        ) { _, _ in throw ProcessFailure.failed(status: 1, output: ["no server"]) }
        service.projects = ["/x"]
        await service.refresh()
        #expect(service.problem?.contains("isn't answering") == true)
    }
}
