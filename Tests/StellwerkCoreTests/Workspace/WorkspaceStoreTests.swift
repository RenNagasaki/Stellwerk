import Foundation
import Testing
@testable import StellwerkCore

private let g1 = WorkspaceFixtures.groupID(1)
private let l1 = WorkspaceFixtures.layoutID(1)
private let utc = TimeZone(identifier: "UTC")!
// 2027-01-15 08:00:00 UTC
private let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
private let brokenName = "workspace.json.broken-20270115-080000"

private final class TempDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("stellwerk-workspace-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func write(_ text: String, to name: String = "workspace.json") throws {
        try Data(text.utf8).write(to: url.appendingPathComponent(name))
    }

    func read(_ name: String = "workspace.json") throws -> String {
        try String(contentsOf: url.appendingPathComponent(name), encoding: .utf8)
    }

    func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
    }
}

private func store(_ dir: TempDirectory) -> FileWorkspaceStore {
    FileWorkspaceStore(directory: dir.url, timeZone: utc, now: { fixedNow })
}

private func sampleState() -> WorkspaceState {
    WorkspaceState(
        groups: [SessionGroup(id: g1, name: "Backend", color: .violet)],
        layouts: [SavedLayout(id: l1, name: "Backend 4", source: .group(g1), columns: 4, rows: 2, equalWidths: false),
                  SavedLayout(id: WorkspaceFixtures.layoutID(2), name: "Waiting", source: .waitingOnly, columns: 3)],
        activeLayoutID: l1,
        arrangement: .sideBySide,
        sortMode: .status,
        overviewGrouping: .projects,
        leftCollapsed: true,
        rightCollapsed: true
    )
}

@Suite struct WorkspaceStoreTests {
    @Test func roundTrip() throws {
        let dir = try TempDirectory()
        try store(dir).save(sampleState())
        #expect(store(dir).load() == sampleState())
        #expect(try dir.read().contains("\"version\" : 1"))
    }

    @Test func saveCreatesTheDirectory() throws {
        let dir = try TempDirectory()
        let nested = dir.url.appendingPathComponent("Stellwerk", isDirectory: true)
        let s = FileWorkspaceStore(directory: nested, timeZone: utc, now: { fixedNow })
        try s.save(sampleState())
        #expect(FileManager.default.fileExists(atPath: nested.appendingPathComponent("workspace.json").path))
        #expect(s.load() == sampleState())
    }

    @Test func missingFileGivesDefaults() throws {
        let dir = try TempDirectory()
        let s = store(dir)
        #expect(s.load() == WorkspaceState())
        #expect(!s.isReadOnly)
        #expect(try dir.names().isEmpty)
    }

    @Test func brokenFileIsRenamedWithItsBytesAndDefaultsUsed() throws {
        let dir = try TempDirectory()
        try dir.write("{ not json")
        let s = store(dir)
        #expect(s.load() == WorkspaceState())
        #expect(try dir.names() == [brokenName])
        #expect(try dir.read(brokenName) == "{ not json")
        try s.save(sampleState())
        #expect(s.load() == sampleState())
    }

    @Test func wrongTypeMarksTheFileBroken() throws {
        let dir = try TempDirectory()
        try dir.write(#"{"version":1,"groups":"oops"}"#)
        #expect(store(dir).load() == WorkspaceState())
        #expect(try dir.names() == [brokenName])
    }

    @Test func brokenFileNameCollisionGetsASuffix() throws {
        let dir = try TempDirectory()
        try dir.write("first", to: brokenName)
        try dir.write("second", to: brokenName + "-2")
        try dir.write("[1, 2")
        #expect(store(dir).load() == WorkspaceState())
        #expect(try dir.names() == [brokenName, brokenName + "-2", brokenName + "-3"])
        #expect(try dir.read(brokenName + "-3") == "[1, 2")
        #expect(try dir.read(brokenName) == "first")
    }

    @Test func unreadableFileIsNeverOverwritten() throws {
        let dir = try TempDirectory()
        try dir.write(#"{"version":1}"#)
        let file = dir.url.appendingPathComponent("workspace.json").path
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file) }
        let s = store(dir)
        #expect(s.load() == WorkspaceState())
        #expect(s.isReadOnly)
        try s.save(sampleState())
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file)
        #expect(try dir.read() == #"{"version":1}"#)
        #expect(try dir.names() == ["workspace.json"])
    }

    @Test func brokenFileThatCannotBeMovedAsideIsNeverOverwritten() throws {
        let dir = try TempDirectory()
        try dir.write("{ not json")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.url.path) }
        let s = store(dir)
        #expect(s.load() == WorkspaceState())
        #expect(s.isReadOnly)
        try s.save(sampleState())
        #expect(try dir.read() == "{ not json")
    }

    @Test func higherVersionIsReadAsDefaultsAndNeverOverwritten() throws {
        let dir = try TempDirectory()
        let future = #"{"version":2,"groups":[{"id":"00000000-0000-4000-8000-000000000001","name":"X","color":"blue"}]}"#
        try dir.write(future)
        let s = store(dir)
        #expect(s.load() == WorkspaceState())
        #expect(s.isReadOnly)
        try s.save(sampleState())
        #expect(try dir.read() == future)
        #expect(try dir.names() == ["workspace.json"])
    }

    @Test func unknownEnumValuesFallBackToDefaults() throws {
        let dir = try TempDirectory()
        try dir.write("""
        {"version":1,
         "groups":[{"id":"00000000-0000-4000-8000-000000000001","name":"Backend","color":"magenta"}],
         "layouts":[{"id":"10000000-0000-4000-8000-000000000001","name":"L","source":{"kind":"favourites"},
                     "columns":3,"rows":1,"equalWidths":true}],
         "activeLayoutID":"10000000-0000-4000-8000-000000000001",
         "arrangement":"carousel","sortMode":"alphabet","overviewGrouping":"colour",
         "leftCollapsed":true}
        """)
        let state = store(dir).load()
        #expect(state == WorkspaceState(
            groups: [SessionGroup(id: g1, name: "Backend", color: .blue)],
            layouts: [SavedLayout(id: l1, name: "L", source: .allOpen, columns: 3, rows: 1)],
            activeLayoutID: l1,
            leftCollapsed: true
        ))
        #expect(try dir.names() == ["workspace.json"])
    }

    @Test func unknownActiveLayoutIDBecomesNil() throws {
        let dir = try TempDirectory()
        try dir.write("""
        {"version":1,"layouts":[{"id":"10000000-0000-4000-8000-000000000001","name":"L"}],
         "activeLayoutID":"10000000-0000-4000-8000-000000000099","arrangement":"overview"}
        """)
        let state = store(dir).load()
        #expect(state.activeLayoutID == nil)
        #expect(state.arrangement == .overview)
        #expect(state.layouts == [SavedLayout(id: l1, name: "L")])
    }

    @Test func missingKeysUseDefaults() throws {
        let dir = try TempDirectory()
        try dir.write("{}")
        let s = store(dir)
        #expect(s.load() == WorkspaceState())
        #expect(!s.isReadOnly)
    }

    @Test func layoutOnAMissingGroupDecodesAsAllOpen() throws {
        let dir = try TempDirectory()
        try dir.write("""
        {"version":1,"layouts":[{"id":"10000000-0000-4000-8000-000000000001","name":"L",
          "source":{"kind":"group","group":"00000000-0000-4000-8000-000000000042"},"columns":20,"rows":3}]}
        """)
        let state = store(dir).load()
        #expect(state.layouts == [SavedLayout(id: l1, name: "L", source: .allOpen, columns: 12, rows: 1)])
    }
}
