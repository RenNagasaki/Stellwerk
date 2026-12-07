import Foundation
import Observation
import StellwerkCore

/// The persisted session archive. Saved 0.5 s after the last change, at the latest 2 s after the first unsaved
/// one, so a crash loses at most 2 s; after `freeze` nothing changes or saves any more.
@MainActor
@Observable
final class SessionArchiveModel {
    typealias Sleep = ActivityProbeService.Sleep

    static let quietDelay: Duration = .milliseconds(500)
    static let maximumDelay: Duration = .seconds(2)

    private(set) var archive: SessionArchive
    private(set) var isFrozen = false
    private(set) var hasUnsavedChanges = false

    @ObservationIgnored private let store: SessionArchiveStore
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private let sleep: Sleep
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var firstChangeAt: Date?
    @ObservationIgnored private var lastChangeAt: Date?

    init(store: SessionArchiveStore, clock: @escaping @MainActor () -> Date, sleep: @escaping Sleep) {
        self.store = store
        self.clock = clock
        self.sleep = sleep
        archive = store.load()
    }

    @discardableResult
    func update<Result>(_ change: (inout SessionArchive) -> Result) -> Result? {
        guard !isFrozen else { return nil }
        var copy = archive
        let result = change(&copy)
        if copy != archive {
            archive = copy
            scheduleSave()
        }
        return result
    }

    func flush() {
        pendingSave?.cancel()
        pendingSave = nil
        firstChangeAt = nil
        lastChangeAt = nil
        guard hasUnsavedChanges, !isFrozen else { return }
        hasUnsavedChanges = false
        try? store.save(archive)
    }

    /// Drops a pending save and ignores every later change; the shutdown calls it after its flush.
    func freeze() {
        pendingSave?.cancel()
        pendingSave = nil
        isFrozen = true
    }

    private func scheduleSave() {
        let now = clock()
        if !hasUnsavedChanges {
            hasUnsavedChanges = true
            firstChangeAt = now
        }
        lastChangeAt = now
        guard pendingSave == nil else { return }
        let sleep = sleep
        pendingSave = Task { [weak self] in
            while !Task.isCancelled {
                guard let remaining = self?.remainingUntilSave() else { return }
                if remaining <= .zero {
                    self?.flush()
                    return
                }
                await sleep(remaining)
            }
        }
    }

    /// The earlier of 0.5 s after the last change and 2 s after the first unsaved one.
    private func remainingUntilSave() -> Duration? {
        guard let firstChangeAt, let lastChangeAt else { return nil }
        let now = clock()
        let quiet = Self.milliseconds(Self.quietDelay) - Self.milliseconds(now.timeIntervalSince(lastChangeAt))
        let latest = Self.milliseconds(Self.maximumDelay) - Self.milliseconds(now.timeIntervalSince(firstChangeAt))
        return .milliseconds(min(quiet, latest))
    }

    private static func milliseconds(_ interval: TimeInterval) -> Int64 {
        Int64((interval * 1000).rounded())
    }

    private static func milliseconds(_ duration: Duration) -> Int64 {
        duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000
    }
}
