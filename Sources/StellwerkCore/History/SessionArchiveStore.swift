import Darwin
import Foundation
import Synchronization

public protocol SessionArchiveStore: Sendable {
    /// True when `save` leaves the file alone: a newer or unreadable file, or another store owns it.
    var isReadOnly: Bool { get }
    /// Never fails: a missing, unreadable, newer or foreign-owned file yields an empty archive.
    func load() -> SessionArchive
    func save(_ archive: SessionArchive) throws
    /// Gives up the ownership of the file; later saves are no-ops.
    func close()
}

/// sessions.json next to workspace.json. One store at a time owns the file through an exclusive `flock` on
/// sessions.lock, taken in `load` and held until `close()` or deinit.
public final class FileSessionArchiveStore: SessionArchiveStore {
    public static let fileName = "sessions.json"
    public static let lockFileName = "sessions.lock"

    public let directory: URL
    private let timeZone: TimeZone
    private let now: @Sendable () -> Date
    private let state = Mutex(State())

    private struct State {
        var lockDescriptor: Int32?
        var fileReadOnly = false
    }

    public var fileURL: URL { directory.appendingPathComponent(Self.fileName) }
    public var lockURL: URL { directory.appendingPathComponent(Self.lockFileName) }

    /// `now` and `timeZone` stamp the name a broken file is renamed to.
    public init(directory: URL, timeZone: TimeZone = .current, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.timeZone = timeZone
        self.now = now
    }

    deinit {
        close()
    }

    public var isReadOnly: Bool {
        state.withLock { $0.lockDescriptor == nil || $0.fileReadOnly }
    }

    public func load() -> SessionArchive {
        let owns = state.withLock { state -> Bool in
            state.fileReadOnly = false
            if state.lockDescriptor == nil {
                state.lockDescriptor = acquireLock()
            }
            return state.lockDescriptor != nil
        }
        guard owns else { return SessionArchive() }

        guard let data = try? Data(contentsOf: fileURL) else {
            // A file that exists but cannot be read is kept untouched rather than overwritten.
            if FileManager.default.fileExists(atPath: fileURL.path) {
                markFileReadOnly()
            }
            return SessionArchive()
        }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(StoredVersionHeader.self, from: data) else {
            moveAsideBrokenFile()
            return SessionArchive()
        }
        if (header.version ?? SessionArchive.currentVersion) > SessionArchive.currentVersion {
            markFileReadOnly()
            return SessionArchive()
        }
        guard let archive = try? decoder.decode(SessionArchive.self, from: data) else {
            moveAsideBrokenFile()
            return SessionArchive()
        }
        return archive
    }

    public func save(_ archive: SessionArchive) throws {
        guard !isReadOnly else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(archive)
        try data.write(to: fileURL, options: .atomic)
    }

    public func close() {
        state.withLock { state in
            guard let descriptor = state.lockDescriptor else { return }
            flock(descriptor, LOCK_UN)
            Darwin.close(descriptor)
            state.lockDescriptor = nil
        }
    }

    /// A lock held through another descriptor, also one of this process, makes `flock` fail with EWOULDBLOCK.
    private func acquireLock() -> Int32? {
        guard (try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)) != nil
        else { return nil }
        let descriptor = open(lockURL.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { return nil }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            Darwin.close(descriptor)
            return nil
        }
        return descriptor
    }

    private func markFileReadOnly() {
        state.withLock { $0.fileReadOnly = true }
    }

    private func moveAsideBrokenFile() {
        if !StoredFile.moveAsideBroken(fileURL, timeZone: timeZone, now: now()) {
            markFileReadOnly()
        }
    }
}

/// Memory only: for a second app instance and for tests.
public final class TransientSessionArchiveStore: SessionArchiveStore {
    private let archive: Mutex<SessionArchive>

    public init(_ archive: SessionArchive = SessionArchive()) {
        self.archive = Mutex(archive)
    }

    public var isReadOnly: Bool { false }

    public func load() -> SessionArchive {
        archive.withLock { $0 }
    }

    public func save(_ archive: SessionArchive) throws {
        self.archive.withLock { $0 = archive }
    }

    public func close() {}
}
