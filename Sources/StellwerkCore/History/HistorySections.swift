import Foundation

public enum ProjectFilter: Hashable, Sendable {
    case all
    /// A project folder; compared after `ProjectPath.standardize`.
    case project(String)
    /// Independent sessions.
    case noProject
}

public enum GroupFilter: Hashable, Sendable {
    case all
    case group(GroupID)
    /// Project sessions without a group.
    case noGroup
    case independent
}

public struct HistoryFilter: Hashable, Sendable {
    public var project: ProjectFilter
    public var group: GroupFilter

    public init(project: ProjectFilter = .all, group: GroupFilter = .all) {
        self.project = project
        self.group = group
    }

    public func matches(_ record: SessionRecord) -> Bool {
        matches(record, projectPath: standardizedProject)
    }

    fileprivate var standardizedProject: String? {
        if case let .project(path) = project { ProjectPath.standardize(path) } else { nil }
    }

    fileprivate func matches(_ record: SessionRecord, projectPath: String?) -> Bool {
        let projectMatches = switch project {
        case .all: true
        case .project: !record.isIndependent && ProjectPath.standardize(record.folder) == projectPath
        case .noProject: record.isIndependent
        }
        let groupMatches = switch group {
        case .all: true
        case let .group(id): !record.isIndependent && record.groupID == id
        case .noGroup: !record.isIndependent && record.groupID == nil
        case .independent: record.isIndependent
        }
        return projectMatches && groupMatches
    }
}

public struct HistorySection: Equatable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        case today
        case yesterday
        /// One of the six calendar days before yesterday; the start of that day.
        case thisWeek(Date)
        /// An older day; the start of that day.
        case date(Date)
    }

    public let kind: Kind
    /// Newest first.
    public let records: [SessionRecord]

    public var id: Kind { kind }

    public init(kind: Kind, records: [SessionRecord]) {
        self.kind = kind
        self.records = records
    }
}

public enum HistorySections {
    /// Day sections by end time, newest first. A record that ended after `now` counts as today.
    public static func make(
        records: [SessionRecord],
        filter: HistoryFilter = HistoryFilter(),
        now: Date,
        calendar: Calendar = .current
    ) -> [HistorySection] {
        let projectPath = filter.standardizedProject
        let today = calendar.startOfDay(for: now)
        let sorted = records.enumerated()
            .filter { filter.matches($0.element, projectPath: projectPath) }
            .sorted { ($1.element.endedAt, $0.offset) < ($0.element.endedAt, $1.offset) }
            .map(\.element)

        var sections: [HistorySection] = []
        var currentKind: HistorySection.Kind?
        var currentRecords: [SessionRecord] = []
        for record in sorted {
            let kind = kind(of: calendar.startOfDay(for: record.endedAt), today: today, calendar: calendar)
            if kind != currentKind, let previous = currentKind {
                sections.append(HistorySection(kind: previous, records: currentRecords))
                currentRecords = []
            }
            currentKind = kind
            currentRecords.append(record)
        }
        if let currentKind {
            sections.append(HistorySection(kind: currentKind, records: currentRecords))
        }
        return sections
    }

    private static func kind(of day: Date, today: Date, calendar: Calendar) -> HistorySection.Kind {
        let daysAgo = calendar.dateComponents([.day], from: day, to: today).day ?? 0
        switch daysAgo {
        case ...0: return .today
        case 1: return .yesterday
        case 2...7: return .thisWeek(day)
        default: return .date(day)
        }
    }
}
