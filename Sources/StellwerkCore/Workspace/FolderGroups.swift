import Foundation

/// Keeps the folder groups in step with a scan of the main folder.
public enum FolderGroups {
    /// Applies `result` to `state.groups` with the name mode of `state.settings`. A new folder turns a manual
    /// group that came from it back into a folder group, else it is appended (path order, next unused colour);
    /// a known folder updates its repo count and, unless renamed, its name; a folder that is gone turns its group
    /// manual, but only after a complete scan. A missing main folder changes nothing. Returns whether
    /// anything changed.
    @discardableResult
    public static func reconcile(state: inout WorkspaceState, result: FolderScanResult, mainFolder: String) -> Bool {
        guard case let .scanned(found, complete) = result else { return false }
        let before = state.groups
        var detected: [String: Int] = [:]
        for group in found {
            detected[ProjectPath.standardize(group.path), default: 0] = group.repoCount
        }
        let detectedPaths = detected.keys.sorted()

        let keptPaths = state.groups.compactMap(\.folderPath).filter { complete ? detected[$0] != nil : true }
        let names = names(
            for: Array(Set(detectedPaths + keptPaths)), mainFolder: mainFolder, mode: state.settings.groupNameMode
        )

        for path in detectedPaths {
            let repoCount = detected[path] ?? 0
            let name = names[path] ?? ProjectLabels.lastComponent(of: path)
            if let index = state.groups.firstIndex(where: { $0.folderPath == path }) {
                guard case let .folder(_, _, customName) = state.groups[index].origin else { continue }
                state.groups[index].origin = .folder(path: path, repoCount: repoCount, customName: customName)
                if !customName { state.groups[index].name = name }
            } else if let index = state.groups.firstIndex(where: { $0.origin == .manual(formerFolder: path) }) {
                let customName = state.groups[index].name != name
                state.groups[index].origin = .folder(path: path, repoCount: repoCount, customName: customName)
            } else {
                state.groups.append(SessionGroup(
                    name: name,
                    color: GroupColor.nextUnused(in: state.groups),
                    origin: .folder(path: path, repoCount: repoCount, customName: false)
                ))
            }
        }

        if complete {
            for index in state.groups.indices {
                guard let path = state.groups[index].folderPath, detected[path] == nil else { continue }
                state.groups[index].origin = .manual(formerFolder: path)
            }
        }
        return state.groups != before
    }

    /// Turns every folder group into a manual group that remembers its folder (mode switched to manual).
    @discardableResult
    public static func convertAllToManual(state: inout WorkspaceState) -> Bool {
        var changed = false
        for index in state.groups.indices {
            guard let path = state.groups[index].folderPath else { continue }
            state.groups[index].origin = .manual(formerFolder: path)
            changed = true
        }
        return changed
    }

    /// Group names keyed by the given paths. Whole path: relative to the main folder. Folder name: the last
    /// component, with parent components (never above the main folder) added until names differ.
    public static func names(for paths: [String], mainFolder: String, mode: GroupNameMode) -> [String: String] {
        let main = ProjectPath.standardize(mainFolder)
        var relative: [String: String] = [:]
        for path in paths {
            relative[path] = relativePath(ProjectPath.standardize(path), main: main)
        }
        switch mode {
        case .wholePath:
            return relative
        case .folderName:
            let labels = ProjectLabels.make(Array(Set(relative.values)))
            return relative.mapValues { labels[$0] ?? $0 }
        }
    }

    /// The path below `main`, or the last component when `path` is not below it.
    private static func relativePath(_ path: String, main: String) -> String {
        let inner = path.split(separator: "/")
        let outer = main.split(separator: "/")
        guard inner.count > outer.count, Array(inner.prefix(outer.count)) == outer else {
            return ProjectLabels.lastComponent(of: path)
        }
        return inner.dropFirst(outer.count).joined(separator: "/")
    }
}
