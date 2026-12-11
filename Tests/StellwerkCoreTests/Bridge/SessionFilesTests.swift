import Foundation
import Testing
@testable import StellwerkCore

@Suite struct SessionFilesTests {
    @Test func pathsFollowTheNamingScheme() {
        let files = SessionFiles(directory: "/tmp/stellwerk", pid: 4242)
        #expect(files.socketPath == "/tmp/stellwerk/4242.sock")
        #expect(files.settingsPath(token: "abc") == "/tmp/stellwerk/4242-abc.settings.json")
    }

    @Test func prepareDirectoryCreatesOrTightensTo0700() throws {
        let folder = TempFolder()
        let fresh = SessionFiles(directory: folder.url("new/stellwerk"), pid: 1)
        try fresh.prepareDirectory()
        let freshMode = try FileManager.default.attributesOfItem(atPath: fresh.directory)[.posixPermissions] as? NSNumber
        #expect(freshMode?.intValue == 0o700)

        let existingPath = folder.makeDirectory("open")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: existingPath)
        try SessionFiles(directory: existingPath, pid: 1).prepareDirectory()
        let existingMode = try FileManager.default.attributesOfItem(atPath: existingPath)[.posixPermissions] as? NSNumber
        #expect(existingMode?.intValue == 0o700)
    }

    @Test func staleFilesOfDeadPidsAreRemovedOthersKept() throws {
        let folder = TempFolder()
        for name in ["900.sock", "900-aaa.settings.json", "901-bbb.settings.json", "555.sock", "555-ccc.settings.json",
                     "1234.sock", "1234-own.settings.json", "notes.txt", "12x.sock"] {
            folder.write(name, "x")
        }
        let files = SessionFiles(directory: folder.path, pid: 1234)

        let removed = files.removeStale(isAlive: { $0 == 555 })

        #expect(removed == ["900-aaa.settings.json", "900.sock", "901-bbb.settings.json"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
            == ["1234-own.settings.json", "1234.sock", "12x.sock", "555-ccc.settings.json", "555.sock", "notes.txt"])
    }

    @Test func settingsFileIsWrittenPrivateAndRemovedOnSessionEnd() throws {
        let folder = TempFolder()
        let files = SessionFiles(directory: folder.path, pid: 77)
        let path = try files.writeSettings(Data("{}".utf8), token: "one")
        try files.writeSettings(Data("{}".utf8), token: "two")
        #expect(path == folder.url("77-one.settings.json"))
        #expect(FileManager.default.contents(atPath: path) == Data("{}".utf8))
        let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)

        files.removeSettings(token: "one")

        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["77-two.settings.json"])
    }

    @Test func removeOwnFilesLeavesOtherInstances() throws {
        let folder = TempFolder()
        for name in ["77.sock", "77-a.settings.json", "770.sock", "78-b.settings.json"] {
            folder.write(name, "x")
        }
        SessionFiles(directory: folder.path, pid: 77).removeOwnFiles()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["770.sock", "78-b.settings.json"])
    }

    @Test func ownProcessIsAliveAndAnUnusedPidIsNot() {
        #expect(SessionFiles.processIsAlive(getpid()))
        #expect(!SessionFiles.processIsAlive(Int32.max))
    }
}
