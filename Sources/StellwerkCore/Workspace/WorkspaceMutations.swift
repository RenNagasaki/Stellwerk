import Foundation

extension WorkspaceState {
    // MARK: Groups

    /// `name` is the caller's localized default. Returns nil for a blank name.
    @discardableResult
    public mutating func addGroup(named name: String, id: GroupID = GroupID()) -> GroupID? {
        guard let name = Self.trimmedName(name), group(id) == nil else { return nil }
        groups.append(SessionGroup(id: id, name: name, color: GroupColor.nextUnused(in: groups)))
        return id
    }

    /// Renaming a folder group pins its name against later scans.
    @discardableResult
    public mutating func renameGroup(_ id: GroupID, to name: String) -> Bool {
        guard let name = Self.trimmedName(name), let index = groupIndex(id) else { return false }
        groups[index].name = name
        if case let .folder(path, repoCount, _) = groups[index].origin {
            groups[index].origin = .folder(path: path, repoCount: repoCount, customName: true)
        }
        return true
    }

    @discardableResult
    public mutating func setColor(_ color: GroupColor, of id: GroupID) -> Bool {
        guard let index = groupIndex(id) else { return false }
        groups[index].color = GroupColor(rgb: color.rgb)
        return true
    }

    @discardableResult
    public mutating func moveGroupUp(_ id: GroupID) -> Bool {
        guard let index = groupIndex(id), index > 0 else { return false }
        groups.swapAt(index, index - 1)
        return true
    }

    @discardableResult
    public mutating func moveGroupDown(_ id: GroupID) -> Bool {
        guard let index = groupIndex(id), index < groups.count - 1 else { return false }
        groups.swapAt(index, index + 1)
        return true
    }

    /// Members move to Ungrouped (or back to Independent); every layout on the group shows all open sessions
    /// instead and known projects of the group get "No group". Folder groups cannot be dissolved.
    @discardableResult
    public mutating func dissolveGroup(_ id: GroupID, membership: inout Membership) -> Bool {
        guard let index = groupIndex(id), !groups[index].isFolderGroup else { return false }
        groups.remove(at: index)
        for i in knownProjects.indices where knownProjects[i].group == .group(id) {
            knownProjects[i].group = .noGroup
        }
        for (token, group) in membership where group == id {
            membership[token] = nil
        }
        for i in layouts.indices where layouts[i].source == .group(id) {
            layouts[i].source = .allOpen
        }
        return true
    }

    /// `group` nil moves the session to Ungrouped; an unknown group is refused.
    @discardableResult
    public func moveSession(_ token: String, to group: GroupID?, membership: inout Membership) -> Bool {
        if let group, self.group(group) == nil { return false }
        membership[token] = group
        return true
    }

    /// Moves a session into a bucket. Ungrouped and Independent both clear the membership, so the session
    /// lands in the bucket its launch decided; a project session cannot move to Independent.
    @discardableResult
    public func moveSession(
        _ token: String,
        isIndependent: Bool,
        to bucket: SessionBucket,
        membership: inout Membership
    ) -> Bool {
        switch bucket {
        case .group(let id):
            return moveSession(token, to: id, membership: &membership)
        case .ungrouped:
            membership[token] = nil
            return true
        case .independent:
            guard isIndependent else { return false }
            membership[token] = nil
            return true
        }
    }

    // MARK: Known projects

    public static let maxKnownProjects = 50

    /// Adds or updates the project at `path`. `group` nil keeps the stored choice (a new entry gets `unset`).
    /// Beyond `maxKnownProjects` the least recently used entries are dropped. A blank path is refused.
    @discardableResult
    public mutating func recordProjectUse(path: String, group: ProjectGroupChoice?, at date: Date) -> Bool {
        guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let standardized = ProjectPath.standardize(path)
        if let index = knownProjectIndex(standardized) {
            knownProjects[index].path = standardized
            knownProjects[index].lastUsed = date
            if let group { knownProjects[index].group = group }
        } else {
            knownProjects.append(KnownProject(path: standardized, group: group ?? .unset, lastUsed: date))
        }
        if knownProjects.count > Self.maxKnownProjects {
            let keep = Set(knownProjectsByRecency.prefix(Self.maxKnownProjects).map(\.path))
            knownProjects.removeAll { !keep.contains($0.path) }
        }
        return true
    }

    /// Forgets the project; the folder itself is never touched.
    @discardableResult
    public mutating func removeKnownProject(path: String) -> Bool {
        guard let index = knownProjectIndex(ProjectPath.standardize(path)) else { return false }
        knownProjects.remove(at: index)
        return true
    }

    /// Most recently used first; equal dates keep the stored order.
    public var knownProjectsByRecency: [KnownProject] {
        knownProjects.enumerated().sorted { lhs, rhs in
            lhs.element.lastUsed != rhs.element.lastUsed
                ? lhs.element.lastUsed > rhs.element.lastUsed
                : lhs.offset < rhs.offset
        }.map(\.element)
    }

    public func knownProject(at path: String) -> KnownProject? {
        knownProjectIndex(ProjectPath.standardize(path)).map { knownProjects[$0] }
    }

    private func knownProjectIndex(_ standardized: String) -> Int? {
        knownProjects.firstIndex { $0.path == standardized }
            ?? knownProjects.firstIndex { ProjectPath.standardize($0.path) == standardized }
    }

    // MARK: Layouts

    /// Inserts a new layout or replaces the one with the same id. A blank name is refused.
    @discardableResult
    public mutating func saveLayout(_ layout: SavedLayout) -> Bool {
        guard let name = Self.trimmedName(layout.name) else { return false }
        if case .group(let id) = layout.source, group(id) == nil { return false }
        var layout = layout
        layout.name = name
        if let index = layouts.firstIndex(where: { $0.id == layout.id }) {
            layouts[index] = layout
        } else {
            layouts.append(layout)
        }
        return true
    }

    @discardableResult
    public mutating func renameLayout(_ id: LayoutID, to name: String) -> Bool {
        guard let name = Self.trimmedName(name), let index = layouts.firstIndex(where: { $0.id == id }) else {
            return false
        }
        layouts[index].name = name
        return true
    }

    @discardableResult
    public mutating func deleteLayout(_ id: LayoutID) -> Bool {
        guard let index = layouts.firstIndex(where: { $0.id == id }) else { return false }
        layouts.remove(at: index)
        if activeLayoutID == id { activeLayoutID = nil }
        return true
    }

    /// nil clears the active layout; an unknown id is refused.
    @discardableResult
    public mutating func selectLayout(_ id: LayoutID?) -> Bool {
        if let id, !layouts.contains(where: { $0.id == id }) { return false }
        activeLayoutID = id
        return true
    }

    private func groupIndex(_ id: GroupID) -> Int? {
        groups.firstIndex { $0.id == id }
    }

    private static func trimmedName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
