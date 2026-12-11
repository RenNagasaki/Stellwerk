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
        groups: [SessionGroup(id: g1, name: "Backend", color: .palette(.violet))],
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

private func sampleStateV2() -> WorkspaceState {
    var state = sampleState()
    state.groups.append(SessionGroup(
        id: WorkspaceFixtures.groupID(2), name: "Shop", color: .palette(.green),
        origin: .folder(path: "/work/clients/shop", repoCount: 3, customName: true)
    ))
    state.groups.append(SessionGroup(
        id: WorkspaceFixtures.groupID(3), name: "Old", color: .palette(.red), origin: .manual(formerFolder: "/work/old")
    ))
    state.layouts.append(SavedLayout(id: WorkspaceFixtures.layoutID(3), name: "Loose", source: .independent))
    state.settings = AppSettings(
        mainFolder: "/work",
        independentRoot: "/scratch/sessions",
        groupMode: .fromFolders,
        groupNameMode: .wholePath,
        notifications: NotificationSettings(waiting: false, done: true, error: false, limit: true, sound: false,
                                            autoResume: true),
        showTokens: false,
        showCost: true,
        sidebarHistory: SidebarHistorySettings(show: false, period: .thirtyDays),
        acceptFirstClick: false,
        waitingPulse: WaitingPulseSettings(mode: .once, interval: .thirty, afterSelection: .pulseAgain)
    )
    state.knownProjects = [
        KnownProject(path: "/work/clients/shop/api", group: .group(WorkspaceFixtures.groupID(2)),
                     lastUsed: Date(timeIntervalSince1970: 1_800_000_100)),
        KnownProject(path: "/work/tool", group: .noGroup, lastUsed: Date(timeIntervalSince1970: 1_800_000_050)),
        KnownProject(path: "/work/misc", group: .unset, lastUsed: Date(timeIntervalSince1970: 1_800_000_000)),
    ]
    state.lastFolder = "/work/clients"
    return state
}

/// A workspace.json as M2 (version 1) wrote it.
private let recordedV1 = """
{
  "activeLayoutID" : "10000000-0000-4000-8000-000000000001",
  "arrangement" : "sideBySide",
  "groups" : [
    {
      "color" : "violet",
      "id" : "00000000-0000-4000-8000-000000000001",
      "name" : "Backend"
    }
  ],
  "layouts" : [
    {
      "columns" : 4,
      "equalWidths" : false,
      "id" : "10000000-0000-4000-8000-000000000001",
      "name" : "Backend 4",
      "rows" : 2,
      "source" : {
        "group" : "00000000-0000-4000-8000-000000000001",
        "kind" : "group"
      }
    },
    {
      "columns" : 3,
      "equalWidths" : true,
      "id" : "10000000-0000-4000-8000-000000000002",
      "name" : "Waiting",
      "rows" : 1,
      "source" : {
        "kind" : "waitingOnly"
      }
    }
  ],
  "leftCollapsed" : true,
  "overviewGrouping" : "projects",
  "rightCollapsed" : true,
  "sortMode" : "status",
  "version" : 1
}
"""

/// A workspace.json as M3 and M4 (version 2) write it, keys in another order.
private let recordedV2 = """
{"version":2,"arrangement":"tabs","sortMode":"groups","overviewGrouping":"groups",
 "leftCollapsed":false,"rightCollapsed":false,"activeLayoutID":"10000000-0000-4000-8000-000000000001",
 "groups":[{"id":"00000000-0000-4000-8000-000000000001","name":"Shop","color":"green",
            "origin":{"kind":"folder","path":"/work/clients/shop","repoCount":3,"customName":true}}],
 "layouts":[{"id":"10000000-0000-4000-8000-000000000001","name":"Shop","columns":2,"rows":1,"equalWidths":true,
             "source":{"kind":"group","group":"00000000-0000-4000-8000-000000000001"}}],
 "settings":{"mainFolder":"/work","groupMode":"fromFolders","groupNameMode":"folderName","showTokens":true,
             "showCost":false,"notifications":{"waiting":true,"done":true,"error":true,"limit":true,"sound":false,
                                               "autoResume":true}},
 "knownProjects":[{"path":"/work/clients/shop/api","lastUsed":821692900,
                   "group":{"kind":"group","group":"00000000-0000-4000-8000-000000000001"}}],
 "lastFolder":"/work/clients"}
"""

@Suite struct WorkspaceStoreTests {
    @Test func recordedV2FileRoundTripsToEqualJSON() throws {
        #expect(WorkspaceState.currentVersion == 2)
        let dir = try TempDirectory()
        try dir.write(recordedV2)
        let s = store(dir)
        try s.save(s.load())
        let written = try #require(JSONSerialization.jsonObject(with: Data(try dir.read().utf8)) as? NSDictionary)
        let recorded = try #require(JSONSerialization.jsonObject(with: Data(recordedV2.utf8)) as? [String: Any])
        var settings = try #require(recorded["settings"] as? [String: Any])
        settings["terminalTint"] = TerminalTint.defaultStrength
        settings["designOpening"] = "window"
        settings["sidebarHistory"] = ["show": true, "period": "sevenDays"]
        settings["acceptFirstClick"] = true
        settings["waitingPulse"] = ["mode": "repeating", "interval": 10, "afterSelection": "acknowledge"]
        var expected = recorded
        expected["settings"] = settings
        #expect(written == expected as NSDictionary)
    }

