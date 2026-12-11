import Foundation

public enum SortMode: String, CaseIterable, Codable, Sendable {
    case groups
    case projects
    case status
}

public enum Arrangement: String, CaseIterable, Codable, Sendable {
    case tabs
    case sideBySide
    case overview
}

/// Which session is in which user group; a token without an entry is Ungrouped or Independent. Memory only.
public typealias Membership = [String: GroupID]

/// Everything persisted in workspace.json. Session membership, user names and activities are not part of it.
public struct WorkspaceState: Equatable, Sendable {
    public static let currentVersion = 2

    public var groups: [SessionGroup]
    public var layouts: [SavedLayout]
    public var activeLayoutID: LayoutID?
    public var arrangement: Arrangement
    public var sortMode: SortMode
    public var overviewGrouping: SortMode
    public var leftCollapsed: Bool
    public var rightCollapsed: Bool
    public var settings: AppSettings
    /// One entry per standardized path, at most `maxKnownProjects`.
    public var knownProjects: [KnownProject]
    /// The parent of the folder last chosen in the new project dialog.
    public var lastFolder: String?

    public init(
        groups: [SessionGroup] = [],
        layouts: [SavedLayout] = [],
        activeLayoutID: LayoutID? = nil,
        arrangement: Arrangement = .tabs,
        sortMode: SortMode = .groups,
        overviewGrouping: SortMode = .groups,
        leftCollapsed: Bool = false,
        rightCollapsed: Bool = false,
        settings: AppSettings = AppSettings(),
        knownProjects: [KnownProject] = [],
        lastFolder: String? = nil
    ) {
        self.groups = groups
        self.layouts = layouts
        self.activeLayoutID = activeLayoutID
        self.arrangement = arrangement
        self.sortMode = sortMode
        self.overviewGrouping = overviewGrouping
        self.leftCollapsed = leftCollapsed
        self.rightCollapsed = rightCollapsed
        self.settings = settings
        self.knownProjects = knownProjects
        self.lastFolder = lastFolder
    }

    public var activeLayout: SavedLayout? {
        guard let activeLayoutID else { return nil }
        return layouts.first { $0.id == activeLayoutID }
    }

    public func group(_ id: GroupID?) -> SessionGroup? {
        guard let id else { return nil }
        return groups.first { $0.id == id }
    }
}

extension WorkspaceState: Codable {
    private enum CodingKeys: String, CodingKey {
        case version, groups, layouts, activeLayoutID, arrangement, sortMode, overviewGrouping
        case leftCollapsed, rightCollapsed, settings, knownProjects, lastFolder
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var groups: [SessionGroup] = []
        for group in try c.decodeIfPresent([SessionGroup].self, forKey: .groups) ?? []
        where !groups.contains(where: { $0.id == group.id }) {
            groups.append(group)
        }
        let groupIDs = Set(groups.map(\.id))
        var layouts: [SavedLayout] = []
        for var layout in try c.decodeIfPresent([SavedLayout].self, forKey: .layouts) ?? []
        where !layouts.contains(where: { $0.id == layout.id }) {
            if case .group(let id) = layout.source, !groupIDs.contains(id) {
                layout.source = .allOpen
            }
            layouts.append(layout)
        }
        let active = try? c.decodeIfPresent(LayoutID.self, forKey: .activeLayoutID)
        var knownProjects: [KnownProject] = []
        for entry in (try? c.decodeIfPresent([Lenient<KnownProject>].self, forKey: .knownProjects)) ?? [] {
            guard let project = entry.value, !knownProjects.contains(where: { $0.path == project.path }) else {
                continue
            }
            knownProjects.append(project)
        }
        let lastFolder = try? c.decodeIfPresent(String.self, forKey: .lastFolder)
        self.init(
            groups: groups,
            layouts: layouts,
            activeLayoutID: layouts.contains { $0.id == active } ? active : nil,
            arrangement: c.decodeLenient(Arrangement.self, forKey: .arrangement, default: .tabs),
            sortMode: c.decodeLenient(SortMode.self, forKey: .sortMode, default: .groups),
            overviewGrouping: c.decodeLenient(SortMode.self, forKey: .overviewGrouping, default: .groups),
            leftCollapsed: try c.decodeIfPresent(Bool.self, forKey: .leftCollapsed) ?? false,
            rightCollapsed: try c.decodeIfPresent(Bool.self, forKey: .rightCollapsed) ?? false,
            settings: (try? c.decodeIfPresent(AppSettings.self, forKey: .settings)) ?? AppSettings(),
            knownProjects: knownProjects,
            lastFolder: lastFolder?.isEmpty == false ? lastFolder : nil
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.currentVersion, forKey: .version)
        try c.encode(groups, forKey: .groups)
        try c.encode(layouts, forKey: .layouts)
        try c.encodeIfPresent(activeLayoutID, forKey: .activeLayoutID)
        try c.encode(arrangement, forKey: .arrangement)
        try c.encode(sortMode, forKey: .sortMode)
        try c.encode(overviewGrouping, forKey: .overviewGrouping)
        try c.encode(leftCollapsed, forKey: .leftCollapsed)
        try c.encode(rightCollapsed, forKey: .rightCollapsed)
        try c.encode(settings, forKey: .settings)
        try c.encode(knownProjects, forKey: .knownProjects)
        try c.encodeIfPresent(lastFolder, forKey: .lastFolder)
    }
}
