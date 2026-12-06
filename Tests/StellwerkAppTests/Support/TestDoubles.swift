import Foundation
import Synchronization
@testable import Stellwerk
import StellwerkCore

final class MemoryWorkspaceStore: WorkspaceStore {
    private let state: Mutex<(stored: WorkspaceState, saves: Int)>

    init(_ initial: WorkspaceState = WorkspaceState()) {
        state = Mutex((initial, 0))
    }

    var isReadOnly: Bool { false }

    var stored: WorkspaceState { state.withLock { $0.stored } }

    var saveCount: Int { state.withLock { $0.saves } }

    func load() -> WorkspaceState {
        stored
    }

    func save(_ newState: WorkspaceState) throws {
        state.withLock {
            $0.stored = newState
            $0.saves += 1
        }
    }
}

/// Hands out the queued folders in order; an empty queue is a cancelled panel.
@MainActor
final class QueuedFolderPicker: FolderPicking {
    var queue: [URL] = []
    private(set) var requests = 0

    func pickFolder() async -> URL? {
        requests += 1
        return queue.isEmpty ? nil : queue.removeFirst()
    }
}

@MainActor
final class TestClock {
    var now = Date(timeIntervalSince1970: 1_800_000_000)

    func advance(by seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }
}

/// The probe's sleep: each call waits until the test fires it once. `requests` lists the asked intervals, so a
/// new entry after a fire means the tick in between has finished.
final class ManualSleeper: Sendable {
    private struct State {
        var waiter: CheckedContinuation<Void, Never>?
        var pendingFires = 0
        var requests: [Duration] = []
        var cancelled = false
    }

    private let state = Mutex(State())

    var requests: [Duration] { state.withLock { $0.requests } }

    var sleep: ActivityProbeService.Sleep {
        { [self] interval in await wait(interval) }
    }

    func fire() {
        let waiter = state.withLock { state -> CheckedContinuation<Void, Never>? in
            guard let waiter = state.waiter else {
                state.pendingFires += 1
                return nil
            }
            state.waiter = nil
            return waiter
        }
        waiter?.resume()
    }

    private func wait(_ interval: Duration) async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let resumeNow = state.withLock { state -> Bool in
                    state.requests.append(interval)
                    if state.cancelled { return true }
                    if state.pendingFires > 0 {
                        state.pendingFires -= 1
                        return true
                    }
                    state.waiter = continuation
                    return false
                }
                if resumeNow { continuation.resume() }
            }
        } onCancel: {
            let waiter = state.withLock { state -> CheckedContinuation<Void, Never>? in
                state.cancelled = true
                defer { state.waiter = nil }
                return state.waiter
            }
            waiter?.resume()
        }
    }
}

struct WaitTimeout: Error, CustomStringConvertible {
    let description: String
}

/// Polls `condition` on the main actor until it holds or `timeout` passes.
@MainActor
func waitUntil(
    _ what: String,
    timeout: Duration = .seconds(15),
    _ condition: () -> Bool
) async throws {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        guard ContinuousClock.now < deadline else {
            throw WaitTimeout(description: "timed out waiting for \(what)")
        }
        try await Task.sleep(for: .milliseconds(20))
    }
}
