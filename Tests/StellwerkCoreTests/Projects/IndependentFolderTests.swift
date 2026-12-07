import Foundation
import StellwerkCore
import Testing

struct IndependentFolderTests {
    private let berlin = TimeZone(identifier: "Europe/Berlin")!
    private let utc = TimeZone(identifier: "UTC")!
    // 2026-12-06 23:30 UTC, already 2026-12-07 in Berlin.
    private let lateEvening = Date(timeIntervalSince1970: 1_796_599_800)

    @Test(arguments: [
        ("Mein Mac macht Probleme!", "mein-mac-macht-probleme"),
        ("\u{00DC}ber  Gr\u{00F6}\u{00DF}e", "uber-grosse"),
        ("STRASSE \u{1E9E}", "strasse-ss"),
        ("--Hello...World--", "hello-world"),
        ("Test 2", "test-2"),
        ("Caf\u{00E9} cr\u{00E8}me", "cafe-creme"),
        ("", "session"),
        ("!!!", "session"),
        ("   ", "session"),
    ])
    func slug(name: String, expected: String) {
        #expect(IndependentFolder.slug(name) == expected)
    }

    @Test func slugIsCutToFortyWithoutTrailingDash() {
        let cutAtDash = String(repeating: "a", count: 39) + " bcd"
        let long = String(repeating: "x", count: 45)

        #expect(IndependentFolder.slug(cutAtDash) == String(repeating: "a", count: 39))
        #expect(IndependentFolder.slug(long) == String(repeating: "x", count: 40))
    }

    @Test func dateUsesTheGivenTimeZone() {
        #expect(IndependentFolder.datePrefix(lateEvening, timeZone: berlin) == "2026-12-07")
        #expect(IndependentFolder.datePrefix(lateEvening, timeZone: utc) == "2026-12-06")
    }

    @Test func createsRootAndNumbersCollisions() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        let root = tree.url("a/b/claude-sessions")

        let first = try IndependentFolder.create(root: root, name: "Fix it", date: lateEvening, timeZone: berlin)
        let second = try IndependentFolder.create(root: root, name: "Fix it", date: lateEvening, timeZone: berlin)
        let third = try IndependentFolder.create(root: root, name: "fix  IT!", date: lateEvening, timeZone: berlin)

        #expect(first.path == tree.path("a/b/claude-sessions/2026-12-07-fix-it"))
        #expect(second.path == tree.path("a/b/claude-sessions/2026-12-07-fix-it-2"))
        #expect(third.path == tree.path("a/b/claude-sessions/2026-12-07-fix-it-3"))
        #expect(FileManager.default.fileExists(atPath: third.path))
    }

    @Test func existingFolderOrFileIsNeverReused() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.folder("root/2026-12-06-session")
        try tree.file("root/2026-12-06-session/marker", "keep")
        try tree.file("root/2026-12-06-session-2", "file")

        let created = try IndependentFolder.create(root: tree.url("root"), name: "", date: lateEvening, timeZone: utc)

        #expect(created.path == tree.path("root/2026-12-06-session-3"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: created.path).isEmpty)
        #expect(try String(contentsOf: tree.url("root/2026-12-06-session/marker"), encoding: .utf8) == "keep")
    }

    @Test func rootThatIsAFileThrows() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.file("root", "not a folder")

        #expect(throws: (any Error).self) {
            try IndependentFolder.create(root: tree.url("root"), name: "x", date: lateEvening, timeZone: utc)
        }
    }
}
