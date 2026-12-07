import Foundation

public enum SectionKey: Hashable, Sendable {
    case group(GroupID)
    case ungrouped
    /// Independent sessions without a group; in Projects sort all independent sessions.
    case independent
    case project(path: String, label: String)
    case status(StatusCategory)
}

public struct SidebarSection: Equatable, Sendable, Identifiable {
    public let key: SectionKey
    public let sessions: [SessionSummary]
    public let counts: StatusCounts

    public var id: SectionKey { key }

    public init(key: SectionKey, sessions: [SessionSummary]) {
        self.key = key
        self.sessions = sessions
        self.counts = StatusCounts(summaries: sessions)
    }
}

/// Sections for the sidebar and the overview columns. `SessionBucket` over the membership, not
/// `SessionSummary.groupID`, decides the group.
public enum SidebarSections {
    /// Sessions keep the order of `summaries` (start order). Groups: Independent first and only when non-empty,
    /// every user group in order, empty ones too unless searching, Ungrouped last and only when non-empty.
    /// Projects: one Independent section first, then project sessions by label. Status by category.
    public static func make(
        summaries: [SessionSummary],
        groups: [SessionGroup],
        membership: Membership,
        sort: SortMode,
        query: String = ""
    ) -> [SidebarSection] {
        let labels = ProjectLabels.make(summaries.filter { !$0.isIndependent }.map(\.projectPath))
        let groupsByID = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func bucket(of summary: SessionSummary) -> SessionBucket {
            SessionBucket.of(summary, membership: membership, groups: groups)
        }
        func group(of summary: SessionSummary) -> SessionGroup? {
            if case .group(let id) = bucket(of: summary) { return groupsByID[id] }
            return nil
        }
        let needle = SearchText.normalize(query)
        let searching = !needle.isEmpty
        let visible = summaries.filter { summary in
            guard searching else { return true }
            let label = summary.isIndependent ? "" : labels[summary.projectPath] ?? ""
            let fields = [summary.name, label, group(of: summary)?.name ?? ""]
            return fields.contains { SearchText.normalize($0).contains(needle) }
        }

        var sections: [SidebarSection]
        switch sort {
        case .groups:
            sections = groups.map { g in
                SidebarSection(key: .group(g.id), sessions: visible.filter { bucket(of: $0) == .group(g.id) })
            }
            if searching { sections.removeAll { $0.sessions.isEmpty } }
            let independent = visible.filter { bucket(of: $0) == .independent }
            if !independent.isEmpty { sections.insert(SidebarSection(key: .independent, sessions: independent), at: 0) }
            let ungrouped = visible.filter { bucket(of: $0) == .ungrouped }
            if !ungrouped.isEmpty { sections.append(SidebarSection(key: .ungrouped, sessions: ungrouped)) }
        case .projects:
            let independent = visible.filter(\.isIndependent)
            sections = independent.isEmpty ? [] : [SidebarSection(key: .independent, sessions: independent)]
            var paths: [String] = []
            for summary in visible where !summary.isIndependent && !paths.contains(summary.projectPath) {
                paths.append(summary.projectPath)
            }
            var byLabel: [String: [String]] = [:]
            for path in paths { byLabel[labels[path] ?? path, default: []].append(path) }
            sections += byLabel.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { label in
                let folderPaths = byLabel[label] ?? []
                return SidebarSection(
                    key: .project(path: folderPaths[0], label: label),
                    sessions: visible.filter { !$0.isIndependent && folderPaths.contains($0.projectPath) }
                )
            }
        case .status:
            sections = StatusCategory.allCases.compactMap { category in
                let sessions = visible.filter { StatusCategory($0.status) == category }
                return sessions.isEmpty ? nil : SidebarSection(key: .status(category), sessions: sessions)
            }
        }
        return sections
    }

    /// Tokens in the order the sidebar shows them, for keyboard switching and the selection after close.
    public static func order(of sections: [SidebarSection]) -> [String] {
        sections.flatMap { $0.sessions.map(\.token) }
    }
}

enum SearchText {
    static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
