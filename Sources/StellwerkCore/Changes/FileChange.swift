import Foundation

/// One changed path between two trees.
public struct FileChange: Equatable, Hashable, Sendable {
    public enum Kind: String, Equatable, Hashable, Sendable {
        case modified, added, deleted, renamed
    }

    public let path: String
    /// Set for a rename only.
    public let oldPath: String?
    public let change: Kind
    public let isBinary: Bool
    public let added: Int
    public let deleted: Int

    public init(path: String, oldPath: String? = nil, change: Kind, isBinary: Bool = false, added: Int, deleted: Int) {
        self.path = path
        self.oldPath = oldPath
        self.change = change
        self.isBinary = isBinary
        self.added = added
        self.deleted = deleted
    }
}

public struct DiffTotals: Equatable, Sendable {
    public let files: [FileChange]
    public let added: Int
    public let deleted: Int

    public init(files: [FileChange]) {
        self.files = files
        added = files.reduce(0) { $0 + $1.added }
        deleted = files.reduce(0) { $0 + $1.deleted }
    }
}

public struct DiffLine: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case context, added, deleted
        /// "\ No newline at end of file"
        case noNewline
    }

    public let kind: Kind
    public let text: String
    public let oldLine: Int?
    public let newLine: Int?

    public init(kind: Kind, text: String, oldLine: Int?, newLine: Int?) {
        self.kind = kind
        self.text = text
        self.oldLine = oldLine
        self.newLine = newLine
    }
}

public struct DiffHunk: Equatable, Sendable {
    /// The whole `@@ ... @@` line.
    public let header: String
    public let oldStart: Int
    public let oldCount: Int
    public let newStart: Int
    public let newCount: Int
    public let lines: [DiffLine]

    public init(header: String, oldStart: Int, oldCount: Int, newStart: Int, newCount: Int, lines: [DiffLine]) {
        self.header = header
        self.oldStart = oldStart
        self.oldCount = oldCount
        self.newStart = newStart
        self.newCount = newCount
        self.lines = lines
    }
}

public struct FileDiff: Equatable, Sendable {
    public let change: FileChange
    public let hunks: [DiffHunk]
    /// True when lines were cut by the line cap or the output cap.
    public let truncated: Bool

    public init(change: FileChange, hunks: [DiffHunk], truncated: Bool) {
        self.change = change
        self.hunks = hunks
        self.truncated = truncated
    }
}
