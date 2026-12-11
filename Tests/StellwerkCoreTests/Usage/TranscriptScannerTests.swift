import Foundation
import Synchronization
import Testing
@testable import StellwerkCore

@Suite struct TranscriptScannerTests {
    private let tree: TempTree
    private let scanner = TranscriptScanner(files: LocalTranscriptFiles())

    init() throws {
        tree = try TempTree()
    }

    private var mainPath: String { tree.path("project/conv.jsonl") }

    private func subagentPath(_ name: String) -> String { tree.path("project/conv/subagents/\(name)") }

    private func write(_ path: String, _ text: String) throws {
        try FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true
        )
        try Data(text.utf8).write(to: URL(fileURLWithPath: path))
    }

    private func append(_ path: String, _ text: String) throws {
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    @Test func mainTranscriptOnly() throws {
        defer { tree.remove() }
        try write(mainPath, TranscriptFixtures.main)
        let usage = scanner.scan(transcriptPath: mainPath)
        #expect(usage == ConversationUsage(main: TranscriptFixtures.mainUsage, subagents: .zero, subagentCount: 0))
        #expect(usage?.combined.total == 159_103)
    }

    @Test func missingMainFileGivesNilUntilItAppears() throws {
        defer { tree.remove() }
        #expect(scanner.scan(transcriptPath: mainPath) == nil)
        try write(mainPath, TranscriptFixtures.main)
        #expect(scanner.scan(transcriptPath: mainPath)?.main == TranscriptFixtures.mainUsage)
    }

    @Test func addsSubagentFilesThatAppearLaterAndIgnoresMeta() throws {
        defer { tree.remove() }
        try write(mainPath, TranscriptFixtures.main)
        _ = scanner.scan(transcriptPath: mainPath)
        try write(subagentPath("agent-a1.jsonl"), TranscriptFixtures.subagent)
        try write(subagentPath("agent-a1.meta.json"), TranscriptFixtures.assistant("meta", input: 1000))
        let usage = scanner.scan(transcriptPath: mainPath)
        #expect(usage == ConversationUsage(
            main: TranscriptFixtures.mainUsage, subagents: TranscriptFixtures.subagentUsage, subagentCount: 1
        ))
        #expect(usage?.combined.total == 159_103 + 72_290)
    }

    @Test func appendedLinesAddOnlyTheDelta() throws {
        defer { tree.remove() }
        try write(mainPath, TranscriptFixtures.main)
        try write(subagentPath("agent-a1.jsonl"), TranscriptFixtures.subagent)
        _ = scanner.scan(transcriptPath: mainPath)
        try append(mainPath, TranscriptFixtures.assistant("new-main", input: 10, output: 20))
        try append(subagentPath("agent-a1.jsonl"), TranscriptFixtures.assistant("new-sub", cacheRead: 500))
        let usage = scanner.scan(transcriptPath: mainPath)
        #expect(usage?.main == TranscriptFixtures.mainUsage + TokenUsage(input: 10, output: 20, cacheWrite: 0, cacheRead: 0))
        #expect(usage?.subagents == TranscriptFixtures.subagentUsage + TokenUsage(input: 1, output: 1, cacheWrite: 0, cacheRead: 500))
    }

    @Test func aTruncatedFileIsCountedAgain() throws {
        defer { tree.remove() }
        try write(mainPath, TranscriptFixtures.main)
        _ = scanner.scan(transcriptPath: mainPath)
        try write(mainPath, TranscriptFixtures.assistant("only", input: 3))
        #expect(scanner.scan(transcriptPath: mainPath)?.main == TokenUsage(input: 3, output: 1, cacheWrite: 0, cacheRead: 0))
    }

    @Test func aReplacedFileIsCountedAgain() throws {
        defer { tree.remove() }
        try write(mainPath, TranscriptFixtures.assistant("old", input: 3))
        _ = scanner.scan(transcriptPath: mainPath)
        let replacement = tree.path("project/replacement.jsonl")
        try write(replacement, TranscriptFixtures.assistant("new", input: 4) + TranscriptFixtures.assistant("next", input: 5))
        _ = try FileManager.default.replaceItemAt(URL(fileURLWithPath: mainPath), withItemAt: URL(fileURLWithPath: replacement))
        #expect(scanner.scan(transcriptPath: mainPath)?.main == TokenUsage(input: 9, output: 2, cacheWrite: 0, cacheRead: 0))
    }

    @Test func aNewPathStartsOver() throws {
        defer { tree.remove() }
        try write(mainPath, TranscriptFixtures.main)
        try write(subagentPath("agent-a1.jsonl"), TranscriptFixtures.subagent)
        _ = scanner.scan(transcriptPath: mainPath)
        let cleared = tree.path("project/cleared.jsonl")
        #expect(scanner.scan(transcriptPath: cleared) == nil)
        try write(cleared, TranscriptFixtures.assistant("after-clear", input: 2))
        #expect(scanner.scan(transcriptPath: cleared) == ConversationUsage(
            main: TokenUsage(input: 2, output: 1, cacheWrite: 0, cacheRead: 0), subagents: .zero, subagentCount: 0
        ))
    }

    @Test func aFifoIsNeverRead() throws {
        defer { tree.remove() }
        try tree.folder("project")
        #expect(mkfifo(mainPath, 0o600) == 0)
        #expect(scanner.scan(transcriptPath: mainPath) == nil)
    }

    @Test func aLinkIsNeverRead() throws {
        defer { tree.remove() }
        let target = tree.path("elsewhere/real.jsonl")
        try write(target, TranscriptFixtures.main)
        try tree.folder("project")
        let link = mainPath
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: target)
        #expect(scanner.scan(transcriptPath: link) == nil)
    }

    @Test func anUnreadableSubagentFileKeepsTheMainTotals() throws {
        defer { tree.remove() }
        try write(mainPath, TranscriptFixtures.main)
        let locked = subagentPath("agent-a1.jsonl")
        try write(locked, TranscriptFixtures.subagent)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked) }
        #expect(scanner.scan(transcriptPath: mainPath) == ConversationUsage(
            main: TranscriptFixtures.mainUsage, subagents: .zero, subagentCount: 0
        ))
    }

    @Test func anIdInMainAndSubagentFileCountsOnce() throws {
        defer { tree.remove() }
        try write(mainPath, TranscriptFixtures.assistant("shared", input: 5))
        try write(subagentPath("agent-a1.jsonl"), TranscriptFixtures.assistant("shared", input: 5) + TranscriptFixtures.assistant("own", input: 7))
        let usage = scanner.scan(transcriptPath: mainPath)
        #expect(usage?.combined == TokenUsage(input: 12, output: 2, cacheWrite: 0, cacheRead: 0))
    }

    @Test func aFileLargerThanOneChunkIsReadWhole() throws {
        defer { tree.remove() }
        let filler = "{\"type\":\"user\",\"message\":{\"content\":\"" + String(repeating: "y", count: 2 * TranscriptScanner.chunkBytes) + "\"}}\n"
        try write(mainPath, TranscriptFixtures.assistant("first", input: 1) + filler + TranscriptFixtures.assistant("last", input: 2))
        #expect(scanner.scan(transcriptPath: mainPath)?.main == TokenUsage(input: 3, output: 2, cacheWrite: 0, cacheRead: 0))
    }
}

