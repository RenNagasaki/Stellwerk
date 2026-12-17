import Foundation

public enum ProjectLabels {
    /// Maps every given path to its label: the last component, plus parent components until labels of
    /// different folders differ. Spellings of the same folder (`/a/p`, `/a/p/`) share one label.
    public static func make(_ paths: [String]) -> [String: String] {
        var folders: [String: (components: [String], depth: Int)] = [:]
        for path in paths {
            let folder = normalized(path)
            folders[folder] = (components(of: folder), 1)
        }
        var grew = true
        while grew {
            grew = false
            let byLabel = Dictionary(grouping: folders.keys) { label(of: folders[$0]!) }
            for clash in byLabel.values where clash.count > 1 {
                for folder in clash where folders[folder]!.depth < folders[folder]!.components.count {
                    folders[folder]!.depth += 1
                    grew = true
                }
            }
        }
        var result: [String: String] = [:]
        for path in paths {
            result[path] = folders[normalized(path)].map(label(of:))
        }
        return result
    }

    static func lastComponent(of path: String) -> String {
        components(of: normalized(path)).last ?? path
    }

    private static func normalized(_ path: String) -> String {
        (path as NSString).standardizingPath
    }

    private static func components(of folder: String) -> [String] {
        let parts = folder.split(separator: "/").map(String.init)
        return parts.isEmpty ? [folder] : parts
    }

    private static func label(of folder: (components: [String], depth: Int)) -> String {
        folder.components.suffix(folder.depth).joined(separator: "/")
    }
}
