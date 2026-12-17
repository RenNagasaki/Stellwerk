import Foundation

/// The folder that carries a project's `.claude/design.json`, and the exclude file that keeps it out of git.
public struct DesignLinkLocation: Equatable, Sendable {
    public let root: String
    /// `<commonDir>/info/exclude`; nil outside git.
    public let excludeFile: String?

    public init(root: String, excludeFile: String?) {
        self.root = ProjectPath.standardize(root)
        self.excludeFile = excludeFile.map(ProjectPath.standardize)
    }

    public var linkFile: String {
        (claudeFolder as NSString).appendingPathComponent(DesignLink.fileName)
    }

    var claudeFolder: String {
        (root as NSString).appendingPathComponent(DesignLink.folderName)
    }
}

public enum DesignLinkProblem: Equatable, Sendable {
    case unreadable
    case notJSON
    case missingURL
    case notArtifactURL
}

public enum DesignLinkState: Equatable, Sendable {
    case none
    case linked(URL)
    case invalid(DesignLinkProblem)
}

public enum DesignLink {
    static let folderName = ".claude"
    static let fileName = "design.json"
    static let excludeLine = ".claude/design.json*"
    static let maxFileSize = 64 * 1024

    /// The link folder for a session folder: the main checkout inside git, the folder itself outside git, nil when
    /// git refused or cannot be used inside a repo. `gitEntryAbove` tells whether a `.git` entry exists at or above
    /// `folder`.
    public static func location(
        folder: String,
        located: GitLocateResult,
        gitEntryAbove: Bool,
        entryExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> DesignLinkLocation? {
        switch located {
        case .repo(let location), .filtersInInfoAttributes(let location):
            return DesignLinkLocation(
                root: root(of: location, entryExists: entryExists),
                excludeFile: (location.commonDir as NSString).appendingPathComponent("info/exclude")
            )
        case .notRepository:
            return DesignLinkLocation(root: folder, excludeFile: nil)
        case .gitUnavailable:
            return gitEntryAbove ? nil : DesignLinkLocation(root: folder, excludeFile: nil)
        case .refused, .gitTooOld:
            return nil
        }
    }

    private static func root(of location: GitLocation, entryExists: (String) -> Bool) -> String {
        let commonDir = ProjectPath.standardize(location.commonDir)
        guard ProjectPath.standardize(location.gitDir) != commonDir else { return location.toplevel }
        // A bare repo has no index; its worktrees have no main checkout to share, so each keeps its own link.
        let hasMainCheckout = (commonDir as NSString).lastPathComponent == ".git"
            && entryExists((commonDir as NSString).appendingPathComponent("index"))
        return hasMainCheckout ? (commonDir as NSString).deletingLastPathComponent : location.toplevel
    }

    /// The URL when the trimmed text matches Stellwerk's artifact link contract, else nil.
    public static func artifactURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let pattern = try? Regex(#"https://claude\.ai/artifact/[A-Za-z0-9_-]+/?(?:[?#].*)?"#),
              (try? pattern.wholeMatch(in: trimmed)) != nil
        else { return nil }
        return URL(string: trimmed)
    }

    public static func read(_ location: DesignLinkLocation) -> DesignLinkState {
        let path = location.linkFile
        var info = stat()
        if lstat(path, &info) != 0 {
            return errno == ENOENT || errno == ENOTDIR ? .none : .invalid(.unreadable)
        }
        guard let data = contents(path) else { return .invalid(.unreadable) }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let fields = object as? [String: Any]
        else { return .invalid(.notJSON) }
        guard let text = fields["url"] as? String else { return .invalid(.missingURL) }
        guard let url = artifactURL(text) else { return .invalid(.notArtifactURL) }
        return .linked(url)
    }

    /// The bytes of a regular file of at most `maxFileSize`, else nil.
    private static func contents(_ path: String) -> Data? {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= maxFileSize else { return nil }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if count == 0 { break }
            data.append(contentsOf: buffer[0..<count])
            if data.count > maxFileSize { return nil }
        }
        return data
    }
}
