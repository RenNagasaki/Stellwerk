import Foundation
import Testing
@testable import StellwerkCore

private struct FakeRunner: CommandRunning {
    var result: CommandResult?

    func run(executable: String, arguments: [String], environment: [String: String], timeout: Duration) -> CommandResult? {
        result
    }
}

@Suite struct LoginEnvironmentTests {
    @Test func parsesEnvZeroWithEqualsAndNewlinesInValues() {
        let output = Data("PATH=/usr/bin:/bin\0OPTS=a=b=c\0MULTI=line one\nline two\0EMPTY=\0".utf8)
        #expect(LoginEnvironment.parseNulSeparated(output) == [
            "PATH": "/usr/bin:/bin", "OPTS": "a=b=c", "MULTI": "line one\nline two", "EMPTY": "",
        ])
    }

    @Test func outputBeforeTheSentinelIsIgnored() {
        let output = Data("Welcome! FAKE=1\0NOISE=2\0\0STELLWERK-ENV\0HOME=/Users/example\0SHELL=/bin/zsh\0".utf8)
        #expect(LoginEnvironment.parse(shellOutput: output) == ["HOME": "/Users/example", "SHELL": "/bin/zsh"])
    }

    @Test func missingSentinelGivesNil() {
        #expect(LoginEnvironment.parse(shellOutput: Data("HOME=/Users/example\0".utf8)) == nil)
    }

    @Test func readUsesTheShellOutputOrFallsBack() {
        let fallback = ["HOME": "/Users/example", "PATH": "/usr/bin"]
        let shellOutput = Data("\0STELLWERK-ENV\0PATH=/opt/homebrew/bin:/usr/bin\0".utf8)
        #expect(LoginEnvironment.read(fallback: fallback, runner: FakeRunner(result: CommandResult(exitStatus: 0, stdout: shellOutput)))
            == ["PATH": "/opt/homebrew/bin:/usr/bin"])
        #expect(LoginEnvironment.read(fallback: fallback, runner: FakeRunner(result: nil)) == fallback)
        #expect(LoginEnvironment.read(fallback: fallback, runner: FakeRunner(result: CommandResult(exitStatus: 0, stdout: Data("PATH=/x\0".utf8))))
            == fallback)
    }

    @Test func commandUsesTheUserShellOrZsh() {
        #expect(LoginEnvironment.command(shell: "/opt/homebrew/bin/fish").executable == "/opt/homebrew/bin/fish")
        #expect(LoginEnvironment.command(shell: nil).executable == "/bin/zsh")
        #expect(LoginEnvironment.command(shell: "zsh").executable == "/bin/zsh")
        #expect(LoginEnvironment.command(shell: nil).arguments == ["-l", "-i", "-c", #"printf "\0STELLWERK-ENV\0"; env -0"#])
    }

    @Test func shellCommandProducesParsableOutput() throws {
        let (_, arguments) = LoginEnvironment.command(shell: nil)
        let result = try #require(SpawnCommandRunner().run(
            executable: "/bin/sh", arguments: Array(arguments.suffix(2)),
            environment: ["MULTI": "a=b\nc", "PATH": "/usr/bin:/bin"], timeout: .seconds(5)
        ))
        let environment = try #require(LoginEnvironment.parse(shellOutput: result.stdout))
        #expect(environment["MULTI"] == "a=b\nc")
        #expect(environment["PATH"] == "/usr/bin:/bin")
    }
}

@Suite struct SpawnCommandRunnerTests {
    @Test func capturesStdoutAndExitStatus() throws {
        let result = try #require(SpawnCommandRunner().run(
            executable: "/bin/sh", arguments: ["-c", "printf '%s' \"$GREETING\"; echo ignored >&2; exit 4"],
            environment: ["GREETING": "hello"], timeout: .seconds(5)
        ))
        #expect(result == CommandResult(exitStatus: 4, stdout: Data("hello".utf8)))
    }

    @Test func stdinIsEmpty() throws {
        let result = try #require(SpawnCommandRunner().run(
            executable: "/bin/cat", arguments: [], environment: [:], timeout: .seconds(5)
        ))
        #expect(result == CommandResult(exitStatus: 0, stdout: Data()))
    }

    @Test func timeoutKillsTheProcessGroupAndGivesNil() {
        let started = ContinuousClock.now
        let result = SpawnCommandRunner().run(
            executable: "/bin/sh", arguments: ["-c", "/bin/sleep 30 & wait"], environment: [:], timeout: .milliseconds(200)
        )
        #expect(result == nil)
        #expect(ContinuousClock.now - started < .seconds(3))
    }

    @Test func missingExecutableGivesNil() {
        #expect(SpawnCommandRunner().run(executable: "/nonexistent/tool", arguments: [], environment: [:], timeout: .seconds(1)) == nil)
    }

    @Test func endingBySignalGivesNil() {
        #expect(SpawnCommandRunner().run(executable: "/bin/sh", arguments: ["-c", "kill -9 $$"], environment: [:], timeout: .seconds(5)) == nil)
    }
}

