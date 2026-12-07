import Foundation

public enum LimitTiming {
    /// For `limit` only: the status reset, else the latest future reset among the exhausted account windows.
    public static func reset(for status: SessionStatus, account: StatusLineSnapshot?, now: Date) -> Date? {
        guard case let .limit(resetsAt) = status else { return nil }
        if let resetsAt { return resetsAt }
        guard let account else { return nil }
        return [account.fiveHour, account.sevenDay]
            .compactMap { $0 }
            .filter { $0.usedPercentage >= 100 && $0.resetsAt > now }
            .map(\.resetsAt)
            .max()
    }
}
