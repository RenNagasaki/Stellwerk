import Foundation

/// The sidebar list as one sequence: each section's header, its open rows, then its history rows.
public enum SidebarListItem: Equatable, Sendable, Identifiable {
    public enum ID: Hashable, Sendable {
        case header(SectionKey)
        case session(String)
        case history(String)
    }

    case header(SidebarSection)
    case session(SessionSummary)
    case history(SessionRecord)

    public var id: ID {
        switch self {
        case let .header(section): .header(section.id)
        case let .session(summary): .session(summary.token)
        case let .history(record): .history(record.id)
        }
    }

    public static func items(_ sections: [SidebarSection]) -> [SidebarListItem] {
        sections.flatMap { section in
            [.header(section)] + section.sessions.map(Self.session) + section.history.map(Self.history)
        }
    }
}
