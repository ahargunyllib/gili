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

/// One job in the Tools tab: running, finished or failed.
@Observable
final class Job: Identifiable {
    enum State: Equatable {
        case running
        case done(JobOutput)
        case failed(String)
        case cancelled
    }

    let id = UUID()
    let title: String
    let symbol: String
    let task: RunningTask
    var state: State = .running
    fileprivate var work: Task<Void, Never>?

    init(title: String, symbol: String, task: RunningTask) {
        self.title = title
        self.symbol = symbol
        self.task = task
    }

    var progress: Double? { task.progress }

    func cancel() { work?.cancel() }
}

/// Runs the Tools tab's long jobs. A running job shows its progress in peek, through
/// `Island`, and pops when it finishes or fails. Failures become a readable message,
/// never a crash.
@Observable
final class JobRunner {
    /// The latest jobs, newest first.
    private(set) var jobs: [Job] = []
    static let historyLimit = 8

    private let island: Island

    init(island: Island) {
        self.island = island
    }

    /// Starts a job. `work` reports progress and returns what it made.
    @discardableResult
    func run(
        _ title: String,
        symbol: String,
        work: @escaping @MainActor (JobProgress) async throws -> JobOutput
    ) -> Job {
        // "Convert 3 images" and "Convert 5 images" count as one action.
        Usage.record("tools", title.replacingOccurrences(of: #"\d+ "#, with: "", options: .regularExpression))
        let task = island.startTask(title: title, symbol: symbol)
        let job = Job(title: title, symbol: symbol, task: task)
        jobs.insert(job, at: 0)
        if jobs.count > Self.historyLimit {
            jobs.removeLast(jobs.count - Self.historyLimit)
        }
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
        return job
    }

    func clearFinished() {
        jobs.removeAll { $0.state != .running }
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
        island.endTask(job.task)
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
        case .running, .cancelled:
            break
        }
    }

    static func message(for error: any Error) -> String {
        if let failure = error as? ProcessFailure { return failure.message }
        if let error = error as? LocalizedError, let text = error.errorDescription { return text }
        return error.localizedDescription
    }
}
