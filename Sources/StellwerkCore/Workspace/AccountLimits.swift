import Foundation

public enum AccountLimits {
    /// The limits are account-wide, so the newest status line of any session that carries a window wins.
    public static func newest(_ snapshots: [(StatusLineSnapshot, receivedAt: Date)]) -> StatusLineSnapshot? {
        var best: (snapshot: StatusLineSnapshot, receivedAt: Date)?
        for (snapshot, receivedAt) in snapshots where snapshot.fiveHour != nil || snapshot.sevenDay != nil {
            if let best, best.receivedAt >= receivedAt { continue }
            best = (snapshot, receivedAt)
        }
        return best?.snapshot
    }
}