@Suite struct LaunchCommandTests {
    @Test func claudeIsFoundOnTheSecondPathEntry() throws {
        let folder = TempFolder()
        let first = folder.makeDirectory("first")
        let second = folder.makeDirectory("second")
        let claude = folder.write("second/claude", "#!/bin/sh\n", mode: 0o755)
        let command = try LaunchCommand.make(
            token: "00000000-0000-4000-8000-0000000000aa", settingsPath: "/tmp/stellwerk/1-t.settings.json",
            environment: ["PATH": "\(first):\(second)", "LANG": "de_DE.UTF-8", "TERM": "dumb", "HOME": "/Users/example"]
        )
        #expect(command.executable == claude)
        #expect(command.argv == [claude, "--session-id", "00000000-0000-4000-8000-0000000000aa",
                                 "--settings", "/tmp/stellwerk/1-t.settings.json"])
        #expect(command.environment == [
            "PATH": "\(first):\(second)", "LANG": "de_DE.UTF-8", "TERM": "xterm-256color", "COLORTERM": "truecolor",
            "HOME": "/Users/example",
        ])
        #expect(command.environmentList == [
            "COLORTERM=truecolor", "HOME=/Users/example", "LANG=de_DE.UTF-8", "PATH=\(first):\(second)",
            "TERM=xterm-256color",
        ])
    }

    @Test func withoutSettingsPathTheSessionRunsUnobserved() throws {
        let folder = TempFolder()
        let bin = folder.makeDirectory("bin")
        let claude = folder.write("bin/claude", "#!/bin/sh\n", mode: 0o755)
        let command = try LaunchCommand.make(token: "t-1", settingsPath: nil, environment: ["PATH": bin])
        #expect(command.argv == [claude, "--session-id", "t-1"])
    }

    @Test func explicitNoResumeIsThePlainLaunch() throws {
        let folder = TempFolder()
        let bin = folder.makeDirectory("bin")
        let claude = folder.write("bin/claude", "#!/bin/sh\n", mode: 0o755)
        let command = try LaunchCommand.make(token: "t-1", settingsPath: "/s/t-1.json", environment: ["PATH": bin],
                                             resume: nil)
        #expect(command.argv == [claude, "--session-id", "t-1", "--settings", "/s/t-1.json"])
    }

    @Test func resumeWithoutPromptResumesTheSessionID() throws {
        let folder = TempFolder()
        let bin = folder.makeDirectory("bin")
        let claude = folder.write("bin/claude", "#!/bin/sh\n", mode: 0o755)
        let command = try LaunchCommand.make(token: "launch-2", settingsPath: "/s/launch-2.json",
                                             environment: ["PATH": bin],
                                             resume: ResumeRequest(sessionID: "claude-1", prompt: nil))
        #expect(command.argv == [claude, "--resume", "claude-1", "--settings", "/s/launch-2.json"])
    }

    @Test func resumePromptComesLastAfterADoubleDash() throws {
        let folder = TempFolder()
        let bin = folder.makeDirectory("bin")
        let claude = folder.write("bin/claude", "#!/bin/sh\n", mode: 0o755)
        let command = try LaunchCommand.make(token: "launch-2", settingsPath: "/s/launch-2.json",
                                             environment: ["PATH": bin],
                                             resume: ResumeRequest(sessionID: "claude-1", prompt: "Continue."))
        #expect(command.argv == [claude, "--resume", "claude-1", "--settings", "/s/launch-2.json", "--", "Continue."])
    }

    @Test func resumeWithoutSettingsPathRunsUnobserved() throws {
        let folder = TempFolder()
        let bin = folder.makeDirectory("bin")
        let claude = folder.write("bin/claude", "#!/bin/sh\n", mode: 0o755)
        let command = try LaunchCommand.make(token: "launch-2", settingsPath: nil, environment: ["PATH": bin],
                                             resume: ResumeRequest(sessionID: "claude-1", prompt: "-v"))
        #expect(command.argv == [claude, "--resume", "claude-1", "--", "-v"])
        #expect(!command.arguments.contains("--session-id"))
        #expect(!command.arguments.contains("--fork-session"))
    }

    @Test func resumeWithoutClaudeIsATypedError() {
        let folder = TempFolder()
        let empty = folder.makeDirectory("empty")
        #expect(throws: LaunchCommandError.claudeNotFound(searchPath: empty)) {
            try LaunchCommand.make(token: "t", settingsPath: "/s", environment: ["PATH": empty],
                                   resume: ResumeRequest(sessionID: "claude-1", prompt: nil))
        }
    }

    @Test func nonExecutableFileAndDirectoryAreSkipped() throws {
        let folder = TempFolder()
        let plain = folder.makeDirectory("plain")
        folder.write("plain/claude", "not executable", mode: 0o644)
        let dir = folder.makeDirectory("dir")
        folder.makeDirectory("dir/claude")
        let good = folder.makeDirectory("good")
        let claude = folder.write("good/claude", "#!/bin/sh\n", mode: 0o755)
        #expect(LaunchCommand.resolve("claude", searchPath: "relative:\(plain)::\(dir):\(good)") == claude)
    }

    @Test func missingClaudeIsATypedError() {
        let folder = TempFolder()
        let empty = folder.makeDirectory("empty")
        #expect(throws: LaunchCommandError.claudeNotFound(searchPath: empty)) {
            try LaunchCommand.make(token: "t", settingsPath: "/s", environment: ["PATH": empty])
        }
        #expect(throws: LaunchCommandError.claudeNotFound(searchPath: "")) {
            try LaunchCommand.make(token: "t", settingsPath: "/s", environment: [:])
        }
    }

    @Test func langIsSetWhenAbsentOrEmpty() throws {
        let folder = TempFolder()
        let bin = folder.makeDirectory("bin")
        folder.write("bin/claude", "#!/bin/sh\n", mode: 0o755)
        let absent = try LaunchCommand.make(token: "t", settingsPath: "/s", environment: ["PATH": bin])
        #expect(absent.environment["LANG"] == "en_US.UTF-8")
        let empty = try LaunchCommand.make(token: "t", settingsPath: "/s", environment: ["PATH": bin, "LANG": ""])
        #expect(empty.environment["LANG"] == "en_US.UTF-8")
    }
}
