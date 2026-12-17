import Foundation
import Testing
@testable import StellwerkCore

private let utc = TimeZone(identifier: "UTC")!
// 2027-01-15 08:00:00 UTC
private let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
private let brokenName = "sessions.json.broken-20270115-080000"

private final class TempDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("stellwerk-sessions-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func write(_ text: String, to name: String = "sessions.json") throws {
        try Data(text.utf8).write(to: url.appendingPathComponent(name))
    }

    func read(_ name: String = "sessions.json") throws -> String {
        try String(contentsOf: url.appendingPathComponent(name), encoding: .utf8)
    }

    func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
    }
}

private func store(_ dir: TempDirectory) -> FileSessionArchiveStore {
    FileSessionArchiveStore(directory: dir.url, timeZone: utc, now: { fixedNow })
}

private func sample() -> SessionArchive {
    SessionArchive(
        history: [HistoryFixtures.record("h1", ended: 1_800_000_000, resume: "r1", snapshot: "s1")],
        restoreOffer: [HistoryFixtures.record("o1", ended: 1_799_000_000, independent: true),
                       HistoryFixtures.record("c1", ended: 1_800_000_100, resume: "r2")]
    )
}

private let storedV1 = """
{"version":1,"history":[{"id":"h1","folder":"/work/shop","name":"Shop","outcome":"stopped",
  "startedAt":821692800,"endedAt":821692900}]}
"""

@Suite struct FileSessionArchiveStoreTests {
    @Test func roundTripThroughTheFile() throws {
        let dir = try TempDirectory()
        let first = store(dir)
        #expect(first.load() == SessionArchive())
        #expect(!first.isReadOnly)
        try first.save(sample())
        #expect(try dir.read().contains("\"version\" : 1"))
        first.close()
        let second = store(dir)
        #expect(second.load() == sample())
    }

    @Test func missingFileGivesAnEmptyArchive() throws {
        let dir = try TempDirectory()
        let s = store(dir)
        #expect(s.load() == SessionArchive())
        #expect(!s.isReadOnly)
        #expect(try dir.names() == ["sessions.lock"])
    }

    @Test func loadCreatesTheDirectory() throws {
        let dir = try TempDirectory()
        let nested = dir.url.appendingPathComponent("Stellwerk", isDirectory: true)
        let s = FileSessionArchiveStore(directory: nested, timeZone: utc, now: { fixedNow })
        #expect(s.load() == SessionArchive())
        try s.save(sample())
        #expect(try FileManager.default.contentsOfDirectory(atPath: nested.path).sorted()
            == ["sessions.json", "sessions.lock"])
    }

    @Test func storedFileLoads() throws {
        let dir = try TempDirectory()
        try dir.write(storedV1)
        let loaded = store(dir).load()
        #expect(loaded.history.map(\.id) == ["h1"])
        #expect(loaded.history[0].outcome == .stopped)
        #expect(loaded.history[0].endedAt == Date(timeIntervalSince1970: 1_800_000_100))
    }

    @Test func brokenFileIsRenamedWithTheStampAndAnEmptyArchiveUsed() throws {
        let dir = try TempDirectory()
        try dir.write("{ not json")
        let s = store(dir)
        #expect(s.load() == SessionArchive())
        #expect(!s.isReadOnly)
        #expect(try dir.names() == [brokenName, "sessions.lock"])
        #expect(try dir.read(brokenName) == "{ not json")
        try s.save(sample())
        #expect(s.load() == sample())
    }

    @Test func wrongListTypeMarksTheFileBroken() throws {
        let dir = try TempDirectory()
        try dir.write(#"{"version":1,"history":"oops"}"#)
        #expect(store(dir).load() == SessionArchive())
        #expect(try dir.names() == [brokenName, "sessions.lock"])
    }

    @Test func newerVersionIsReadOnlyAndNeverOverwritten() throws {
        let dir = try TempDirectory()
        let future = #"{"version":3,"history":[]}"#
        try dir.write(future)
        let s = store(dir)
        #expect(s.load() == SessionArchive())
        #expect(s.isReadOnly)
        try s.save(sample())
        #expect(try dir.read() == future)
        #expect(try dir.names() == ["sessions.json", "sessions.lock"])
    }

    @Test func unreadableFileIsReadOnlyAndNeverOverwritten() throws {
        let dir = try TempDirectory()
        try dir.write(storedV1)
        let file = dir.url.appendingPathComponent("sessions.json").path
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file) }
        let s = store(dir)
        #expect(s.load() == SessionArchive())
        #expect(s.isReadOnly)
        try s.save(sample())
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file)
        #expect(try dir.read() == storedV1)
    }

    @Test func aSecondStoreWhileTheFirstHoldsTheLockIsReadOnlyAndEmpty() throws {
        let dir = try TempDirectory()
        try dir.write(storedV1)
        let first = store(dir)
        #expect(first.load().history.map(\.id) == ["h1"])

        let second = store(dir)
        #expect(second.load() == SessionArchive())
        #expect(second.isReadOnly)
        try second.save(sample())
        #expect(try dir.read() == storedV1)

        first.close()
        #expect(first.isReadOnly)
        try first.save(sample())
        #expect(try dir.read() == storedV1)

        #expect(second.load().history.map(\.id) == ["h1"])
        #expect(!second.isReadOnly)
        try second.save(sample())
        #expect(store(dir).load() == SessionArchive())
        second.close()
        #expect(store(dir).load() == sample())
    }

    @Test func aReleasedStoreFreesTheLock() throws {
        let dir = try TempDirectory()
        do {
            let owner = store(dir)
            _ = owner.load()
            #expect(!owner.isReadOnly)
        }
        let next = store(dir)
        _ = next.load()
        #expect(!next.isReadOnly)
    }

    @Test func saveBeforeLoadWritesNothing() throws {
        let dir = try TempDirectory()
        let s = store(dir)
        #expect(s.isReadOnly)
        try s.save(sample())
        #expect(try dir.names() == [])
    }

    @Test func transientStoreKeepsTheArchiveInMemory() throws {
        let s = TransientSessionArchiveStore()
        #expect(s.load() == SessionArchive())
        #expect(!s.isReadOnly)
        try s.save(sample())
        s.close()
        #expect(s.load() == sample())
    }
}
