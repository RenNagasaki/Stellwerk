import Foundation

/// What the app start does with one saved open row.
public enum RestoreStep: Equatable, Sendable {
    /// Launch at once: `--resume <id>` with the row's baseline, or a plain launch in its folder for nil.
    case launch(resume: String?)
    /// Restore the row without a launch; its first launch waits for the user (or auto resume for a limit).
    case dormant(DormantStatus)
    case toOffer
    case toHistory
    case drop
}

public enum RestorePlan {
    /// One step per row, in the order of `rows`. `runningElsewhere` holds the resume ids `claude agents --json`
    /// shows running outside Stellwerk. The selection is the saved one when its row is restored, else the first
    /// restored row, nil when no row is restored.
    public static func make(
        rows: [OpenSession],
        folderExists: (String) -> Bool,
        runningElsewhere: Set<String>,
        savedSelection: String?
    ) -> (steps: [RestoreStep], selection: String?) {
        let steps = rows.map { step(for: $0, folderExists: folderExists, runningElsewhere: runningElsewhere) }
        let restored = zip(rows, steps).compactMap { row, step -> String? in
            switch step {
            case .launch, .dormant: row.token
            case .toOffer, .toHistory, .drop: nil
            }
        }
        let selection = savedSelection.flatMap { restored.contains($0) ? $0 : nil } ?? restored.first
        return (steps, selection)
    }

    private static func step(
        for row: OpenSession, folderExists: (String) -> Bool, runningElsewhere: Set<String>
    ) -> RestoreStep {
        guard folderExists(row.record.folder) else {
            return row.isPrompted ? .toHistory : .drop
        }
        guard row.wasRunning else {
            return .dormant(row.record.outcome == .paused ? .paused : .ended)
        }
        if row.pausePending {
            return .dormant(.paused)
        }
        if row.limitInterrupted {
            return .dormant(.limit(resetsAt: row.limitResetsAt))
        }
        if let id = row.record.resumeSessionID, runningElsewhere.contains(id) {
            return row.isPrompted ? .toOffer : .drop
        }
        return .launch(resume: row.isPrompted ? row.record.resumeSessionID : nil)
    }
}
