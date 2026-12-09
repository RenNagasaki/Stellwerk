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
    /// Ended sessions from the history, newest first; shown below the open sessions.
    public let history: [SessionRecord]
    /// Over the open sessions only.
    public let counts: StatusCounts

    public var id: SectionKey { key }
    /// Open sessions and history rows, for the section header number.
    public var rowCount: Int { sessions.count + history.count }

    public init(key: SectionKey, sessions: [SessionSummary], history: [SessionRecord] = []) {
        self.key = key
        self.sessions = sessions
        self.history = history
        self.counts = StatusCounts(summaries: sessions)
    }
}

/// Sections for the sidebar and the overview columns. `SessionBucket` over the membership, not
/// `SessionSummary.groupID`, decides the group.
public enum SidebarSections {
    /// Sessions keep the order of `summaries` (start order); `history` (already filtered) is shown newest first.
    /// Groups: Independent first and only when non-empty, every user group in order, empty ones too unless
    /// searching, Ungrouped last and only when non-empty. A record goes to its group while it exists, else to
    /// Independent or Ungrouped. Projects: one Independent section first, then project folders by label.
    /// Status by category; every history record is in the Ended section.
    public static func make(
        summaries: [SessionSummary],
        groups: [SessionGroup],
        membership: Membership,
        sort: SortMode,
        query: String = "",
        history: [SessionRecord] = []
    ) -> [SidebarSection] {
        let labels = projectLabels(summaries: summaries, history: history)
        var standardized: [String: String] = [:]
        func folder(_ path: String) -> String {
            if let known = standardized[path] { return known }
            let value = ProjectPath.standardize(path)
            standardized[path] = value
            return value
        }
        let groupsByID = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func bucket(of summary: SessionSummary) -> SessionBucket {
            SessionBucket.of(summary, membership: membership, groups: groups)
        }
        func bucket(of record: SessionRecord) -> SessionBucket {
            if let id = record.groupID, groupsByID[id] != nil { return .group(id) }
            return record.isIndependent ? .independent : .ungrouped
        }
        func groupName(of bucket: SessionBucket) -> String {
            if case .group(let id) = bucket { return groupsByID[id]?.name ?? "" }
            return ""
        }
        let needle = SearchText.normalize(query)
        let searching = !needle.isEmpty
        func matches(_ fields: [String]) -> Bool {
            fields.contains { SearchText.normalize($0).contains(needle) }
        }
        let visible = summaries.filter { summary in
            guard searching else { return true }
            let label = summary.isIndependent ? "" : labels[summary.projectPath] ?? ""
            return matches([summary.name, label, groupName(of: bucket(of: summary))])
        }
        let visibleHistory = history.enumerated()
            .sorted { ($1.element.endedAt, $0.offset) < ($0.element.endedAt, $1.offset) }
            .map(\.element)
            .filter { record in
                guard searching else { return true }
                let label = record.isIndependent ? "" : labels[record.folder] ?? ""
                return matches([record.name, label, groupName(of: bucket(of: record))])
            }

        var sections: [SidebarSection]
        switch sort {
        case .groups:
            func section(_ sectionKey: SectionKey, _ target: SessionBucket) -> SidebarSection {
                SidebarSection(
                    key: sectionKey,
                    sessions: visible.filter { bucket(of: $0) == target },
                    history: visibleHistory.filter { bucket(of: $0) == target }
                )
            }
            sections = groups.map { section(.group($0.id), .group($0.id)) }
            if searching { sections.removeAll { $0.rowCount == 0 } }
            let independent = section(.independent, .independent)
            if independent.rowCount > 0 { sections.insert(independent, at: 0) }
            let ungrouped = section(.ungrouped, .ungrouped)
            if ungrouped.rowCount > 0 { sections.append(ungrouped) }
        case .projects:
            let independent = SidebarSection(
                key: .independent,
                sessions: visible.filter(\.isIndependent),
                history: visibleHistory.filter(\.isIndependent)
            )
            sections = independent.rowCount == 0 ? [] : [independent]
            var folders: [String] = []
            var firstSpelling: [String: String] = [:]
            let projectPaths = visible.filter { !$0.isIndependent }.map(\.projectPath)
                + visibleHistory.filter { !$0.isIndependent }.map(\.folder)
            for path in projectPaths {
                let standard = folder(path)
                guard firstSpelling[standard] == nil else { continue }
                firstSpelling[standard] = path
                folders.append(standard)
            }
            var byLabel: [String: [String]] = [:]
            for standard in folders { byLabel[labels[standard] ?? standard, default: []].append(standard) }
            sections += byLabel.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { label in
                let labelFolders = byLabel[label] ?? []
                return SidebarSection(
                    key: .project(path: firstSpelling[labelFolders[0]] ?? labelFolders[0], label: label),
                    sessions: visible.filter { !$0.isIndependent && labelFolders.contains(folder($0.projectPath)) },
                    history: visibleHistory.filter { !$0.isIndependent && labelFolders.contains(folder($0.folder)) }
                )
            }
        case .status:
            sections = StatusCategory.allCases.compactMap { category in
                let section = SidebarSection(
                    key: .status(category),
                    sessions: visible.filter { StatusCategory($0.status) == category },
                    history: category == .ended ? visibleHistory : []
                )
                return section.rowCount == 0 ? nil : section
            }
        }
        return sections
    }

    /// One label map over the open project sessions and the project records of the history. Keys are the given
    /// spellings and their `ProjectPath.standardize` form.
    public static func projectLabels(summaries: [SessionSummary], history: [SessionRecord]) -> [String: String] {
        let given = summaries.filter { !$0.isIndependent }.map(\.projectPath)
            + history.filter { !$0.isIndependent }.map(\.folder)
        var standardized: [String: String] = [:]
        for path in given where standardized[path] == nil {
            standardized[path] = ProjectPath.standardize(path)
        }
        let labels = ProjectLabels.make(Set(standardized.values).sorted())
        var result = labels
        for (path, standard) in standardized {
            result[path] = labels[standard]
        }
        return result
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
