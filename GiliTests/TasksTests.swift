import Foundation
import Testing
@testable import Gili

@MainActor
struct TasksTests {
    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "gili-tasks-\(UUID().uuidString)")
    }

    private func add(_ titles: [String], to service: TasksService) {
        for title in titles {
            service.draft = title
            service.addDraft()
        }
    }

    @Test func enterAddsATaskAndEmptiesTheField() {
        let service = TasksService(directory: folder())
        add(["Buy milk", "   "], to: service)
        #expect(service.items.map(\.title) == ["Buy milk"])
        #expect(service.draft.isEmpty)
    }

    @Test func doneTasksSinkBelowOpenOnes() {
        let service = TasksService(directory: folder())
        add(["a", "b", "c"], to: service)
        service.toggle(service.items[0])
        #expect(service.ordered.map(\.title) == ["b", "c", "a"])
        service.toggle(service.items[0])
        #expect(service.ordered.map(\.title) == ["a", "b", "c"])
    }

    @Test func countsTodaysTasks() {
        let service = TasksService(directory: folder())
        add(["a", "b", "c", "d", "e"], to: service)
        service.toggle(service.items[0])
        service.toggle(service.items[1])
        #expect(service.todayCount.done == 2)
        #expect(service.todayCount.total == 5)
    }

    @Test func aTaskDoneYesterdayIsNotToday() {
        var clock = Date(timeIntervalSince1970: 1_797_044_400)
        let service = TasksService(directory: folder()) { clock }
        add(["old", "new"], to: service)
        service.toggle(service.items[0])
        clock = clock.addingTimeInterval(2 * 86_400)
        #expect(service.todayCount.done == 0)
        #expect(service.todayCount.total == 1)
    }

    @Test func listSurvivesARestart() {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let service = TasksService(directory: folder)
        add(["a", "b"], to: service)
        service.toggle(service.items[1])
        let again = TasksService(directory: folder)
        #expect(again.items.map(\.title) == ["a", "b"])
        #expect(again.items[1].isDone)
    }

    @Test func removeAndClearDoneCanBeUndone() {
        let service = TasksService(directory: folder())
        add(["a", "b", "c"], to: service)
        service.remove(service.items[1])
        #expect(service.items.map(\.title) == ["a", "c"])
        service.undo.undo()
        #expect(service.items.map(\.title) == ["a", "b", "c"])

        service.toggle(service.items[0])
        service.toggle(service.items[2])
        service.clearDone()
        #expect(service.items.map(\.title) == ["b"])
        // A task ticked and a task added after the clear keep their changes.
        service.toggle(service.items[0])
        add(["d"], to: service)
        service.undo.undo()
        #expect(service.items.map(\.title) == ["a", "b", "c", "d"])
        #expect(service.items.map(\.isDone) == [true, true, true, false])
    }
}
