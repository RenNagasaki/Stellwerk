import Foundation
import StellwerkCore
import Testing

/// Answers by executable; records every call.
final class ScriptedGitRunner: ErrorReportingCommandRunning, @unchecked Sendable {
    struct Call: Equatable {
        let executable: String
        let arguments: [String]
        let environment: [String: String]
    }

    private let lock = NSLock()
    private var recorded: [Call] = []
    private let answer: @Sendable (String, [String]) -> CapturedResult?

    init(answer: @escaping @Sendable (String, [String]) -> CapturedResult?) {
        self.answer = answer
    }

    var calls: [Call] { lock.withLock { recorded } }

    func run(executable: String, arguments: [String], environment: [String: String], timeout: Duration) -> CommandResult? {
        runCapturingStderr(executable: executable, arguments: arguments, environment: environment, timeout: timeout,
                           maxStdout: .max, maxStderr: .max)?.result
    }

    func runCapturingStderr(
        executable: String, arguments: [String], environment: [String: String], timeout: Duration,
        maxStdout: Int, maxStderr: Int
    ) -> CapturedResult? {
        lock.withLock { recorded.append(Call(executable: executable, arguments: arguments, environment: environment)) }
        return answer(executable, arguments)
    }

    static func output(_ text: String, exit: Int32 = 0) -> CapturedResult {
        CapturedResult(result: CommandResult(exitStatus: exit, stdout: Data(text.utf8)), stderr: Data(), stdoutTruncated: false)
    }
}

@Suite struct SpawnCommandRunnerCaptureTests {
    @Test func floodsOnBothStreamsAreCappedWithoutStalling() throws {
        let script = "head -c 1048576 /dev/zero >&2 & head -c 3145728 /dev/zero; wait"
        let result = try #require(SpawnCommandRunner().runCapturingStderr(
            executable: "/bin/sh", arguments: ["-c", script], environment: ["PATH": "/usr/bin:/bin"], timeout: .seconds(20)
        ))
        #expect(result.result.exitStatus == 0)
        #expect(result.result.stdout.count == 2 * 1024 * 1024)
        #expect(result.stdoutTruncated)
        #expect(result.stderr.count == 64 * 1024)
    }

    @Test func keepsStderrAndExitStatus() throws {
        let result = try #require(SpawnCommandRunner().runCapturingStderr(
            executable: "/bin/sh", arguments: ["-c", "printf out; printf 'oops\\n' >&2; exit 3"],
            environment: [:], timeout: .seconds(5)
        ))
        #expect(result == CapturedResult(
            result: CommandResult(exitStatus: 3, stdout: Data("out".utf8)), stderr: Data("oops\n".utf8), stdoutTruncated: false
        ))
    }

    @Test func smallCapsCutExactly() throws {
        let result = try #require(SpawnCommandRunner().runCapturingStderr(
            executable: "/bin/sh", arguments: ["-c", "printf 0123456789; printf abcdef >&2"],
            environment: [:], timeout: .seconds(5), maxStdout: 4, maxStderr: 2
        ))
        #expect(result.result.stdout == Data("0123".utf8))
        #expect(result.stderr == Data("ab".utf8))
        #expect(result.stdoutTruncated)
    }

    @Test func timeoutGivesNil() {
        let started = ContinuousClock.now
        let result = SpawnCommandRunner().runCapturingStderr(
            executable: "/bin/sh", arguments: ["-c", "/bin/sleep 30 & wait"], environment: [:], timeout: .milliseconds(200)
        )
        #expect(result == nil)
        #expect(ContinuousClock.now - started < .seconds(3))
    }
}

@Suite struct GitToolTests {
    @Test func gitOnThePathIsUsedAndGitVariablesAreRemoved() throws {
        let folder = TempFolder()
        folder.write("bin/git", "#!/bin/sh\necho 'git version 2.54.0 (Apple Git-154)'\n", mode: 0o755)
        let runner = ScriptedGitRunner { executable, _ in
            executable.hasSuffix("/bin/git") ? ScriptedGitRunner.output("git version 2.54.0 (Apple Git-154)\n") : nil
        }

        let resolution = GitTool.resolve(
            loginEnvironment: ["PATH": folder.url("bin"), "HOME": "/Users/example", "GIT_DIR": "/x", "GIT_CONFIG_GLOBAL": "/y"],
            runner: runner
        )

        guard case .ready(let tool) = resolution else {
            Issue.record("expected ready, got \(resolution)")
            return
        }
        #expect(tool.executable == folder.url("bin/git"))
        #expect(tool.environment == ["PATH": folder.url("bin"), "HOME": "/Users/example"])
        #expect(runner.calls.map(\.arguments) == [["--version"]])
        #expect(runner.calls.first?.environment["GIT_DIR"] == nil)
    }

    @Test func withoutGitOnThePathTheSystemGitNeedsXcodeSelect() {
        let installed = ScriptedGitRunner { executable, _ in
            switch executable {
            case GitTool.xcodeSelect: ScriptedGitRunner.output("/Library/Developer/CommandLineTools\n")
            case GitTool.fallbackExecutable: ScriptedGitRunner.output("git version 2.50.1 (Apple Git-155)\n")
            default: nil
            }
        }
        let missing = ScriptedGitRunner { executable, _ in
            executable == GitTool.xcodeSelect ? ScriptedGitRunner.output("", exit: 2) : nil
        }

        let found = GitTool.resolve(loginEnvironment: ["PATH": "/nonexistent"], runner: installed)
        let notFound = GitTool.resolve(loginEnvironment: ["PATH": "/nonexistent"], runner: missing)

        guard case .ready(let tool) = found else {
            Issue.record("expected ready, got \(found)")
            return
        }
        #expect(tool.executable == "/usr/bin/git")
        guard case .unavailable = notFound else {
            Issue.record("expected unavailable, got \(notFound)")
            return
        }
        #expect(missing.calls.map(\.executable) == [GitTool.xcodeSelect])
    }

    @Test func versionBelowTheGateIsTooOld() {
        let runner = ScriptedGitRunner { executable, _ in
            executable == GitTool.xcodeSelect ? ScriptedGitRunner.output("") : ScriptedGitRunner.output("git version 2.39.5\n")
        }
        let resolution = GitTool.resolve(loginEnvironment: [:], runner: runner)
        guard case .tooOld(let version) = resolution else {
            Issue.record("expected tooOld, got \(resolution)")
            return
        }
        #expect(version == "2.39.5")
    }

    @Test func versionParsingAndGate() {
        #expect(GitTool.parseVersion("git version 2.54.0 (Apple Git-154)") == "2.54.0")
        #expect(GitTool.parseVersion("git version 2.45.0.windows.1") == "2.45.0.windows.1")
        #expect(GitTool.parseVersion("hello") == nil)
        #expect(GitTool.isSupported("2.45.0"))
        #expect(GitTool.isSupported("2.55.0"))
        #expect(GitTool.isSupported("3.0"))
        #expect(!GitTool.isSupported("2.44.9"))
        #expect(!GitTool.isSupported("1.99"))
        #expect(!GitTool.isSupported("garbage"))
    }
}
