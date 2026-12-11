import Foundation
import Observation
import StellwerkCore
import Synchronization

/// What a session needs from git at its start and at a move: where its folder lives and a baseline.
@MainActor
protocol ChangesPreparing: AnyObject {
    func locate(folder: URL, environment: [String: String]) async -> GitLocateResult
    /// Nil when the snapshot fails; the baseline carries `takenAt`.
    func snapshot(location: GitLocation, environment: [String: String], takenAt: Date) async -> ChangesBaseline?
}

enum ChangesBase: Hashable, CaseIterable {
    case sessionStart
    case lastCommit
}

/// Why a base shows no totals.
enum ChangesProblem: Error, Equatable {
    case noSnapshot
    case snapshotTooLarge
    case baselineMissing
    case filtersInInfoAttributes
    case gitDidNotFinish
    case gitFailed(String)

    init(_ error: ChangesError) {
        switch error {
        case .filtersInInfoAttributes: self = .filtersInInfoAttributes
        case .baselineMissing: self = .baselineMissing
        case .gitDidNotFinish: self = .gitDidNotFinish
        case let .gitFailed(message): self = .gitFailed(message)
        }
    }
}

enum ChangesOutcome: Equatable {
    case totals(DiffTotals)
    case problem(ChangesProblem)

    var totals: DiffTotals? {
        if case let .totals(totals) = self { return totals }
        return nil
    }
}

/// The changes sheet of one session: the base it compares with and the selected file.
struct ChangesSheetState: Equatable {
    let token: String
    var base: ChangesBase
    /// Path of the selected file; the first file when nil or gone.
    var selectedPath: String?
    var fileDiff: FileDiff?
    var fileProblem: ChangesProblem?
}

/// Snapshot folders being written now; pruning keeps them.
final class SnapshotsInProgress: Sendable {
    private let ids = Mutex<[String: Int]>([:])

    var current: Set<String> { ids.withLock { Set($0.keys) } }

    func begin(_ id: String) {
        ids.withLock { $0[id, default: 0] += 1 }
    }

    func end(_ id: String) {
        ids.withLock { ids in
            let count = (ids[id] ?? 1) - 1
            ids[id] = count > 0 ? count : nil
        }
    }
}

/// Changes of the sessions' working trees. A trigger refreshes a session's totals 3 s after the last one, only
/// while it is on screen or has the sheet open (others are stale until shown). A session without signals gets no
/// triggers and refreshes whenever it comes on screen. One computation per session and at most two at once; the
/// rest wait in a queue.
@MainActor
@Observable
final class ChangesService: ChangesPreparing {
    typealias Sleep = ActivityProbeService.Sleep

    static let debounce: Duration = .seconds(3)
    static let maxConcurrent = 2
    nonisolated static let defaultSnapshotSizeLimit: Int64 = 1 << 30
    nonisolated static let currentPrefix = "current-"

    /// What a computation of a session's changes needs; nil for a session outside a usable repo.
    struct Target {
        let location: GitLocation
        let baseline: ChangesBaseline?
        /// The snapshot at the start failed; without it and without this flag the baseline is still being taken.
        let baselineFailed: Bool
        let environment: [String: String]
        /// Hooks reach Stellwerk, so writes and turn ends trigger refreshes.
        let hasSignals: Bool
    }

    private enum Need: Hashable {
        /// The header's totals: since the session start, else since the last commit.
        case header
        case totals(ChangesBase)
        case file
    }

    private(set) var outcomes: [String: [ChangesBase: ChangesOutcome]] = [:]
    private(set) var sheet: ChangesSheetState?
    /// Sessions whose computation runs now.
    private(set) var running: Set<String> = []
    /// Sessions waiting for a free computation slot, in order.
    private(set) var queued: [String] = []
    /// Triggered while off screen; refreshed when shown.
    private(set) var stale: Set<String> = []
    /// The sessions on screen at the last visibility change.
    private(set) var onScreen: Set<String> = []

