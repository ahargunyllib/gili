import Foundation

/// Reads T3 Code threads through its CLI, `~/.t3/bin/t3`. Read only: Gili never starts
/// or messages a thread.
///
/// `t3 thread list --json --project <folder>` lists one project's threads. The list has no
/// pending-request count, so `t3 thread show <id> --json` fills it in for running threads.
nonisolated enum T3Threads {
    static var cliURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".t3/bin/t3")
    }

    /// One thread from `t3 thread list --json`.
    struct Thread: Decodable, Equatable, Sendable, Identifiable {
        var threadId: String
        var title: String
        var link: String?
        var status: String
        var updatedAt: String

        var id: String { threadId }
        var isRunning: Bool { status == "running" }

        var updated: Date? {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter.date(from: updatedAt)
        }
    }

    private struct Detail: Decodable {
        struct Inner: Decodable { var pendingRequestCount: Int? }
        var thread: Inner
    }

    static func threads(from data: Data) throws -> [Thread] {
        try JSONDecoder().decode([Thread].self, from: data)
    }

    /// How many requests (approvals or questions) the thread is waiting on.
    static func pendingRequests(from data: Data) throws -> Int {
        try JSONDecoder().decode(Detail.self, from: data).thread.pendingRequestCount ?? 0
    }

    /// Threads that were running before and aren't now.
    static func finished(before: [Thread], now: [Thread]) -> [Thread] {
        let running = Set(before.filter(\.isRunning).map(\.threadId))
        return now.filter { running.contains($0.threadId) && !$0.isRunning }
    }

    static func listArguments(project: String) -> [String] {
        ["thread", "list", "--json", "--project", project]
    }

    static func showArguments(thread: String) -> [String] {
        ["thread", "show", thread, "--json", "--messages", "0"]
    }
}
