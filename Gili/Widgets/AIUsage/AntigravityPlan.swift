import Foundation

/// Antigravity: its quotas live in the app's local language server, so the card reads only
/// while Antigravity runs. It asks the server on this Mac, with the token the app started
/// it with, and nothing leaves the Mac. The server's API is undocumented.
nonisolated struct AntigravityPlan: SignInPlanProvider {
    let id = "antigravity"
    let title = "Antigravity"
    let signIn = SignIn.app(bundleID: "com.google.antigravity")

    func isSetUp() -> Bool {
        FileManager.default.fileExists(atPath: URL.applicationSupportDirectory.appending(path: "Antigravity").path)
    }

    /// The language server's process id and the token from its arguments.
    struct Server: Equatable {
        var pid: Int32
        var token: String
    }

    /// Finds `--csrf_token <value>` in a `ps` line of Antigravity's language server.
    static func server(fromProcessList text: String) -> Server? {
        for line in text.split(separator: "\n") where line.contains("language_server") && line.contains("antigravity") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard let pid = parts.first.flatMap({ Int32($0) }),
                  let index = parts.firstIndex(of: "--csrf_token"), index + 1 < parts.count else { continue }
            return Server(pid: pid, token: String(parts[index + 1]))
        }
        return nil
    }

    /// The TCP ports a process listens on, from `lsof` output.
    static func ports(fromLsof text: String) -> [Int] {
        text.split(separator: "\n").compactMap { line in
            guard line.contains("(LISTEN)"), let colon = line.lastIndex(of: ":") else { return nil }
            return Int(line[line.index(after: colon)...].prefix { $0.isNumber })
        }
    }

    func fetch() async throws(PlanFailure) -> PlanUsage {
        let processes = await Self.output("/bin/ps", ["-axo", "pid=,command="])
        guard let server = Self.server(fromProcessList: processes) else {
            throw .offline("Open Antigravity to read its limits.")
        }
        let lsof = await Self.output("/usr/sbin/lsof", ["-nP", "-a", "-iTCP", "-sTCP:LISTEN", "-p", "\(server.pid)"])
        let session = URLSession(configuration: .ephemeral, delegate: LocalhostTrust(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        for port in Self.ports(fromLsof: lsof) {
            var request = URLRequest(url: URL(string: "https://127.0.0.1:\(port)/exa.language_server_pb.LanguageServerService/GetUserStatus")!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
            request.setValue(server.token, forHTTPHeaderField: "X-Codeium-Csrf-Token")
            request.httpBody = Data(#"{"metadata":{"ideName":"antigravity","extensionName":"antigravity","locale":"en"}}"#.utf8)
            request.timeoutInterval = 5
            guard let data = try? await PlanHTTP.get(request, session: session, signedOut: "Sign in to Antigravity."),
                  let usage = try? Self.parse(data) else { continue }
            return usage
        }
        throw .failed("Antigravity didn't answer.")
    }

    /// Reads `userStatus.planStatus.planInfo.planName` and each model's `quotaInfo`
    /// (`remainingFraction`, `resetTime`) from `cascadeModelConfigData.clientModelConfigs`.
    static func parse(_ data: Data, now: Date = .now) throws(PlanFailure) -> PlanUsage {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = object["userStatus"] as? [String: Any] else { throw .failed("Antigravity format changed") }
        let plan = ((status["planStatus"] as? [String: Any])?["planInfo"] as? [String: Any])?["planName"] as? String
        let models = ((status["cascadeModelConfigData"] as? [String: Any])?["clientModelConfigs"] as? [[String: Any]]) ?? []
        let iso = ISO8601DateFormatter()
        let limits = models.compactMap { model -> PlanLimit? in
            guard let label = model["label"] as? String,
                  let quota = model["quotaInfo"] as? [String: Any] else { return nil }
            let remaining = PlanHTTP.number(quota["remainingFraction"]) ?? 0
            return PlanLimit(
                id: LimitID("antigravity", label),
                title: label,
                percent: min(max((1 - remaining) * 100, 0), 100),
                resetsAt: (quota["resetTime"] as? String).flatMap(iso.date(from:))
            )
        }
        return PlanUsage(plan: plan, limits: limits, fetchedAt: now)
    }
}

extension AntigravityPlan {
    /// A tool's whole output. A failing run gives what it printed before it failed.
    static func output(_ path: String, _ arguments: [String]) async -> String {
        let buffer = LineBuffer()
        try? await ProcessRunner.run(URL(filePath: path), arguments: arguments) { buffer.append($0) }
        return buffer.text
    }
}

private nonisolated final class LineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func append(_ line: String) {
        lock.withLock { lines.append(line) }
    }

    var text: String {
        lock.withLock { lines.joined(separator: "\n") }
    }
}

/// Trusts the self-signed certificate of a server on this Mac, and nothing else.
private final class LocalhostTrust: NSObject, URLSessionDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.protectionSpace.host == "127.0.0.1",
              let trust = challenge.protectionSpace.serverTrust else { return (.performDefaultHandling, nil) }
        return (.useCredential, URLCredential(trust: trust))
    }
}