    let snapshotsRoot: URL
    /// A baseline whose snapshot folder is larger stops "Since session start".
    let snapshotSizeLimit: Int64
    @ObservationIgnored let inProgress = SnapshotsInProgress()
    @ObservationIgnored private let runner: ErrorReportingCommandRunning
    @ObservationIgnored private let sleep: Sleep
    @ObservationIgnored private let isVisible: @MainActor (String) -> Bool
    @ObservationIgnored private let target: @MainActor (String) -> Target?
    @ObservationIgnored private var pendingNeeds: [String: Set<Need>] = [:]
    @ObservationIgnored private var debounceTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var resolution: (environment: [String: String], task: Task<GitToolResolution, Never>)?

    init(
        runner: ErrorReportingCommandRunning,
        sleep: @escaping Sleep,
        snapshotsRoot: URL,
        snapshotSizeLimit: Int64 = ChangesService.defaultSnapshotSizeLimit,
        isVisible: @escaping @MainActor (String) -> Bool,
        target: @escaping @MainActor (String) -> Target?
    ) {
        self.runner = runner
        self.sleep = sleep
        self.snapshotsRoot = snapshotsRoot
        self.snapshotSizeLimit = snapshotSizeLimit
        self.isVisible = isVisible
        self.target = target
    }

    // MARK: Git

    /// git is resolved once per login environment.
    func git(environment: [String: String]) async -> GitToolResolution {
        if let resolution, resolution.environment == environment {
            return await resolution.task.value
        }
        let runner = runner
        let task = Task.detached(priority: .userInitiated) {
            GitTool.resolve(loginEnvironment: environment, runner: runner)
        }
        resolution = (environment, task)
        return await task.value
    }

    func locate(folder: URL, environment: [String: String]) async -> GitLocateResult {
        let git = await git(environment: environment)
        return await Task.detached(priority: .userInitiated) {
            GitLocator.locate(folder: folder.path, git: git)
        }.value
    }

    func snapshot(location: GitLocation, environment: [String: String], takenAt: Date) async -> ChangesBaseline? {
        guard case let .ready(tool) = await git(environment: environment) else { return nil }
        let id = UUID().uuidString.lowercased()
        let root = snapshotsRoot.path
        inProgress.begin(id)
        defer { inProgress.end(id) }
        return await Task.detached(priority: .userInitiated) {
            ChangesSnapshotter(git: tool).snapshot(
                location: location, snapshotsRoot: root, id: id, objectsID: id, takenAt: takenAt
            )
        }.value
    }

    // MARK: Refresh

    /// A write tool finished or a turn ended: the session's totals refresh 3 s after the last trigger.
    func trigger(_ token: String) {
        debounceTasks[token]?.cancel()
        let sleep = sleep
        debounceTasks[token] = Task { [weak self] in
            await sleep(Self.debounce)
            guard !Task.isCancelled else { return }
            self?.debounceElapsed(token)
        }
    }

    private func debounceElapsed(_ token: String) {
        debounceTasks[token] = nil
        refreshIfShown(token)
    }

    private func refreshIfShown(_ token: String) {
        guard target(token) != nil else { return }
        guard isVisible(token) || sheet?.token == token else {
            stale.insert(token)
            return
        }
        stale.remove(token)
        enqueue(token, needs: needs(of: token))
    }

    /// The sessions on screen changed: stale ones that are on screen now refresh at once, and so do sessions
    /// without signals that just came on screen.
    func visibilityChanged(onScreen current: Set<String>) {
        let shown = current.subtracting(onScreen)
        onScreen = current
        for token in current.sorted() where isVisible(token) {
            if stale.contains(token) || (shown.contains(token) && target(token)?.hasSignals == false) {
                refreshIfShown(token)
            }
        }
    }

    /// The session closed: its results and pending work are dropped.
    func forget(_ token: String) {
        debounceTasks.removeValue(forKey: token)?.cancel()
        pendingNeeds[token] = nil
        queued.removeAll { $0 == token }
        stale.remove(token)
        outcomes[token] = nil
        if sheet?.token == token {
            sheet = nil
        }
    }

    /// The session's folder or baseline changed: earlier results no longer apply.
    func reset(_ token: String) {
        outcomes[token] = nil
        if sheet?.token == token {
            sheet?.fileDiff = nil
            sheet?.fileProblem = nil
        }
        refreshIfShown(token)
    }

