import Foundation
import StellwerkCore
import Testing

@Suite struct DesignLinkWriterTests {
    private static let link = "https://claude.ai/artifact/abc"
    private static let bytes = #"{"url": "https://claude.ai/artifact/abc"}"# + "\n"

    private final class Repo {
        let fixture: GitFixture
        let location: DesignLinkLocation

        init() throws {
            fixture = try GitFixture()
            try fixture.initRepo("app")
            try fixture.write("app/a.txt", "a\n")
            try fixture.commitAll("app")
            location = DesignLinkLocation(
                root: fixture.path("app"), excludeFile: fixture.path("app/.git/info/exclude")
            )
        }

        func text(_ relative: String) throws -> String {
            try String(contentsOfFile: fixture.path(relative), encoding: .utf8)
        }

        func exists(_ relative: String) -> Bool {
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: fixture.path(relative), isDirectory: &isDirectory)
                || (try? FileManager.default.destinationOfSymbolicLink(atPath: fixture.path(relative))) != nil
        }
    }

    @Test func writesExactBytesAndOneExcludeLine() throws {
        let repo = try Repo()
        try repo.fixture.write("app/.git/info/exclude", "# own\n")

        let result = DesignLinkWriter.write(Self.link, to: repo.location)

        #expect(result == .written(try #require(URL(string: Self.link))))
        #expect(try repo.text("app/.claude/design.json") == Self.bytes)
        #expect(try repo.text("app/.git/info/exclude") == "# own\n.claude/design.json*\n")
        #expect(try repo.fixture.git(["status", "--porcelain", "--untracked-files=all"], in: "app") == "")
        #expect(DesignLink.read(repo.location) == .linked(try #require(URL(string: Self.link))))
    }

    @Test func trimsTheEnteredText() throws {
        let repo = try Repo()

        #expect(DesignLinkWriter.write("  \(Self.link)\n", to: repo.location)
            == .written(try #require(URL(string: Self.link))))
        #expect(try repo.text("app/.claude/design.json") == Self.bytes)
    }

    @Test func excludeWithoutTrailingNewlineGetsOneFirst() throws {
        let repo = try Repo()
        try repo.fixture.write("app/.git/info/exclude", "*.log")

        _ = DesignLinkWriter.write(Self.link, to: repo.location)

        #expect(try repo.text("app/.git/info/exclude") == "*.log\n.claude/design.json*\n")
    }

    @Test func emptyExcludeGetsJustTheLine() throws {
        let repo = try Repo()
        try repo.fixture.write("app/.git/info/exclude", "")

        _ = DesignLinkWriter.write(Self.link, to: repo.location)

        #expect(try repo.text("app/.git/info/exclude") == ".claude/design.json*\n")
    }

    @Test func missingInfoFolderIsCreated() throws {
        let repo = try Repo()
        try repo.fixture.remove("app/.git/info")

        #expect(DesignLinkWriter.write(Self.link, to: repo.location) == .written(try #require(URL(string: Self.link))))
        #expect(try repo.text("app/.git/info/exclude") == ".claude/design.json*\n")
    }

    @Test func commentedLineDoesNotCount() throws {
        let repo = try Repo()
        try repo.fixture.write("app/.git/info/exclude", "# .claude/design.json*\n")

        _ = DesignLinkWriter.write(Self.link, to: repo.location)

        #expect(try repo.text("app/.git/info/exclude") == "# .claude/design.json*\n.claude/design.json*\n")
    }

    @Test func existingLineWithSurroundingWhitespaceIsNotAddedAgain() throws {
        let repo = try Repo()
        try repo.fixture.write("app/.git/info/exclude", "*.log\n  .claude/design.json*\t\r\nbuild/")

        #expect(DesignLinkWriter.write(Self.link, to: repo.location) == .written(try #require(URL(string: Self.link))))
        #expect(try repo.text("app/.git/info/exclude") == "*.log\n  .claude/design.json*\t\r\nbuild/")
    }

    @Test func excludeLineIsAddedOnceAndALinkIsNeverOverwritten() throws {
        let repo = try Repo()
        try repo.fixture.write("app/.git/info/exclude", "")
        _ = DesignLinkWriter.write(Self.link, to: repo.location)
        try repo.fixture.remove("app/.claude/design.json")

        _ = DesignLinkWriter.write("https://claude.ai/artifact/other", to: repo.location)

        #expect(try repo.text("app/.git/info/exclude") == ".claude/design.json*\n")
        #expect(DesignLinkWriter.write(Self.link, to: repo.location) == .alreadyExists)
        #expect(try repo.text("app/.claude/design.json") == #"{"url": "https://claude.ai/artifact/other"}"# + "\n")
    }

    @Test func existingFileIsLeftUntouched() throws {
        let repo = try Repo()
        try repo.fixture.write("app/.git/info/exclude", "# own\n")
        try repo.fixture.write("app/.claude/design.json", "keep")

        #expect(DesignLinkWriter.write(Self.link, to: repo.location) == .alreadyExists)
        #expect(try repo.text("app/.claude/design.json") == "keep")
        #expect(try repo.text("app/.git/info/exclude") == "# own\n")
    }

    @Test func danglingSymlinkIsLeftUntouched() throws {
        let repo = try Repo()
        try FileManager.default.createDirectory(
            atPath: repo.fixture.path("app/.claude"), withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(
            atPath: repo.fixture.path("app/.claude/design.json"), withDestinationPath: "target.json"
        )

        #expect(DesignLinkWriter.write(Self.link, to: repo.location) == .alreadyExists)
        #expect(!repo.exists("app/.claude/target.json"))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: repo.fixture.path("app/.claude/design.json"))
            == "target.json")
    }

    @Test func claudeAsAFileIsRefused() throws {
        let repo = try Repo()
        try repo.fixture.write("app/.git/info/exclude", "")
        try repo.fixture.write("app/.claude", "file")

        #expect(DesignLinkWriter.write(Self.link, to: repo.location) == .failed(.claudeFolderBlocked))
        #expect(try repo.text("app/.claude") == "file")
        #expect(try repo.text("app/.git/info/exclude") == "")
    }

    @Test func claudeAsASymlinkToAFolderIsRefused() throws {
        let repo = try Repo()
        try FileManager.default.createDirectory(atPath: repo.fixture.path("elsewhere"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: repo.fixture.path("app/.claude"), withDestinationPath: repo.fixture.path("elsewhere")
        )

        #expect(DesignLinkWriter.write(Self.link, to: repo.location) == .failed(.claudeFolderBlocked))
        #expect(try FileManager.default.contentsOfDirectory(atPath: repo.fixture.path("elsewhere")) == [])
    }

    @Test func missingRootIsNotRecreated() throws {
        let fixture = try GitFixture()
        let location = DesignLinkLocation(root: fixture.path("gone/app"), excludeFile: nil)

        #expect(DesignLinkWriter.write(Self.link, to: location) == .failed(.folderMissing))
        #expect(!fixture.exists(fixture.path("gone")))
    }

    @Test func outsideGitOnlyTheLinkFileIsWritten() throws {
        let fixture = try GitFixture()
        try FileManager.default.createDirectory(atPath: fixture.path("notes"), withIntermediateDirectories: true)
        let location = DesignLinkLocation(root: fixture.path("notes"), excludeFile: nil)

        #expect(DesignLinkWriter.write(Self.link, to: location) == .written(try #require(URL(string: Self.link))))
        #expect(try fixture.checksums().keys.sorted() == [".claude/design.json"].map { "notes/" + $0 })
        #expect(try String(contentsOfFile: location.linkFile, encoding: .utf8) == Self.bytes)
    }

    @Test(arguments: ["https://claude.ai/design/abc", "http://claude.ai/artifact/abc", "", "not a url"])
    func invalidURLWritesNothing(text: String) throws {
        let repo = try Repo()
        try repo.fixture.write("app/.git/info/exclude", "# own\n")

        let result = try repo.fixture.expectUnchanged { DesignLinkWriter.write(text, to: repo.location) }

        #expect(result == .invalidURL)
        #expect(!repo.exists("app/.claude"))
    }

    @Test func excludeFailureWritesNoFile() throws {
        let repo = try Repo()
        let location = DesignLinkLocation(
            root: repo.fixture.path("app"), excludeFile: repo.fixture.path("missing/store/info/exclude")
        )

        #expect(DesignLinkWriter.write(Self.link, to: location) == .failed(.excludeNotWritable))
        #expect(!repo.exists("app/.claude"))
        #expect(!repo.exists("missing"))
    }

    @Test func excludeThatIsAFolderWritesNoFile() throws {
        let repo = try Repo()
        try repo.fixture.remove("app/.git/info/exclude")
        try FileManager.default.createDirectory(
            atPath: repo.fixture.path("app/.git/info/exclude"), withIntermediateDirectories: true
        )

        #expect(DesignLinkWriter.write(Self.link, to: repo.location) == .failed(.excludeNotWritable))
        #expect(!repo.exists("app/.claude"))
    }

    @Test func quoteBackslashAndTabInTheFragmentRoundTrip() throws {
        let repo = try Repo()
        let text = "https://claude.ai/artifact/abc#a\"b\\c\td/e"

        let result = DesignLinkWriter.write(text, to: repo.location)

        let url = try #require(DesignLink.artifactURL(text))
        #expect(result == .written(url))
        #expect(try repo.text("app/.claude/design.json")
            == #"{"url": "https://claude.ai/artifact/abc#a\"b\\c\td/e"}"# + "\n")
        #expect(DesignLink.read(repo.location) == .linked(url))
    }

    @Test func readOnlyClaudeFolderIsNotWritable() throws {
        let repo = try Repo()
        let claude = repo.fixture.path("app/.claude")
        try FileManager.default.createDirectory(atPath: claude, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: claude)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude) }

        #expect(DesignLinkWriter.write(Self.link, to: repo.location) == .failed(.notWritable))
        #expect(try FileManager.default.contentsOfDirectory(atPath: claude) == [])
    }
}
