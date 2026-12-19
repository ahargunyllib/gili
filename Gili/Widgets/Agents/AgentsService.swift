import AppKit
import Synchronization

/// Polls T3 Code's threads in the chosen project folders. A thread that waits on me shows
/// in peek, and a running thread that finishes pops once.
@Observable
final class AgentsService {
    /// A thread on the page.
    struct Row: Identifiable, Equatable {
        var thread: T3Threads.Thread
        /// The project folder's name, like "gili".
        var project: String
        /// True when the thread waits on an approval or an answer.
        var needsYou: Bool

        var id: String { thread.id }
    }

    /// Runs the CLI with arguments and returns its JSON output. Swapped out in tests.
    typealias Runner = @Sendable (URL, [String]) async throws -> Data

    static let interval: Duration = .seconds(15)
    /// The most rows the page shows.
    static let rowLimit = 20

    private(set) var rows: [Row] = []
    /// Why there is nothing to show, or nil when the source works.
    private(set) var problem: String?
    private(set) var lastUpdated: Date?

    /// The T3 project folders to watch.
    var projects: [String] {
        didSet { storage.set(projects, for: "projects") }
    }

    var waiting: Row? { rows.first(where: \.needsYou) }

    private let storage: WidgetStorage
    private let island: Island
    private let cli: URL
    private let run: Runner
    private let cliExists: () -> Bool
    /// Every thread from the last poll. Nil before the first one, so threads that were
    /// already done when Gili started don't pop.
    private var previous: [T3Threads.Thread]?
    private var poller: Task<Void, Never>?

    init(
        storage: WidgetStorage,
        island: Island,
        cli: URL = T3Threads.cliURL,
        cliExists: (() -> Bool)? = nil,
        run: @escaping Runner = AgentsService.runCLI
    ) {
        self.storage = storage
        self.island = island
        self.cli = cli
        self.run = run
        self.cliExists = cliExists ?? { FileManager.default.isExecutableFile(atPath: cli.path) }
        projects = storage.defaults.stringArray(forKey: storage.key("projects")) ?? []
    }

    func start() {
        guard poller == nil else { return }
        poller = Task { [weak self] in
            while !Task.isCancelled, let self {
                await Presence.shared.whenHere()
                await self.refresh()
                await Presence.shared.sleep(for: Self.interval)
            }
        }
    }

    func stop() {
        poller?.cancel()
        poller = nil
        previous = nil
    }

    func refresh() async {
        guard cliExists() else {
            fail("T3 Code's CLI isn't at ~/.t3/bin/t3. Open T3 Code once to install it.")
            return
        }
        guard !projects.isEmpty else {
            fail(nil)
            return
        }
        var all: [Row] = []
        var failures = 0
        for project in projects {
            do {
                let threads = try T3Threads.threads(from: await run(cli, T3Threads.listArguments(project: project)))
                for thread in threads {
                    var needsYou = false
                    if thread.isRunning, let data = try? await run(cli, T3Threads.showArguments(thread: thread.threadId)) {
                        needsYou = ((try? T3Threads.pendingRequests(from: data)) ?? 0) > 0
                    }
                    all.append(Row(thread: thread, project: URL(filePath: project).lastPathComponent, needsYou: needsYou))
                }
            } catch {
                failures += 1
            }
        }
        if all.isEmpty && failures > 0 {
            fail("T3 Code isn't answering. Open it, then wait a moment.")
            return
        }
        let threads = all.map(\.thread)
        if let previous {
            for thread in T3Threads.finished(before: previous, now: threads) { popFinished(thread) }
        }
        previous = threads
        problem = nil
        rows = Self.visible(all, now: .now)
        lastUpdated = .now
    }

    /// Threads that wait on me, then running ones, then the rest of today's, newest first.
    static func visible(_ rows: [Row], now: Date, calendar: Calendar = .current) -> [Row] {
        let shown = rows.filter { row in
            row.needsYou || row.thread.isRunning || row.thread.updated.map { calendar.isDate($0, inSameDayAs: now) } == true
        }
        let sorted = shown.sorted { a, b in
            if a.needsYou != b.needsYou { return a.needsYou }
            if a.thread.isRunning != b.thread.isRunning { return a.thread.isRunning }
            return (a.thread.updated ?? .distantPast) > (b.thread.updated ?? .distantPast)
        }
        return Array(sorted.prefix(rowLimit))
    }

    func open(_ thread: T3Threads.Thread) {
        Usage.record("agents", "Open thread")
        guard let link = thread.link, let url = URL(string: link) else { return }
        NSWorkspace.shared.open(url)
    }

    private func popFinished(_ thread: T3Threads.Thread) {
        let done = thread.status == "completed"
        island.pop(Pop(
            source: "agents",
            symbol: done ? "checkmark.circle" : "stop.circle",
            title: done ? "Agent done" : "Agent stopped",
            detail: thread.title,
            duration: .seconds(6),
            action: thread.link == nil ? nil : PopAction(title: "Open") { [weak self] in self?.open(thread) }
        ))
    }

    private func fail(_ message: String?) {
        problem = message
        rows = []
        previous = nil
    }

    /// Runs the T3 CLI and returns its JSON. Output and errors share one stream, so any log
    /// line before the JSON is skipped.
    nonisolated static func runCLI(_ cli: URL, _ arguments: [String]) async throws -> Data {
        let lines = Mutex<[String]>([])
        try await ProcessRunner.run(cli, arguments: arguments) { line in
            lines.withLock { $0.append(line) }
        }
        let text = lines.withLock { $0.joined(separator: "\n") }
        guard let start = text.firstIndex(where: { $0 == "[" || $0 == "{" }) else {
            throw ProcessFailure.failed(status: 0, output: ["No JSON from the T3 CLI"])
        }
        return Data(text[start...].utf8)
    }
}

extension AgentsService {
    /// Made-up threads for render mode.
    func loadSample() {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func row(_ id: String, _ title: String, _ status: String, project: String, minutesAgo: Double, needsYou: Bool = false) -> Row {
            let thread = T3Threads.Thread(
                threadId: id,
                title: title,
                status: status,
                updatedAt: formatter.string(from: .now.addingTimeInterval(-minutesAgo * 60))
            )
            return Row(thread: thread, project: project, needsYou: needsYou)
        }
        rows = [
            row("a", "Add a dark map style", "running", project: "atlas", minutesAgo: 1, needsYou: true),
            row("b", "Fix the login redirect", "running", project: "harbour", minutesAgo: 3),
            row("c", "Write the release notes", "completed", project: "atlas", minutesAgo: 25),
        ]
        problem = nil
        lastUpdated = .now
    }
}
