import Foundation
import StellwerkCore
import Testing

@Suite struct DesignLinkReaderTests {
    private static func link(_ fixture: GitFixture) throws -> DesignLinkLocation {
        try FileManager.default.createDirectory(atPath: fixture.path("app"), withIntermediateDirectories: true)
        return DesignLinkLocation(root: fixture.path("app"), excludeFile: nil)
    }

    private static func read(_ content: String) throws -> DesignLinkState {
        let fixture = try GitFixture()
        let location = try link(fixture)
        try fixture.write("app/.claude/design.json", content)
        return DesignLink.read(location)
    }

    @Test func missingFolderOrFileIsNone() throws {
        let fixture = try GitFixture()
        let location = try Self.link(fixture)
        #expect(DesignLink.read(location) == .none)

        try FileManager.default.createDirectory(atPath: fixture.path("app/.claude"), withIntermediateDirectories: true)
        #expect(DesignLink.read(location) == .none)
    }

    @Test(arguments: [
        "https://claude.ai/artifact/abc",
        "https://claude.ai/artifact/abc/",
        "https://claude.ai/artifact/a_B-9",
        "https://claude.ai/artifact/abc?tab=1",
        "https://claude.ai/artifact/abc/#page-2",
        "https://claude.ai/artifact/abc#page-2",
    ])
    func validLinkIsLinked(url: String) throws {
        #expect(try Self.read(#"{"url": "\#(url)"}"#) == .linked(try #require(URL(string: url))))
    }

    @Test func surroundingWhitespaceInTheValueIsTrimmed() throws {
        #expect(try Self.read(#"{"url": "  https://claude.ai/artifact/abc\n"}"#)
            == .linked(try #require(URL(string: "https://claude.ai/artifact/abc"))))
    }

    @Test func extraFieldsAreIgnored() throws {
        let content = #"{"slug": "shop", "ui": {"theme": "dark"}, "url": "https://claude.ai/artifact/abc", "n": 3}"#
        #expect(try Self.read(content) == .linked(try #require(URL(string: "https://claude.ai/artifact/abc"))))
    }

    @Test(arguments: [
        "http://claude.ai/artifact/abc",
        "https://claude.com/artifact/abc",
        "https://www.claude.ai/artifact/abc",
        "https://claude.ai.example.org/artifact/abc",
        "https://claude.ai/design/abc",
        "https://claude.ai/artifact/",
        "https://claude.ai/artifact/abc/def",
        "https://claude.ai/artifact/a.b",
        "claude.ai/artifact/abc",
        "",
    ])
    func otherURLIsNotAnArtifactURL(url: String) throws {
        #expect(try Self.read(#"{"url": "\#(url)"}"#) == .invalid(.notArtifactURL))
    }

    @Test(arguments: ["url = https://claude.ai/artifact/abc", "", #"["https://claude.ai/artifact/abc"]"#,
                      #""https://claude.ai/artifact/abc""#, #"{"url": "https://claude.ai/artifact/abc""#])
    func nonObjectJSONIsNotJSON(content: String) throws {
        #expect(try Self.read(content) == .invalid(.notJSON))
    }

    @Test(arguments: [#"{}"#, #"{"link": "https://claude.ai/artifact/abc"}"#, #"{"url": 5}"#, #"{"url": null}"#])
    func objectWithoutAStringURLIsMissingURL(content: String) throws {
        #expect(try Self.read(content) == .invalid(.missingURL))
    }

    @Test func directoryIsUnreadable() throws {
        let fixture = try GitFixture()
        let location = try Self.link(fixture)
        try FileManager.default.createDirectory(
            atPath: fixture.path("app/.claude/design.json"), withIntermediateDirectories: true
        )

        #expect(DesignLink.read(location) == .invalid(.unreadable))
    }

    @Test func fileOverSixtyFourKiBIsUnreadableAndExactlySixtyFourKiBIsRead() throws {
        let body = #"{"url": "https://claude.ai/artifact/abc"}"#
        let atLimit = body + String(repeating: " ", count: 64 * 1024 - body.utf8.count)

        #expect(try Self.read(atLimit) == .linked(try #require(URL(string: "https://claude.ai/artifact/abc"))))
        #expect(try Self.read(atLimit + " ") == .invalid(.unreadable))
    }

    @Test func fileWithoutReadPermissionIsUnreadable() throws {
        let fixture = try GitFixture()
        let location = try Self.link(fixture)
        try fixture.write("app/.claude/design.json", #"{"url": "https://claude.ai/artifact/abc"}"#)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: location.linkFile)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: location.linkFile) }

        #expect(DesignLink.read(location) == .invalid(.unreadable))
    }

    @Test func danglingSymlinkIsUnreadable() throws {
        let fixture = try GitFixture()
        let location = try Self.link(fixture)
        try FileManager.default.createDirectory(atPath: fixture.path("app/.claude"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: location.linkFile, withDestinationPath: "missing.json")

        #expect(DesignLink.read(location) == .invalid(.unreadable))
    }

    @Test func linkFileLivesInTheClaudeFolderOfTheRoot() {
        #expect(DesignLinkLocation(root: "/work/app", excludeFile: nil).linkFile == "/work/app/.claude/design.json")
    }
}

@Suite struct DesignArtifactURLTests {
    @Test func textIsTrimmedBeforeMatching() {
        #expect(DesignLink.artifactURL("  https://claude.ai/artifact/abc \n")?.absoluteString
            == "https://claude.ai/artifact/abc")
    }

    @Test(arguments: ["https://claude.ai/artifact/abc def", "https://claude.ai/artifact/abc#a\nb",
                      "HTTPS://claude.ai/artifact/abc", "https://claude.ai/artifact"])
    func textOutsideTheContractIsRejected(text: String) {
        #expect(DesignLink.artifactURL(text) == nil)
    }
}
