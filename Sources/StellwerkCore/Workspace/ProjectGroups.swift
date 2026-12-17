import Foundation

public enum ProjectGroups {
    /// The group a new session in `path` joins: the known project's chosen group if it still exists, nil for
    /// "No group"; otherwise (unset, unknown project, deleted group) in folder mode the folder group whose
    /// folder is the nearest ancestor of `path`, else nil.
    public static func resolve(
        path: String,
        knownProjects: [KnownProject],
        groups: [SessionGroup],
        mode: GroupMode
    ) -> GroupID? {
        let standardized = ProjectPath.standardize(path)
        let known = knownProjects.first { $0.path == standardized }
            ?? knownProjects.first { ProjectPath.standardize($0.path) == standardized }
        switch known?.group {
        case .group(let id) where groups.contains(where: { $0.id == id }):
            return id
        case .noGroup:
            return nil
        default:
            break
        }
        guard mode == .fromFolders else { return nil }
        var best: (id: GroupID, depth: Int)?
        for group in groups {
            guard let folder = group.folderPath, ProjectPath.isInside(standardized, folder: folder) else { continue }
            let depth = ProjectPath.standardize(folder).split(separator: "/").count
            if best == nil || depth > best!.depth { best = (group.id, depth) }
        }
        return best?.id
    }
}
