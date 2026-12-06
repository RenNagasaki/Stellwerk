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

    @discardableResult
    public mutating func renameGroup(_ id: GroupID, to name: String) -> Bool {
        guard let name = Self.trimmedName(name), let index = groupIndex(id) else { return false }
        groups[index].name = name
        return true
    }

    @discardableResult
    public mutating func setColor(_ color: GroupColor, of id: GroupID) -> Bool {
        guard let index = groupIndex(id) else { return false }
        groups[index].color = color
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

    /// Members move to Ungrouped; every layout on the group shows all open sessions instead.
    @discardableResult
    public mutating func dissolveGroup(_ id: GroupID, membership: inout Membership) -> Bool {
        guard let index = groupIndex(id) else { return false }
        groups.remove(at: index)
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
