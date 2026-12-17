import Foundation
import Observation
import StellwerkCore

/// Token usage of each session's current conversation, read from its Claude Code transcripts (main file and
/// subagent files). A status line refresh triggers a scan, and so does a 5 s tick for every live session, since
/// subagents keep writing while the status line is quiet; an ended session gets one final scan. One scan per
/// session and at most two at once; a trigger during a scan leaves one follow-up scan.
@MainActor
@Observable
final class UsageService {
    typealias Sleep = ActivityProbeService.Sleep

    static let interval: Duration = .seconds(5)
    static let maxConcurrent = 2

    /// The live sessions and the transcript path of their current conversation.
    struct Target: Equatable {
        let token: String
        let transcriptPath: String
    }

    private(set) var usages: [String: ConversationUsage] = [:]
    /// Sessions whose scan runs now.
    private(set) var running: Set<String> = []
    /// Sessions waiting for a free scan slot, in order.
    private(set) var queued: [String] = []

    @ObservationIgnored private let makeScanner: @MainActor () -> TranscriptScanner
    @ObservationIgnored private let sleep: Sleep
    @ObservationIgnored private let targets: @MainActor () -> [Target]
    @ObservationIgnored private var scanners: [String: TranscriptScanner] = [:]
    @ObservationIgnored private var paths: [String: String] = [:]
    @ObservationIgnored private var pending: Set<String> = []
    /// Raised by reset and forget, so a scan that was running then is dropped.
    @ObservationIgnored private var generations: [String: Int] = [:]
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var liveAtLastTick: Set<String> = []

    init(
        makeScanner: @escaping @MainActor () -> TranscriptScanner,
        sleep: @escaping Sleep,
        targets: @escaping @MainActor () -> [Target]
    ) {
        self.makeScanner = makeScanner
        self.sleep = sleep
        self.targets = targets
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let sleep = self?.sleep else { return }
                await sleep(Self.interval)
                guard !Task.isCancelled, let self else { return }
                tick()
            }
        }
    }

    /// Live sessions rescan; a session that ended since the last tick gets its final scan (an exit without a
    /// status change sends no event).
    private func tick() {
        let current = targets()
        for target in current {
            trigger(target.token, transcriptPath: target.transcriptPath)
        }
        let live = Set(current.map(\.token))
        for token in liveAtLastTick.subtracting(live).sorted() {
            rescan(token)
        }
        liveAtLastTick = live
    }

    func stop() {
        loop?.cancel()
        loop = nil
        for token in Array(paths.keys) {
            forget(token)
        }
    }

    /// Scans the session's conversation at `transcriptPath`; another path than before drops the figure first.
    func trigger(_ token: String, transcriptPath: String) {
        if let previous = paths[token], previous != transcriptPath {
            usages[token] = nil
            generations[token, default: 0] += 1
        }
        paths[token] = transcriptPath
        enqueue(token)
    }

    /// Scans the last known path again: a launch ended, and its last lines may follow its last status line.
    func rescan(_ token: String) {
        guard let path = paths[token] else { return }
        trigger(token, transcriptPath: path)
    }

    /// A new conversation that keeps no figure (Restart).
    func reset(_ token: String) {
        forget(token)
    }

    /// The session closed: its figure, scanner and pending work are dropped.
    func forget(_ token: String) {
        usages[token] = nil
        paths[token] = nil
        scanners[token] = nil
        pending.remove(token)
        queued.removeAll { $0 == token }
        generations[token, default: 0] += 1
    }

    private func enqueue(_ token: String) {
        if running.contains(token) {
            pending.insert(token)
        } else if !queued.contains(token) {
            queued.append(token)
        }
        pump()
    }

    private func pump() {
        while running.count < Self.maxConcurrent, !queued.isEmpty {
            let token = queued.removeFirst()
            guard let path = paths[token] else { continue }
            let scanner = scanners[token] ?? makeScanner()
            scanners[token] = scanner
            let generation = generations[token, default: 0]
            running.insert(token)
            Task { [weak self] in
                let usage = await Task.detached(priority: .utility) {
                    scanner.scan(transcriptPath: path)
                }.value
                self?.finished(token, path: path, generation: generation, usage: usage)
            }
        }
    }

    private func finished(_ token: String, path: String, generation: Int, usage: ConversationUsage?) {
        running.remove(token)
        if generations[token, default: 0] == generation, paths[token] == path {
            usages[token] = usage
        }
        if pending.remove(token) != nil, paths[token] != nil, !queued.contains(token) {
            queued.append(token)
        }
        pump()
    }
}
