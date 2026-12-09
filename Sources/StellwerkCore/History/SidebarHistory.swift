import Foundation

/// Which history records the sidebar shows as ended rows.
public enum SidebarHistory {
    /// Records that ended on or after the start of the period, newest first. The period counts calendar days in
    /// `calendar` with today as the first day. A record whose `resumeSessionID` is open in a row is left out.
    public static func records(
        _ history: [SessionRecord],
        settings: SidebarHistorySettings,
        openSessionIDs: Set<String>,
        now: Date,
        calendar: Calendar = .current
    ) -> [SessionRecord] {
        guard settings.show else { return [] }
        let start = windowStart(of: settings.period, now: now, calendar: calendar)
        return history.enumerated()
            .filter { _, record in
                if let id = record.resumeSessionID, openSessionIDs.contains(id) { return false }
                guard let start else { return true }
                return record.endedAt >= start
            }
            .sorted { ($1.element.endedAt, $0.offset) < ($0.element.endedAt, $1.offset) }
            .map(\.element)
    }

    /// nil for `.all`.
    public static func windowStart(of period: SidebarHistoryPeriod, now: Date, calendar: Calendar) -> Date? {
        let days: Int
        switch period {
        case .today: days = 1
        case .sevenDays: days = 7
        case .thirtyDays: days = 30
        case .all: return nil
        }
        let today = calendar.startOfDay(for: now)
        guard let first = calendar.date(byAdding: .day, value: -(days - 1), to: today) else { return today }
        return calendar.startOfDay(for: first)
    }
}