    @Test func recordedPaletteNamesLoadUnchangedAndInvalidColoursReadAsBlue() throws {
        let names = PaletteColor.allCases.map(\.rawValue)
        let invalid = ["\"teal\"", "\"#12\"", "\"#12AB3G\"", "42"]
        let entries = names.map { "\"\($0)\"" } + invalid + ["\"#12ab34\"", "\"#7db3ff\""]
        let groups = entries.enumerated().map { index, color in
            #"{"id":"00000000-0000-4000-8000-0000000000\#(String(format: "%02d", index + 10))","name":"G","color":\#(color)}"#
        }
        let dir = try TempDirectory()
        try dir.write(#"{"version":2,"groups":[\#(groups.joined(separator: ","))]}"#)
        let colors = store(dir).load().groups.map(\.color)
        #expect(colors == PaletteColor.allCases.map { GroupColor.palette($0) }
            + Array(repeating: .palette(.blue), count: invalid.count)
            + [.custom(rgb: 0x12AB34), .palette(.blue)])
    }

    @Test func customColourRoundTripsThroughTheStore() throws {
        let dir = try TempDirectory()
        let state = WorkspaceState(groups: [SessionGroup(id: g1, name: "Mine", color: .custom(rgb: 0x12AB34))])
        try store(dir).save(state)
        #expect(try dir.read().contains("\"color\" : \"#12AB34\""))
        #expect(store(dir).load() == state)
    }

    @Test(arguments: [
        ("0.9", TerminalTint.maxStrength),
        ("-1", 0),
        ("0.1", 0.1),
        (#""strong""#, TerminalTint.defaultStrength),
    ])
    func terminalTintDecodesClamped(json: String, expected: Double) throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"terminalTint":\#(json)}"#.utf8))
        #expect(settings.terminalTint == expected)
    }

