import Foundation
import StellwerkCore

/// One `claude agents --json` call per tick for all live sessions; the interval follows the statuses the probe
/// could still change. Calls never overlap because the loop awaits each one.
@MainActor
final class ActivityProbeService {
    struct Target {
        /// The session token; the session re-keys results to its current launch.
        let token: String
        let pid: Int32?
        let status: SessionStatus
        /// The session pauses once its turn is over, so the probe looks at the active interval.
        let pausePending: Bool
        let executable: String
        let environment: [String: String]
    }

    typealias Sleep = @Sendable (Duration) async -> Void

    static let taskSleep: Sleep = { interval in try? await Task.sleep(for: interval) }

    /// How soon to look again while no live session needs a probe; no command runs then.
    static let idleRecheck: Duration = .seconds(1)

    private let runner: CommandRunning
    private let sleep: Sleep
    private let targets: @MainActor () -> [Target]
    private let deliver: @MainActor ([RoutedMessage]) -> Void
    private var task: Task<Void, Never>?

    /// `targets` lists the live sessions only.
    init(
        runner: CommandRunning,
        sleep: @escaping Sleep = ActivityProbeService.taskSleep,
        targets: @escaping @MainActor () -> [Target],
        deliver: @escaping @MainActor ([RoutedMessage]) -> Void
    ) {
        self.runner = runner
        self.sleep = sleep
        self.targets = targets
        self.deliver = deliver
    }

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let interval = self?.nextInterval() else { return }
                guard let sleep = self?.sleep else { return }
                await sleep(interval)
                guard !Task.isCancelled, let self else { return }
                await self.tick()
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    private func nextInterval() -> Duration {
        Self.interval(for: targets()) ?? Self.idleRecheck
    }

    private static func interval(for targets: [Target]) -> Duration? {
        ActivitySchedule.interval(for: targets.map(\.status), pausePending: targets.contains(where: \.pausePending))
    }

    private func tick() async {
        let current = targets()
        guard Self.interval(for: current) != nil, let any = current.first else { return }
        let statuses = await AgentActivity.probeAllAsync(
            claudePath: any.executable, environment: any.environment, runner: runner
        )
        guard !Task.isCancelled, let statuses else { return }
        let sessions = targets().map { (token: $0.token, pid: $0.pid) }
        deliver(ActivityDispatch.messages(statuses: statuses, sessions: sessions))
    }
}
