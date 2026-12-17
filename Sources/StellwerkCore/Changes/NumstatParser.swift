import Foundation

/// Parses `git diff --raw --numstat -z`: the raw records give the kind of change, the numstat records the counts.
/// Plain `--numstat -z` works too (every change is then modified or renamed).
public enum NumstatParser {
    public static func parse(_ data: Data) -> [FileChange] {
        let tokens = data.split(separator: 0, omittingEmptySubsequences: false).map {
            String(decoding: $0, as: UTF8.self)
        }
        var raw: [(kind: FileChange.Kind, path: String, oldPath: String?)] = []
        var counts: [String: (added: Int, deleted: Int, binary: Bool, oldPath: String?)] = [:]
        var numstatOrder: [String] = []
        var index = 0

        while index < tokens.count {
            let token = tokens[index]
            index += 1
            if token.isEmpty { continue }
            if token.hasPrefix(":") {
                let status = token.split(separator: " ").last.map(String.init) ?? ""
                let pairsPaths = status.hasPrefix("R") || status.hasPrefix("C")
                if pairsPaths {
                    guard index + 1 < tokens.count else { break }
                    raw.append((status.hasPrefix("R") ? .renamed : .added, tokens[index + 1], tokens[index]))
                    index += 2
                } else {
                    guard index < tokens.count else { break }
                    raw.append((kind(of: status), tokens[index], nil))
                    index += 1
                }
                continue
            }
            let fields = token.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3 else { continue }
            let binary = fields[0] == "-" || fields[1] == "-"
            let added = Int(fields[0]) ?? 0
            let deleted = Int(fields[1]) ?? 0
            var path = String(fields[2])
            var oldPath: String?
            if path.isEmpty {
                guard index + 1 < tokens.count else { break }
                oldPath = tokens[index]
                path = tokens[index + 1]
                index += 2
            }
            counts[path] = (added, deleted, binary, oldPath)
            numstatOrder.append(path)
        }

        if raw.isEmpty {
            return numstatOrder.compactMap { path in
                counts[path].map {
                    FileChange(path: path, oldPath: $0.oldPath, change: $0.oldPath == nil ? .modified : .renamed,
                               isBinary: $0.binary, added: $0.added, deleted: $0.deleted)
                }
            }
        }
        return raw.map { entry in
            let count = counts[entry.path]
            return FileChange(
                path: entry.path, oldPath: entry.kind == .renamed ? entry.oldPath : nil, change: entry.kind,
                isBinary: count?.binary ?? false, added: count?.added ?? 0, deleted: count?.deleted ?? 0
            )
        }
    }

    private static func kind(of status: String) -> FileChange.Kind {
        switch status.first {
        case "A": .added
        case "D": .deleted
        default: .modified
        }
    }
}
