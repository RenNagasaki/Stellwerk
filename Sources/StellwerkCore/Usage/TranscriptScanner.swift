import Foundation
import Synchronization

/// Identity of a regular file: a different device or inode means the file was replaced.
public struct TranscriptFileIdentity: Equatable, Sendable {
    public let device: UInt64
    public let inode: UInt64
    public let size: UInt64

    public init(device: UInt64, inode: UInt64, size: UInt64) {
        self.device = device
        self.inode = inode
        self.size = size
    }
}

/// Read-only access to transcript files.
public protocol TranscriptFiles: Sendable {
    /// Nil unless `path` is a regular `.jsonl` file (no link, FIFO or device).
    func identity(of path: String) -> TranscriptFileIdentity?
    /// Up to `maxBytes` from `offset`; nil when the file cannot be read as a regular file or is no longer the
    /// file `identity` names (same device and inode).
    func read(_ path: String, identity: TranscriptFileIdentity, from offset: UInt64, maxBytes: Int) -> Data?
    /// Names of the entries of `directory`; empty when it is missing or unreadable.
    func names(in directory: String) -> [String]
}

/// Follows the transcripts of one conversation: the main file and every `agent-*.jsonl` in its `subagents`
/// folder. Each scan reads only what was appended since the previous one. One scan at a time per instance.
public final class TranscriptScanner: Sendable {
    public static let chunkBytes = 1 << 20

    private struct FileState {
        var identity: TranscriptFileIdentity
        var offset: UInt64
        var reader: TranscriptUsageReader
    }

    private struct State {
        var path: String?
        var main: FileState?
        var subagents: [String: FileState] = [:]
    }

    private let files: TranscriptFiles
    private let maxLineBytes: Int
    private let state = Mutex(State())

    public init(files: TranscriptFiles, maxLineBytes: Int = TranscriptUsageReader.defaultMaxLineBytes) {
        self.files = files
        self.maxLineBytes = maxLineBytes
    }

    /// Usage of the conversation at `transcriptPath`; nil until one of its files held usage. A new path starts over.
    public func scan(transcriptPath: String) -> ConversationUsage? {
        state.withLock { state in
            if state.path != transcriptPath {
                state = State(path: transcriptPath)
            }
            guard transcriptPath.hasSuffix(".jsonl") else { return nil }
            state.main = advance(state.main, path: transcriptPath)
            let folder = String(transcriptPath.dropLast(".jsonl".count)) + "/subagents"
            for name in files.names(in: folder) where name.hasPrefix("agent-") && name.hasSuffix(".jsonl") {
                state.subagents[name] = advance(state.subagents[name], path: folder + "/" + name)
            }
            return Self.usage(of: state)
        }
    }

    private func advance(_ previous: FileState?, path: String) -> FileState? {
        guard let identity = files.identity(of: path) else { return previous }
        var current = previous ?? FileState(identity: identity, offset: 0, reader: TranscriptUsageReader(maxLineBytes: maxLineBytes))
        if current.identity.device != identity.device || current.identity.inode != identity.inode
            || identity.size < current.offset {
            current = FileState(identity: identity, offset: 0, reader: TranscriptUsageReader(maxLineBytes: maxLineBytes))
        }
        current.identity = identity
        while current.offset < identity.size {
            guard let data = files.read(path, identity: identity, from: current.offset, maxBytes: Self.chunkBytes),
                  !data.isEmpty
            else { break }
            current.reader.consume(data)
            current.offset += UInt64(data.count)
        }
        return current
    }

    private static func usage(of state: State) -> ConversationUsage? {
        let mainUsages = state.main?.reader.usages ?? [:]
        var subagentUsages: [String: TokenUsage] = [:]
        var count = 0
        for file in state.subagents.values where file.reader.hasData {
            count += 1
            for (id, usage) in file.reader.usages where mainUsages[id] == nil {
                subagentUsages[id] = usage
            }
        }
        guard !mainUsages.isEmpty || count > 0 else { return nil }
        return ConversationUsage(
            main: mainUsages.values.reduce(.zero, +),
            subagents: subagentUsages.values.reduce(.zero, +),
            subagentCount: count
        )
    }
}

/// The real file system: `lstat` decides, files open non-blocking and are checked again after opening.
public struct LocalTranscriptFiles: TranscriptFiles {
    public init() {}

    public func identity(of path: String) -> TranscriptFileIdentity? {
        guard path.hasSuffix(".jsonl") else { return nil }
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        return TranscriptFileIdentity(device: UInt64(info.st_dev), inode: UInt64(info.st_ino), size: UInt64(info.st_size))
    }

    public func read(_ path: String, identity: TranscriptFileIdentity, from offset: UInt64, maxBytes: Int) -> Data? {
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              UInt64(info.st_dev) == identity.device, UInt64(info.st_ino) == identity.inode
        else { return nil }
        var buffer = Data(count: maxBytes)
        let count = buffer.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, maxBytes, off_t(offset)) }
        guard count >= 0 else { return nil }
        return buffer.prefix(count)
    }

    public func names(in directory: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []).sorted()
    }
}
