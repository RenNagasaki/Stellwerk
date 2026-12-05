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

    /// Runs `<claude> agents --json` with the launch environment. Nil on any failure.
    public static func probe(
        pid: Int32,
        claudePath: String,
        environment: [String: String],
        runner: CommandRunning = SpawnCommandRunner(),
        timeout: Duration = AgentActivity.timeout
    ) -> AgentStatus? {
        guard let result = runner.run(
            executable: claudePath, arguments: ["agents", "--json"], environment: environment, timeout: timeout
        ), result.exitStatus == 0 else { return nil }
        return status(forPID: pid, in: result.stdout)
    }

    /// `probe` off the caller's thread.
    public static func probeAsync(
        pid: Int32,
        claudePath: String,
        environment: [String: String],
        runner: CommandRunning = SpawnCommandRunner(),
        timeout: Duration = AgentActivity.timeout
    ) async -> AgentStatus? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: probe(
                    pid: pid, claudePath: claudePath, environment: environment, runner: runner, timeout: timeout
                ))
            }
        }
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