    private func needs(of token: String) -> Set<Need> {
        var needs: Set<Need> = [.header]
        if let sheet, sheet.token == token {
            needs.formUnion([.totals(sheet.base), .file])
        }
        return needs
    }

    /// True while git runs for the session or its computation waits.
    func isUpdating(_ token: String) -> Bool {
        running.contains(token) || queued.contains(token)
    }

    /// Work for the session waits for its running computation to end.
    func hasPendingWork(_ token: String) -> Bool {
        pendingNeeds[token]?.isEmpty == false
    }

    /// The header's totals: since the session start when that works, else since the last commit.
    func headerTotals(_ token: String) -> DiffTotals? {
        let outcomes = outcomes[token] ?? [:]
        return outcomes[.sessionStart]?.totals ?? outcomes[.lastCommit]?.totals
    }

    func outcome(_ token: String, base: ChangesBase) -> ChangesOutcome? {
        outcomes[token]?[base]
    }

    // MARK: Sheet

    func openSheet(_ token: String, base: ChangesBase) {
        sheet = ChangesSheetState(token: token, base: base)
        enqueue(token, needs: needs(of: token))
    }

    func closeSheet() {
        sheet = nil
    }

    func selectBase(_ base: ChangesBase) {
        guard var current = sheet, current.base != base else { return }
        current.base = base
        current.fileDiff = nil
        current.fileProblem = nil
        sheet = current
        enqueue(current.token, needs: [.totals(base), .file])
    }

    func selectFile(_ path: String) {
        guard var current = sheet, current.selectedPath != path else { return }
        current.selectedPath = path
        current.fileDiff = nil
        current.fileProblem = nil
        sheet = current
        enqueue(current.token, needs: [.file])
    }

    /// The file the sheet shows: the selected one while it is in the list, else the first.
    func selectedFile(in totals: DiffTotals?) -> FileChange? {
        guard let files = totals?.files, !files.isEmpty else { return nil }
        return files.first { $0.path == sheet?.selectedPath } ?? files.first
    }

    // MARK: Queue

    private func enqueue(_ token: String, needs: Set<Need>) {
        pendingNeeds[token, default: []].formUnion(needs)
        if !running.contains(token), !queued.contains(token) {
            queued.append(token)
        }
        pump()
    }

    private func pump() {
        while running.count < Self.maxConcurrent, let token = queued.first(where: { !running.contains($0) }) {
            queued.removeAll { $0 == token }
            let needs = pendingNeeds.removeValue(forKey: token) ?? []
            guard !needs.isEmpty, let target = target(token) else { continue }
            running.insert(token)
            Task { [weak self] in
                await self?.compute(token, needs: needs, target: target)
                self?.finished(token)
            }
        }
    }

    private func finished(_ token: String) {
        running.remove(token)
        if let needs = pendingNeeds[token], !needs.isEmpty, !queued.contains(token) {
            queued.append(token)
        }
        pump()
    }

    private func compute(_ token: String, needs: Set<Need>, target: Target) async {
        guard case let .ready(tool) = await git(environment: target.environment) else { return }
        var computed: [ChangesBase: ChangesOutcome] = [:]
        func totals(_ base: ChangesBase) async -> ChangesOutcome {
            if let done = computed[base] { return done }
            let outcome = await Self.totals(
                base, target: target, tool: tool, root: snapshotsRoot, sizeLimit: snapshotSizeLimit, inProgress: inProgress
            )
            computed[base] = outcome
            outcomes[token, default: [:]][base] = outcome
            return outcome
        }
        if needs.contains(.header) {
            let pending = target.baseline == nil && !target.baselineFailed
            let sinceStart = pending ? nil : await totals(.sessionStart).totals
            if sinceStart == nil {
                _ = await totals(.lastCommit)
            }
        }
        for base in ChangesBase.allCases where needs.contains(.totals(base)) {
            _ = await totals(base)
        }
        guard needs.contains(.file), let sheet, sheet.token == token else { return }
        let base = sheet.base
        let listed = await totals(base)
        guard let file = selectedFile(in: listed.totals) else { return }
        let result = await Self.fileDiff(file, base: base, target: target, tool: tool, root: snapshotsRoot,
                                         sizeLimit: snapshotSizeLimit, inProgress: inProgress)
        guard var current = self.sheet, current.token == token, current.base == base else { return }
        current.selectedPath = file.path
        switch result {
        case let .success(diff):
            current.fileDiff = diff
            current.fileProblem = nil
        case let .failure(problem):
            current.fileDiff = nil
            current.fileProblem = problem
        }
        self.sheet = current
    }

