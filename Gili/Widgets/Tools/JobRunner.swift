import AppKit

/// Reports a job's progress, from any thread. Values go from 0 to 1; nil means unknown.
nonisolated struct JobProgress: Sendable {
    let report: @Sendable (Double?) -> Void

    func callAsFunction(_ value: Double?) { report(value) }
}

/// A failure with a message written for the page.
nonisolated struct JobError: Error, LocalizedError, Equatable, Sendable {
    var message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// What a finished job made: its files, and an optional line for the pop, like a size change.
struct JobOutput: Equatable {
    var files: [URL]
    var detail: String?

    init(_ files: [URL] = [], detail: String? = nil) {
        self.files = files
        self.detail = detail
    }
}

/// One job in the Tools tab: waiting its turn, running, finished or failed.
@Observable
final class Job: Identifiable {
    enum State: Equatable {
        /// In a queue that is full. It starts when a job ahead of it ends.
        case waiting
        case running
        case done(JobOutput)
        case failed(String)
        case cancelled
    }

    let id = UUID()
    let title: String
    let symbol: String
    /// A second line while it waits or runs, like the link being downloaded.
    let subtitle: String?
    /// The peek task, from when the job starts.
    fileprivate(set) var task: RunningTask?
    var state: State
    fileprivate var work: Task<Void, Never>?
    fileprivate var dropFromQueue: () -> Void = {}

    fileprivate init(title: String, symbol: String, subtitle: String?, state: State) {
        self.title = title
        self.symbol = symbol
        self.subtitle = subtitle
        self.state = state
    }

    var progress: Double? { task?.progress }
    var isActive: Bool { state == .running || state == .waiting }

    /// Stops a running job, or takes a waiting one out of its queue.
    func cancel() {
        if state == .waiting {
            state = .cancelled
            dropFromQueue()
        } else {
            work?.cancel()
        }
    }
}

/// A line of jobs that run a few at a time, like downloads.
struct JobQueue: Equatable {
    var name: String
    /// How many run at once.
    var limit: Int

    static let downloads = JobQueue(name: "downloads", limit: 2)
}

/// Runs the Tools tab's long jobs. A running job shows its progress in peek, through
/// `Island`, and pops when it finishes or fails. Failures become a readable message,
/// never a crash. Jobs in a `JobQueue` wait their turn.
@Observable
final class JobRunner {
    /// The latest jobs, newest first.
    private(set) var jobs: [Job] = []
    static let historyLimit = 8

    private let island: Island
    /// Waiting jobs by queue name, oldest first, with what starts them.
    private var waiting: [String: [(job: Job, start: () -> Void)]] = [:]
    private var queueOf: [Job.ID: JobQueue] = [:]

    init(island: Island) {
        self.island = island
    }

    /// Starts a job, or queues it when its queue is full. `work` reports progress and
    /// returns what it made.
    @discardableResult
    func run(
        _ title: String,
        symbol: String,
        subtitle: String? = nil,
        queue: JobQueue? = nil,
        work: @escaping @MainActor (JobProgress) async throws -> JobOutput
    ) -> Job {
        // "Convert 3 images" and "Convert 5 images" count as one action.
        Usage.record("tools", title.replacingOccurrences(of: #"\d+ "#, with: "", options: .regularExpression))
        let full = queue.map { running(in: $0) >= $0.limit } ?? false
        let job = Job(title: title, symbol: symbol, subtitle: subtitle, state: full ? .waiting : .running)
        jobs.insert(job, at: 0)
        trimHistory()
        if let queue { queueOf[job.id] = queue }
        let start: () -> Void = { [weak self] in self?.start(job, work: work) }
        if full, let queue {
            waiting[queue.name, default: []].append((job, start))
            job.dropFromQueue = { [weak self] in
                self?.waiting[queue.name]?.removeAll { $0.job === job }
            }
        } else {
            start()
        }
        return job
    }

    private func start(_ job: Job, work: @escaping @MainActor (JobProgress) async throws -> JobOutput) {
        let task = island.startTask(title: job.title, symbol: job.symbol)
        job.task = task
        job.state = .running
        let progress = JobProgress { value in
            Task { @MainActor in
                if job.state == .running { task.progress = value.map { min(max($0, 0), 1) } }
            }
        }
        job.work = Task { [weak self] in
            let state: Job.State
            do {
                let outputs = try await work(progress)
                state = Task.isCancelled ? .cancelled : .done(outputs)
            } catch {
                state = Task.isCancelled ? .cancelled : .failed(Self.message(for: error))
            }
            self?.finish(job, state)
        }
    }

    private func running(in queue: JobQueue) -> Int {
        jobs.filter { $0.state == .running && queueOf[$0.id] == queue }.count
    }

    /// Keeps the newest jobs. Waiting and running jobs always stay.
    private func trimHistory() {
        while jobs.count > Self.historyLimit, let index = jobs.lastIndex(where: { !$0.isActive }) {
            queueOf[jobs[index].id] = nil
            jobs.remove(at: index)
        }
    }

    /// Starts the oldest waiting job in `queue` while it has room.
    private func startNext(in queue: JobQueue) {
        while running(in: queue) < queue.limit, var line = waiting[queue.name], !line.isEmpty {
            let next = line.removeFirst()
            waiting[queue.name] = line
            next.start()
        }
    }

    func clearFinished() {
        for job in jobs where !job.isActive { queueOf[job.id] = nil }
        jobs.removeAll { !$0.isActive }
    }

    func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func reveal(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// A 5-second job that does nothing, to check progress in peek and the pop.
    func runTestJob() {
        run("Test job", symbol: "hourglass") { progress in
            for step in 1...20 {
                try await Task.sleep(for: .milliseconds(250))
                progress(Double(step) / 20)
            }
            return JobOutput()
        }
    }

    private func finish(_ job: Job, _ state: Job.State) {
        job.state = state
        if let task = job.task { island.endTask(task) }
        if let queue = queueOf[job.id] { startNext(in: queue) }
        switch state {
        case .done(let output):
            let files = output.files
            let action = files.isEmpty ? nil : PopAction(title: "Show") { [weak self] in self?.reveal(files) }
            island.pop(Pop(
                source: "tools",
                symbol: "checkmark.circle.fill",
                title: "\(job.title) done",
                detail: output.detail ?? files.first?.lastPathComponent,
                action: action
            ))
        case .failed(let message):
            island.pop(Pop(source: "tools", symbol: "exclamationmark.triangle.fill", title: "\(job.title) failed", detail: message))
        case .waiting, .running, .cancelled:
            break
        }
    }

    static func message(for error: any Error) -> String {
        if let failure = error as? ProcessFailure { return failure.message }
        if let error = error as? LocalizedError, let text = error.errorDescription { return text }
        return error.localizedDescription
    }
}
