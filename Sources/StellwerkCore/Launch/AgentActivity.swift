import Foundation

/// One entry of `claude agents --json`.
public struct AgentEntry: Equatable, Sendable {
    public let pid: Int32
    public let sessionID: String?
    /// Nil for status strings other than `busy`, `waiting` and `idle`.
    public let status: AgentStatus?
}

/// Activity probe: `claude agents --json` reports interrupts that fire no hook (Esc during a tool, "No" on a
/// permission dialog).
public enum AgentActivity {
    public static let timeout: Duration = .seconds(5)

    /// Nil when the output is not a JSON array; entries without a numeric `pid` are skipped.
    public static func parse(_ data: Data) -> [AgentEntry]? {
        guard let array = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return nil }
        return array.compactMap { element in
            guard let object = element as? [String: Any],
                  let pid = (object["pid"] as? NSNumber)?.int32Value
            else { return nil }
            return AgentEntry(
                pid: pid,
                sessionID: object["sessionId"] as? String,
                status: (object["status"] as? String).flatMap(status(named:))
            )
        }
    }

    public static func status(forPID pid: Int32, in data: Data) -> AgentStatus? {
        parse(data)?.first { $0.pid == pid }?.status
    }

    /// One parse for every session: known statuses by pid, the first entry of a pid wins. Nil when the output
    /// is not a JSON array.
    public static func statuses(in data: Data) -> [Int32: AgentStatus]? {
        guard let entries = parse(data) else { return nil }
        var result: [Int32: AgentStatus] = [:]
        for entry in entries where result[entry.pid] == nil {
            if let status = entry.status { result[entry.pid] = status }
        }
        return result
    }

    /// Runs `<claude> agents --json` once for all sessions. Nil on any failure.
    public static func probeAll(
        claudePath: String,
        environment: [String: String],
        runner: CommandRunning = SpawnCommandRunner(),
        timeout: Duration = AgentActivity.timeout
    ) -> [Int32: AgentStatus]? {
        guard let output = run(claudePath: claudePath, environment: environment, runner: runner, timeout: timeout)
        else { return nil }
        return statuses(in: output)
    }

    /// `probeAll` off the caller's thread.
    public static func probeAllAsync(
        claudePath: String,
        environment: [String: String],
        runner: CommandRunning = SpawnCommandRunner(),
        timeout: Duration = AgentActivity.timeout
    ) async -> [Int32: AgentStatus]? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: probeAll(
                    claudePath: claudePath, environment: environment, runner: runner, timeout: timeout
                ))
            }
        }
    }

    private static func run(
        claudePath: String, environment: [String: String], runner: CommandRunning, timeout: Duration
    ) -> Data? {
        guard let result = runner.run(
            executable: claudePath, arguments: ["agents", "--json"], environment: environment, timeout: timeout
        ), result.exitStatus == 0 else { return nil }
        return result.stdout
    }

    static func status(named name: String) -> AgentStatus? {
        switch name {
        case "busy": .busy
        case "waiting": .waiting
        case "idle": .idle
        default: nil
        }
    }
}
