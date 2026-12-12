import Foundation

/// Why a tool run failed.
nonisolated enum ProcessFailure: Error, Equatable, Sendable {
    /// The tool couldn't start, for example because the file isn't executable.
    case couldNotStart(String)
    /// The tool exited with a non-zero status. `output` is its last few lines.
    case failed(status: Int32, output: [String])
    case cancelled

    /// A short message for the page.
    var message: String {
        switch self {
        case .couldNotStart(let reason): "Couldn't start: \(reason)"
        case .failed(let status, let output):
            output.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? "Exited with status \(status)"
        case .cancelled: "Cancelled"
        }
    }
}

/// Runs an outside tool and streams its output line by line.
/// Standard output and standard error are merged, since tools like ffmpeg log to stderr.
nonisolated enum ProcessRunner {
    /// How many trailing lines a failure keeps.
    static let tailLength = 8

    /// Runs `executable` and calls `onLine` for each line of output. Lines end at
    /// `\n` or `\r`, so progress lines that redraw in place arrive one by one.
    /// Cancelling the calling task stops the tool and any children it started.
    static func run(
        _ executable: URL,
        arguments: [String],
        onLine: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws(ProcessFailure) {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        let box = ProcessBox(process)
        let (exits, exitContinuation) = AsyncStream.makeStream(of: Int32.self)
        process.terminationHandler = { finished in
            exitContinuation.yield(finished.terminationStatus)
            exitContinuation.finish()
        }

        do {
            try process.run()
        } catch {
            throw .couldNotStart(error.localizedDescription)
        }

        let status: Int32 = await withTaskCancellationHandler {
            var tail: [String] = []
            do {
                for try await line in pipe.fileHandleForReading.bytes.lines {
                    onLine(line)
                    tail.append(line)
                    if tail.count > tailLength { tail.removeFirst() }
                }
            } catch {}
            box.tail = tail
            var status: Int32 = -1
            for await code in exits { status = code }
            return status
        } onCancel: {
            box.terminate()
        }

        if Task.isCancelled { throw .cancelled }
        if status != 0 { throw .failed(status: status, output: box.tail) }
    }
}

/// Lets the cancel handler reach the running process.
private nonisolated final class ProcessBox: @unchecked Sendable {
    private let process: Process
    var tail: [String] = []

    init(_ process: Process) { self.process = process }

    /// On macOS, `Process` starts the tool as the leader of its own process group, and
    /// `terminate()` sends SIGTERM to that whole group. So children the tool started,
    /// like yt-dlp's ffmpeg, stop too, even when the tool doesn't pass the signal on.
    /// Don't swap this for `kill(pid, SIGTERM)`: an orphaned child would keep the
    /// output pipe open and the job would hang until the child exits.
    func terminate() {
        if process.isRunning { process.terminate() }
    }
}
