import Foundation

/// Parses the unified diff of one file as `git diff --no-color` prints it (paths with `a/` and `b/` prefixes,
/// C-quoted when git quotes them).
public enum UnifiedDiff {
    public static let defaultMaxLines = 3000

    /// Keeps at most `maxLines` hunk lines; the counts in `change` cover every line of `text`.
    public static func parse(_ text: String, maxLines: Int = defaultMaxLines) -> FileDiff {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.last == "" { lines.removeLast() }

        var header = Header()
        var hunks: [DiffHunk] = []
        var kept = 0
        var truncated = false
        var added = 0
        var deleted = 0
        var index = 0

        while index < lines.count {
            let line = lines[index]
            index += 1
            if line.hasPrefix("@@") {
                guard let range = HunkRange(line) else { continue }
                var hunkLines: [DiffLine] = []
                var oldLine = range.oldStart
                var newLine = range.newStart
                var remainingOld = range.oldCount
                var remainingNew = range.newCount
                while index < lines.count {
                    let body = lines[index]
                    let marker = body.first
                    if remainingOld <= 0 && remainingNew <= 0 && marker != "\\" { break }
                    index += 1
                    let content = String(body.dropFirst())
                    let diffLine: DiffLine
                    switch marker {
                    case "+":
                        added += 1
                        diffLine = DiffLine(kind: .added, text: content, oldLine: nil, newLine: newLine)
                        newLine += 1
                        remainingNew -= 1
                    case "-":
                        deleted += 1
                        diffLine = DiffLine(kind: .deleted, text: content, oldLine: oldLine, newLine: nil)
                        oldLine += 1
                        remainingOld -= 1
                    case "\\":
                        diffLine = DiffLine(kind: .noNewline, text: content, oldLine: nil, newLine: nil)
                    default:
                        diffLine = DiffLine(kind: .context, text: content, oldLine: oldLine, newLine: newLine)
                        oldLine += 1
                        newLine += 1
                        remainingOld -= 1
                        remainingNew -= 1
                    }
                    if kept < maxLines {
                        hunkLines.append(diffLine)
                        kept += 1
                    } else {
                        truncated = true
                    }
                }
                if !hunkLines.isEmpty || kept < maxLines {
                    hunks.append(DiffHunk(header: String(line), oldStart: range.oldStart, oldCount: range.oldCount,
                                          newStart: range.newStart, newCount: range.newCount, lines: hunkLines))
                }
            } else if line.hasPrefix("diff --git ") {
                if header.sawDiffLine { break }
                header.sawDiffLine = true
                header.gitLine = GitPathQuoting.pathsOfDiffLine(String(line.dropFirst("diff --git ".count)))
            } else {
                header.read(line)
            }
        }

        let change = FileChange(
            path: header.newPath ?? header.oldPath ?? "",
            oldPath: header.kind == .renamed ? header.oldPath : nil,
            change: header.kind,
            isBinary: header.isBinary,
            added: added,
            deleted: deleted
        )
        return FileDiff(change: change, hunks: hunks, truncated: truncated)
    }

    private struct Header {
        var sawDiffLine = false
        var gitLine: (old: String, new: String)?
        var minusPath: String?
        var plusPath: String?
        var renameFrom: String?
        var renameTo: String?
        var isNew = false
        var isDeleted = false
        var isBinary = false

        var kind: FileChange.Kind {
            if renameFrom != nil || renameTo != nil { return .renamed }
            if isNew { return .added }
            if isDeleted { return .deleted }
            return .modified
        }

        var newPath: String? { renameTo ?? plusPath ?? gitLine?.new ?? minusPath }
        var oldPath: String? { renameFrom ?? minusPath ?? gitLine?.old }

        mutating func read(_ line: Substring) {
            if line.hasPrefix("new file mode ") {
                isNew = true
            } else if line.hasPrefix("deleted file mode ") {
                isDeleted = true
            } else if line.hasPrefix("rename from ") {
                renameFrom = GitPathQuoting.unquote(String(line.dropFirst("rename from ".count)))
            } else if line.hasPrefix("rename to ") {
                renameTo = GitPathQuoting.unquote(String(line.dropFirst("rename to ".count)))
            } else if line.hasPrefix("--- ") {
                minusPath = GitPathQuoting.headerPath(String(line.dropFirst(4)), prefix: "a/")
            } else if line.hasPrefix("+++ ") {
                plusPath = GitPathQuoting.headerPath(String(line.dropFirst(4)), prefix: "b/")
            } else if line.hasPrefix("Binary files ") || line == "GIT binary patch" {
                isBinary = true
            }
        }
    }

