import Foundation
import Observation
import StellwerkCore

/// The persisted workspace state. Changes are saved 0.5 s after the last one; `flush` saves pending changes at once.
@MainActor
@Observable
final class WorkspaceModel {
    private(set) var state: WorkspaceState

    @ObservationIgnored private let store: WorkspaceStore
    @ObservationIgnored private let saveDelay: Duration
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var dirty = false

    init(store: WorkspaceStore, saveDelay: Duration = .milliseconds(500)) {
        self.store = store
        self.saveDelay = saveDelay
        state = store.load()
    }

    @discardableResult
    func update<Result>(_ change: (inout WorkspaceState) -> Result) -> Result {
        var copy = state
        let result = change(&copy)
        if copy != state {
            state = copy
            scheduleSave()
        }
        return result
    }

    func flush() {
        pendingSave?.cancel()
        pendingSave = nil
        guard dirty else { return }
        dirty = false
        try? store.save(state)
    }

    private func scheduleSave() {
        dirty = true
        pendingSave?.cancel()
        pendingSave = Task { [weak self, saveDelay] in
            try? await Task.sleep(for: saveDelay)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }
}
