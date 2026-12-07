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

/// Hands out the queued folders in order; an empty queue is a cancelled panel. With `holds` set a panel stays
/// open until `release()`.
@MainActor
final class QueuedFolderPicker: FolderPicking {
    var queue: [URL] = []
    var holds = false
    private(set) var purposes: [FolderPickPurpose] = []
    private var held: [CheckedContinuation<Void, Never>] = []

    var requests: Int { purposes.count }

    func pickFolder(for purpose: FolderPickPurpose) async -> URL? {
        purposes.append(purpose)
        if holds {
            await withCheckedContinuation { held.append($0) }
        }
        return queue.isEmpty ? nil : queue.removeFirst()
    }

    func release() {
        let waiting = held
        held = []
        for continuation in waiting { continuation.resume() }
    }
}

/// Folder listings answered by the test, so a test decides when and in which order they arrive. `parent` and
/// `exists` use the real file system.
final class ControlledLister: FolderListing {
    private struct State {
        var pending: [(folder: String, continuation: CheckedContinuation<[FolderEntry], Error>)] = []
    }

    private let state = Mutex(State())
    private let real = FolderLister()

    /// Folders of the listings still waiting, in request order.
    var pendingFolders: [String] { state.withLock { $0.pending.map(\.folder) } }

    func listFolder(_ folder: URL, home: URL) async throws -> [FolderEntry] {
        try await withCheckedThrowingContinuation { continuation in
            state.withLock { $0.pending.append((ProjectPath.standardize(folder.path), continuation)) }
        }
    }

    func parent(of folder: URL) -> URL? {
        real.parent(of: folder)
    }

    func exists(_ folder: URL) -> Bool {
        real.exists(folder)
    }

    /// Answers the oldest pending listing of `folder`.
    func answer(_ folder: String, with entries: [FolderEntry]) {
        let continuation = state.withLock { state in
            state.pending.firstIndex { $0.folder == folder }.map { state.pending.remove(at: $0).continuation }
        }
        continuation?.resume(returning: entries)
    }

    func answerAll() {
        let pending = state.withLock { state in
            defer { state.pending = [] }
            return state.pending.map(\.continuation)
        }
        for continuation in pending { continuation.resume(returning: []) }
    }
}

/// Folder scans answered by the test: each scan waits until `answer` resolves it, so tests decide the order in
/// which results arrive. With `immediate` set every scan returns that result at once.
final class ControlledScanner: FolderScanning {
    private struct State {
        var immediate: FolderScanResult?
        var pending: [(mainFolder: String, continuation: CheckedContinuation<FolderScanResult, Never>)] = []
        var requests: [String] = []
    }

    private let state = Mutex(State())

    /// Main folders of all scans asked for, in order.
    var requests: [String] { state.withLock { $0.requests } }

    var pendingCount: Int { state.withLock { $0.pending.count } }

    func setImmediate(_ result: FolderScanResult?) {
        state.withLock { $0.immediate = result }
    }

    func scanFolders(mainFolder: URL, home: URL) async -> FolderScanResult {
        await withCheckedContinuation { continuation in
            let immediate = state.withLock { state -> FolderScanResult? in
                state.requests.append(mainFolder.path)
                if let immediate = state.immediate { return immediate }
                state.pending.append((mainFolder.path, continuation))
                return nil
            }
            if let immediate { continuation.resume(returning: immediate) }
        }
    }

    /// Resolves the pending scan at `index` (in request order) with `result`.
    func answer(_ index: Int, with result: FolderScanResult) {
        let continuation = state.withLock { $0.pending.remove(at: index).continuation }
        continuation.resume(returning: result)
    }

    func answerAll(with result: FolderScanResult) {
        let pending = state.withLock { state in
            defer { state.pending = [] }
            return state.pending.map(\.continuation)
        }
        for continuation in pending { continuation.resume(returning: result) }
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