    @Test func missingTerminalTintIsTheDefault() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(settings.terminalTint == TerminalTint.defaultStrength)
        #expect(AppSettings().terminalTint == TerminalTint.defaultStrength)
        #expect(AppSettings(terminalTint: .nan).terminalTint == TerminalTint.defaultStrength)
    }

    @Test func missingSidebarHistoryShowsSevenDays() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(settings.sidebarHistory == SidebarHistorySettings(show: true, period: .sevenDays))
        #expect(AppSettings().sidebarHistory == SidebarHistorySettings(show: true, period: .sevenDays))
    }

    @Test(arguments: [
        (#"{"show":false,"period":"fortnight"}"#, SidebarHistorySettings(show: false, period: .sevenDays)),
        (#"{"period":"today"}"#, SidebarHistorySettings(show: true, period: .today)),
        (#"{"show":"yes","period":"all"}"#, SidebarHistorySettings(show: true, period: .all)),
        (#"{"show":false,"period":3}"#, SidebarHistorySettings(show: false, period: .sevenDays)),
        (#""off""#, SidebarHistorySettings(show: true, period: .sevenDays)),
    ])
    func sidebarHistoryDecodesLeniently(json: String, expected: SidebarHistorySettings) throws {
        let data = Data(#"{"showCost":true,"sidebarHistory":\#(json)}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(settings.sidebarHistory == expected)
        #expect(settings.showCost)
    }

    @Test(arguments: [
        ("{}", true),
        (#"{"acceptFirstClick":false}"#, false),
        (#"{"acceptFirstClick":true}"#, true),
        (#"{"acceptFirstClick":"no","showCost":true}"#, true),
        (#"{"acceptFirstClick":0}"#, true),
    ])
    func acceptFirstClickDecodesLeniently(json: String, expected: Bool) throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.acceptFirstClick == expected)
        #expect(AppSettings().acceptFirstClick)
    }

    @Test(arguments: [
        ("{}", WaitingPulseSettings(mode: .repeating, interval: .ten, afterSelection: .acknowledge)),
        (#"{"waitingPulse":{}}"#, WaitingPulseSettings(mode: .repeating, interval: .ten, afterSelection: .acknowledge)),
        (#"{"waitingPulse":{"mode":"blink","interval":7,"afterSelection":1}}"#,
         WaitingPulseSettings(mode: .repeating, interval: .ten, afterSelection: .acknowledge)),
        (#"{"waitingPulse":{"mode":"off","interval":"30"}}"#,
         WaitingPulseSettings(mode: .off, interval: .ten, afterSelection: .acknowledge)),
        (#"{"waitingPulse":{"mode":"once","interval":5,"afterSelection":"pulseAgain"}}"#,
         WaitingPulseSettings(mode: .once, interval: .five, afterSelection: .pulseAgain)),
        (#"{"waitingPulse":"loud","showCost":true}"#,
         WaitingPulseSettings(mode: .repeating, interval: .ten, afterSelection: .acknowledge)),
    ])
    func waitingPulseDecodesLeniently(json: String, expected: WaitingPulseSettings) throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.waitingPulse == expected)
    }

    @Test func acceptFirstClickOffRoundTrips() throws {
        let settings = AppSettings(acceptFirstClick: false)
        let json = try #require(String(data: try JSONEncoder().encode(settings), encoding: .utf8))
        #expect(json.contains(#""acceptFirstClick":false"#))
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8)) == settings)
    }

    @Test(arguments: SidebarHistoryPeriod.allCases)
    func sidebarHistoryRoundTrips(period: SidebarHistoryPeriod) throws {
        let settings = AppSettings(sidebarHistory: SidebarHistorySettings(show: false, period: period))
        let json = try #require(String(data: try JSONEncoder().encode(settings), encoding: .utf8))
        #expect(json.contains(#""period":"\#(period.rawValue)""#))
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8)) == settings)
    }

    @Test func roundTrip() throws {
        let dir = try TempDirectory()
        try store(dir).save(sampleState())
        #expect(store(dir).load() == sampleState())
        #expect(try dir.read().contains("\"version\" : 2"))
    }

    @Test func roundTripOfEveryV2Field() throws {
        let dir = try TempDirectory()
        try store(dir).save(sampleStateV2())
        let loaded = store(dir).load()
        #expect(loaded == sampleStateV2())
        #expect(loaded.settings.notifications.autoResume)
        #expect(loaded.groups.map(\.origin) == [
            .plain, .folder(path: "/work/clients/shop", repoCount: 3, customName: true), .manual(formerFolder: "/work/old"),
        ])
    }

    @Test func recordedV1FileLoadsWithDefaultsAndSavesAsV2() throws {
        let dir = try TempDirectory()
        try dir.write(recordedV1)
        let s = store(dir)
        let loaded = s.load()
        #expect(loaded == sampleState())
        #expect(loaded.settings == AppSettings())
        #expect(loaded.knownProjects.isEmpty)
        #expect(loaded.lastFolder == nil)
        #expect(loaded.groups.map(\.origin) == [.plain])
        #expect(!s.isReadOnly)
        try s.save(loaded)
        #expect(try dir.read().contains("\"version\" : 2"))
        #expect(store(dir).load() == sampleState())
    }

    @Test func defaultSettingsValues() {
        let settings = AppSettings()
        #expect(settings.mainFolder == nil)
        #expect(settings.groupMode == .manual)
        #expect(settings.groupNameMode == .folderName)
        #expect(settings.notifications == NotificationSettings(waiting: true, done: true, error: true, limit: true,
                                                               sound: true, autoResume: false))
        #expect(settings.showTokens)
        #expect(!settings.showCost)
        let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)
        #expect(settings.resolvedIndependentRoot(home: home).path == "/Users/example/claude-sessions")
        let custom = AppSettings(independentRoot: "/scratch/sessions")
        #expect(custom.resolvedIndependentRoot(home: home).path == "/scratch/sessions")
    }

    @Test func unknownV2EnumValuesAndBrokenEntriesDecodeToDefaults() throws {
        let dir = try TempDirectory()
        try dir.write("""
        {"version":2,
         "groups":[{"id":"00000000-0000-4000-8000-000000000001","name":"A","color":"blue",
                    "origin":{"kind":"folder","repoCount":4}},
                   {"id":"00000000-0000-4000-8000-000000000002","name":"B","color":"blue",
                    "origin":{"kind":"satellite","path":"/work/b"}}],
         "settings":{"mainFolder":"","groupMode":"byMagic","groupNameMode":"emoji","showCost":true,
                     "notifications":{"done":false,"sound":"loud"}},
         "knownProjects":[{"group":{"kind":"none"},"lastUsed":0},
                          {"path":"/work/a","group":{"kind":"favourite"}},
                          {"path":"","group":{"kind":"none"}},
                          {"path":"/work/b","group":{"kind":"group"}},
                          {"path":"/work/a","group":{"kind":"none"}}],
         "lastFolder":""}
        """)
        let state = store(dir).load()
        #expect(state.groups.map(\.origin) == [.plain, .plain])
        #expect(state.settings == AppSettings(notifications: NotificationSettings(done: false), showCost: true))
        #expect(state.knownProjects.map(\.path) == ["/work/a", "/work/b"])
        #expect(state.knownProjects.map(\.group) == [.unset, .unset])
        #expect(state.knownProjects[0].lastUsed == Date(timeIntervalSince1970: 0))
        #expect(state.lastFolder == nil)
        #expect(try dir.names() == ["workspace.json"])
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
        let future = #"{"version":3,"groups":[{"id":"00000000-0000-4000-8000-000000000001","name":"X","color":"blue"}]}"#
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
            groups: [SessionGroup(id: g1, name: "Backend", color: .palette(.blue))],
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
