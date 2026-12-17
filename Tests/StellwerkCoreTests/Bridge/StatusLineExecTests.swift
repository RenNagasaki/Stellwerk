import Darwin
import Foundation
import Testing
@testable import StellwerkCore

private func readAll(_ fd: Int32) -> Data {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while true {
        let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
        guard count > 0 else { return data }
        data.append(contentsOf: buffer[0..<count])
    }
}

@Suite struct StatusLineExecTests {
    @Test func prepareRunsTheCommandThroughShAndHoldsTheStdinBytes() throws {
        let folder = TempFolder()
        let payload = Data(#"{"session_id":"s","cwd":"/Users/example/demo"}"#.utf8)
        let prepared = try #require(try StatusLineExec.prepare(command: "~/bin/line.sh --compact", stdin: payload, directory: folder.path))
        defer { close(prepared.stdinFD) }

        #expect(prepared.argv == ["sh", "-c", "~/bin/line.sh --compact"])
        #expect(readAll(prepared.stdinFD) == payload)
        var info = stat()
        #expect(fstat(prepared.stdinFD, &info) == 0)
        #expect(info.st_nlink == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [])
    }

    @Test func emptyStdinGivesAnEmptyFile() throws {
        let folder = TempFolder()
        let prepared = try #require(try StatusLineExec.prepare(command: "cat", stdin: Data(), directory: folder.path))
        defer { close(prepared.stdinFD) }
        #expect(readAll(prepared.stdinFD) == Data())
    }

    @Test func wrapperCommandIsNotExecuted() throws {
        let folder = TempFolder()
        let command = SessionSettings.statusLineCommand(helperPath: "/x/stellwerk-bridge", socketPath: "/s", token: "t")
        #expect(try StatusLineExec.prepare(command: command, stdin: Data("{}".utf8), directory: folder.path) == nil)
    }
}
