import Foundation
import Synchronization

public protocol WorkspaceStore: Sendable {
    /// True after `load` met a file from a newer app version; `save` then leaves it alone.
    var isReadOnly: Bool { get }
    /// Never fails: a missing, unreadable or newer file yields the defaults.
    func load() -> WorkspaceState
    func save(_ state: WorkspaceState) throws
}

public final class FileWorkspaceStore: WorkspaceStore {
    public static let fileName = "workspace.json"

    public let directory: URL
    private let timeZone: TimeZone
    private let now: @Sendable () -> Date
    private let readOnly = Mutex(false)

    public var fileURL: URL { directory.appendingPathComponent(Self.fileName) }

    /// `now` and `timeZone` stamp the name a broken file is renamed to.
    public init(directory: URL, timeZone: TimeZone = .current, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.timeZone = timeZone
        self.now = now
    }

    /// `~/Library/Application Support/Stellwerk`, the only place the workspace file lives.
    public static func defaultDirectory(fileManager: FileManager = .default) throws -> URL {
        try fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            .appendingPathComponent("Stellwerk", isDirectory: true)
    }

    public var isReadOnly: Bool {
        readOnly.withLock { $0 }
    }

    public func load() -> WorkspaceState {
        readOnly.withLock { $0 = false }
        guard let data = try? Data(contentsOf: fileURL) else {
            // A file that exists but cannot be read is kept untouched rather than overwritten by defaults.
            if FileManager.default.fileExists(atPath: fileURL.path) {
                readOnly.withLock { $0 = true }
            }
            return WorkspaceState()
        }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(VersionHeader.self, from: data) else {
            moveAsideBrokenFile()
            return WorkspaceState()
        }
        if (header.version ?? WorkspaceState.currentVersion) > WorkspaceState.currentVersion {
            readOnly.withLock { $0 = true }
            return WorkspaceState()
        }
        guard let state = try? decoder.decode(WorkspaceState.self, from: data) else {
            moveAsideBrokenFile()
            return WorkspaceState()
        }
        return state
    }

    public func save(_ state: WorkspaceState) throws {
        guard !isReadOnly else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
    }

    private func moveAsideBrokenFile() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let base = "\(Self.fileName).broken-\(formatter.string(from: now()))"
        let fileManager = FileManager.default
        var target = directory.appendingPathComponent(base)
        var suffix = 2
        while fileManager.fileExists(atPath: target.path) {
            target = directory.appendingPathComponent("\(base)-\(suffix)")
            suffix += 1
        }
        if (try? fileManager.moveItem(at: fileURL, to: target)) == nil {
            readOnly.withLock { $0 = true }
        }
    }
}

private struct VersionHeader: Decodable {
    let version: Int?

    private enum CodingKeys: String, CodingKey {
        case version
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try? c.decodeIfPresent(Int.self, forKey: .version)
    }
}
