import Foundation
import Testing
@testable import StellwerkCore

@Suite struct ProcessExitTests {
    @Test func swiftTermExitCodes() {
        #expect(ProcessExit(swiftTermExitCode: 0) == .exited(0))
        #expect(ProcessExit(swiftTermExitCode: 143) == .exited(143))
        #expect(ProcessExit(swiftTermExitCode: nil) == .signaled(nil))
    }
}