/// The real file system, recording the offset of every read.
final class OffsetRecordingFiles: TranscriptFiles {
    private let real = LocalTranscriptFiles()
    private let offsets = Mutex<[UInt64]>([])

    var readOffsets: [UInt64] { offsets.withLock { $0 } }

    func identity(of path: String) -> TranscriptFileIdentity? { real.identity(of: path) }

    func read(_ path: String, identity: TranscriptFileIdentity, from offset: UInt64, maxBytes: Int) -> Data? {
        offsets.withLock { $0.append(offset) }
        return real.read(path, identity: identity, from: offset, maxBytes: maxBytes)
    }

    func names(in directory: String) -> [String] { real.names(in: directory) }
}

@Suite struct TranscriptScannerOffsetTests {
    @Test func aRescanReadsOnlyFromTheEndOfThePreviousRead() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        let path = tree.path("conv.jsonl")
        let first = TranscriptFixtures.assistant("a", input: 2)
        try tree.file("conv.jsonl", first)
        let files = OffsetRecordingFiles()
        let scanner = TranscriptScanner(files: files)
        _ = scanner.scan(transcriptPath: path)
        #expect(files.readOffsets == [0])
        _ = scanner.scan(transcriptPath: path)
        #expect(files.readOffsets == [0])
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(TranscriptFixtures.assistant("b", input: 3).utf8))
        try handle.close()
        let usage = scanner.scan(transcriptPath: path)
        #expect(files.readOffsets == [0, UInt64(first.utf8.count)])
        #expect(usage?.main == TokenUsage(input: 5, output: 2, cacheWrite: 0, cacheRead: 0))
    }
}

@Suite struct StatusLineTranscriptPathTests {
    // Shape recorded from Claude Code 2.1.340, paths anonymized.
    @Test func decodesTheTranscriptPath() throws {
        let json = """
        {"session_id":"00000009-0000-4000-8000-000000000009",
         "transcript_path":"/Users/example/.claude/projects/-Users-example-demo/00000009-0000-4000-8000-000000000009.jsonl",
         "cwd":"/Users/example/demo","model":{"id":"claude-haiku-5-5","display_name":"Haiku 5.5"},"version":"2.1.340",
         "cost":{"total_cost_usd":0.0152},"context_window":{"total_input_tokens":53990,"total_output_tokens":534}}
        """
        let snapshot = try StatusLineSnapshot.decode(Data(json.utf8))
        #expect(snapshot.transcriptPath
            == "/Users/example/.claude/projects/-Users-example-demo/00000009-0000-4000-8000-000000000009.jsonl")
    }

    @Test func aMissingTranscriptPathIsNil() throws {
        let snapshot = try StatusLineSnapshot.decode(Data(#"{"session_id":"s"}"#.utf8))
        #expect(snapshot.transcriptPath == nil)
    }
}