    private nonisolated static func diffBase(
        _ base: ChangesBase, target: Target, root: URL, sizeLimit: Int64
    ) -> Result<DiffBase, ChangesProblem> {
        switch base {
        case .lastCommit:
            return .success(.lastCommit)
        case .sessionStart:
            guard let baseline = target.baseline else { return .failure(.noSnapshot) }
            let folder = root.appendingPathComponent(baseline.snapshotID, isDirectory: true)
            guard folderSize(folder) <= sizeLimit else { return .failure(.snapshotTooLarge) }
            return .success(.baseline(baseline))
        }
    }

    private static func totals(
        _ base: ChangesBase, target: Target, tool: GitTool, root: URL, sizeLimit: Int64, inProgress: SnapshotsInProgress
    ) async -> ChangesOutcome {
        let result = await diff(base, target: target, tool: tool, root: root, sizeLimit: sizeLimit, inProgress: inProgress) { diff, from throws(ChangesError) in
            try diff.totals(from: from, location: target.location, snapshotsRoot: root.path)
        }
        switch result {
        case let .success(totals): return .totals(totals)
        case let .failure(problem): return .problem(problem)
        }
    }

    private static func fileDiff(
        _ file: FileChange, base: ChangesBase, target: Target, tool: GitTool, root: URL, sizeLimit: Int64,
        inProgress: SnapshotsInProgress
    ) async -> Result<FileDiff, ChangesProblem> {
        await diff(base, target: target, tool: tool, root: root, sizeLimit: sizeLimit, inProgress: inProgress) { diff, from throws(ChangesError) in
            try diff.file(file, from: from, location: target.location, snapshotsRoot: root.path)
        }
    }

    /// Runs one `ChangesDiff` call off the main actor; its `current-*` folder counts as in progress meanwhile.
    private static func diff<Value: Sendable>(
        _ base: ChangesBase,
        target: Target,
        tool: GitTool,
        root: URL,
        sizeLimit: Int64,
        inProgress: SnapshotsInProgress,
        _ body: @escaping @Sendable (ChangesDiff, DiffBase) throws(ChangesError) -> Value
    ) async -> Result<Value, ChangesProblem> {
        await Task.detached(priority: .userInitiated) {
            switch diffBase(base, target: target, root: root, sizeLimit: sizeLimit) {
            case let .failure(problem):
                return .failure(problem)
            case let .success(from):
                let id = UUID().uuidString.lowercased()
                inProgress.begin(currentPrefix + id)
                defer { inProgress.end(currentPrefix + id) }
                do throws(ChangesError) {
                    return .success(try body(ChangesDiff(git: tool, makeID: { id }), from))
                } catch {
                    return .failure(ChangesProblem(error))
                }
            }
        }.value
    }

    nonisolated static func folderSize(_ folder: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in files {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }

    // MARK: Pruning

    /// Deletes snapshot folders that `keep` does not name and no snapshot in progress writes. `removeCurrent`
    /// (at start) also deletes every `current-*` folder left by an earlier run; later they belong to running diffs.
    /// A nil `keep` (the app model is gone) deletes nothing.
    func prune(keep: @MainActor () -> Set<String>?, removeCurrent: Bool) async {
        let root = snapshotsRoot
        let names = await Task.detached(priority: .utility) {
            (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        }.value
        guard let referenced = keep() else { return }
        let kept = referenced.union(inProgress.current)
        let doomed = names.filter { name in
            if kept.contains(name) { return false }
            return name.hasPrefix(Self.currentPrefix) ? removeCurrent : true
        }
        guard !doomed.isEmpty else { return }
        await Task.detached(priority: .utility) {
            for name in doomed {
                try? FileManager.default.removeItem(at: root.appendingPathComponent(name, isDirectory: true))
            }
        }.value
    }
}