    private struct HunkRange {
        let oldStart: Int
        let oldCount: Int
        let newStart: Int
        let newCount: Int

        /// `@@ -oldStart[,oldCount] +newStart[,newCount] @@ ...`
        init?(_ line: Substring) {
            let parts = line.split(separator: " ")
            guard parts.count >= 3, parts[1].hasPrefix("-"), parts[2].hasPrefix("+"),
                  let old = Self.range(parts[1].dropFirst()), let new = Self.range(parts[2].dropFirst())
            else { return nil }
            (oldStart, oldCount) = old
            (newStart, newCount) = new
        }

        private static func range(_ text: Substring) -> (Int, Int)? {
            let numbers = text.split(separator: ",", omittingEmptySubsequences: false)
            guard let start = Int(numbers[0]) else { return nil }
            guard numbers.count > 1 else { return (start, 1) }
            guard let count = Int(numbers[1]) else { return nil }
            return (start, count)
        }
    }
}

/// git's path quoting in diff headers: names with special bytes are C-quoted (`"a/x\ty"`).
enum GitPathQuoting {
    /// Undoes C quoting when `text` is quoted; returns it unchanged otherwise.
    static func unquote(_ text: String) -> String {
        guard text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") else { return text }
        return decodeQuoted(Array(text.utf8.dropFirst()))?.value ?? text
    }

    /// A `---`/`+++` path: nil for /dev/null, else without the prefix. git adds a tab after a name with a space.
    static func headerPath(_ text: String, prefix: String) -> String? {
        var value = text
        if !value.hasPrefix("\""), value.hasSuffix("\t") { value.removeLast() }
        if value == "/dev/null" { return nil }
        return strip(unquote(value), prefix: prefix)
    }

    /// The two paths of `diff --git a/<old> b/<new>`. Unquoted names with spaces are split in the middle,
    /// which is right whenever both names are equal (a rename has `rename from`/`rename to` lines).
    static func pathsOfDiffLine(_ text: String) -> (old: String, new: String)? {
        let bytes = Array(text.utf8)
        if bytes.first == UInt8(ascii: "\"") {
            guard let first = decodeQuoted(Array(bytes.dropFirst())) else { return nil }
            let rest = String(decoding: bytes[(1 + first.consumed)...], as: UTF8.self)
            guard rest.hasPrefix(" ") else { return nil }
            return (strip(first.value, prefix: "a/"), strip(unquote(String(rest.dropFirst())), prefix: "b/"))
        }
        if text.hasSuffix("\""), let start = text.range(of: " \"b/", options: .backwards) {
            return (strip(String(text[..<start.lowerBound]), prefix: "a/"),
                    strip(unquote(String(text[text.index(after: start.lowerBound)...])), prefix: "b/"))
        }
        guard bytes.count >= 5, (bytes.count - 1) % 2 == 0 else { return nil }
        let half = (bytes.count - 1) / 2
        let old = String(decoding: bytes[..<half], as: UTF8.self)
        let new = String(decoding: bytes[(half + 1)...], as: UTF8.self)
        return (strip(old, prefix: "a/"), strip(new, prefix: "b/"))
    }

    private static func strip(_ path: String, prefix: String) -> String {
        path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }

    /// Decodes bytes after an opening quote up to the closing one; `consumed` counts the closing quote too.
    private static func decodeQuoted(_ bytes: [UInt8]) -> (value: String, consumed: Int)? {
        var output: [UInt8] = []
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "\"") {
                return (String(decoding: output, as: UTF8.self), index + 1)
            }
            guard byte == UInt8(ascii: "\\") else {
                output.append(byte)
                index += 1
                continue
            }
            guard index + 1 < bytes.count else { return nil }
            let escaped = bytes[index + 1]
            switch escaped {
            case UInt8(ascii: "a"): output.append(0x07)
            case UInt8(ascii: "b"): output.append(0x08)
            case UInt8(ascii: "t"): output.append(0x09)
            case UInt8(ascii: "n"): output.append(0x0A)
            case UInt8(ascii: "v"): output.append(0x0B)
            case UInt8(ascii: "f"): output.append(0x0C)
            case UInt8(ascii: "r"): output.append(0x0D)
            case UInt8(ascii: "0")...UInt8(ascii: "7"):
                guard index + 3 < bytes.count else { return nil }
                let digits = bytes[(index + 1)...(index + 3)]
                guard digits.allSatisfy({ $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "7") }) else { return nil }
                let value = digits.reduce(0) { $0 * 8 + Int($1 - UInt8(ascii: "0")) }
                guard value <= 255 else { return nil }
                output.append(UInt8(value))
                index += 4
                continue
            default: output.append(escaped)
            }
            index += 2
        }
        return nil
    }
}
