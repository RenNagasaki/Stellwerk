import Foundation
import Testing
@testable import StellwerkCore

private let helper = "/Applications/Stellwerk.app/Contents/Helpers/stellwerk-bridge"
private let socket = "/tmp/stellwerk/501.sock"
private let token = "00000000-0000-4000-8000-0000000000aa"

private func settings(userStatusLine: StatusLineSetting? = nil, helperPath: String = helper) throws -> [String: Any] {
    let data = try SessionSettings.make(helperPath: helperPath, socketPath: socket, token: token, userStatusLine: userStatusLine)
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

@Suite struct SessionSettingsTests {
    @Test func everySubscribedEventHasAnExecFormHook() throws {
        let hooks = try #require(try settings()["hooks"] as? [String: Any])
        #expect(Set(hooks.keys) == Set(SubscribedHookEvents.names))

        for name in SubscribedHookEvents.names {
            let groups = try #require(hooks[name] as? [[String: Any]])
            #expect(groups.count == 1)
            let group = groups[0]
            if SubscribedHookEvents.withMatcher.contains(name) {
                #expect(group["matcher"] as? String == "", "\(name)")
            } else {
                #expect(group["matcher"] == nil, "\(name)")
            }
            let entries = try #require(group["hooks"] as? [[String: Any]])
            #expect(entries.count == 1)
            #expect(entries[0]["type"] as? String == "command")
            #expect(entries[0]["command"] as? String == helper)
            #expect(entries[0]["args"] as? [String] == ["hook", "--socket", socket, "--launch", token])
            #expect(entries[0]["timeout"] as? Int == 5)
        }
    }

    @Test func withoutUserStatusLineOnlyTypeAndCommand() throws {
        let statusLine = try #require(try settings()["statusLine"] as? [String: Any])
        #expect(Set(statusLine.keys) == ["type", "command"])
        #expect(statusLine["type"] as? String == "command")
        #expect(statusLine["command"] as? String
            == "'\(helper)' statusline --socket '\(socket)' --launch '\(token)'")
    }

    @Test func userStatusLineKeysAreKeptAndCommandReplaced() throws {
        let user = try #require(StatusLineSetting(object: ["type": "command", "command": "~/bin/line.sh", "padding": 2]))
        let statusLine = try #require(try settings(userStatusLine: user)["statusLine"] as? [String: Any])
        #expect(Set(statusLine.keys) == ["type", "command", "padding"])
        #expect(statusLine["padding"] as? Int == 2)
        #expect(statusLine["command"] as? String
            == "'\(helper)' statusline --socket '\(socket)' --launch '\(token)'")
    }

    @Test func helperPathWithSpaceAndQuoteSurvivesTheShell() throws {
        let folder = TempFolder()
        let helperPath = folder.write("Stell werk's/stellwerk-bridge", "#!/bin/sh\nprintf '%s\\n' \"$0\" \"$@\"\n", mode: 0o755)
        let statusLine = try #require(try settings(helperPath: helperPath)["statusLine"] as? [String: Any])
        let command = try #require(statusLine["command"] as? String)

        let result = try #require(SpawnCommandRunner().run(
            executable: "/bin/sh", arguments: ["-c", command], environment: [:], timeout: .seconds(5)
        ))
        #expect(result.exitStatus == 0)
        #expect(String(decoding: result.stdout, as: UTF8.self)
            == [helperPath, "statusline", "--socket", socket, "--launch", token].joined(separator: "\n") + "\n")
    }

    @Test func shellQuoteEscapesSingleQuotes() {
        #expect(SessionSettings.shellQuote("it's") == #"'it'\''s'"#)
        #expect(SessionSettings.shellQuote("") == "''")
    }

    @Test func generatedCommandIsRecognisedAsTheWrapper() {
        #expect(StatusLineSetting.isWrapper(SessionSettings.statusLineCommand(helperPath: helper, socketPath: socket, token: token)))
        #expect(StatusLineSetting.isWrapper("/opt/stellwerk-bridge statusline --socket /s --launch t"))
        #expect(!StatusLineSetting.isWrapper("~/.claude/statusline.sh"))
        #expect(!StatusLineSetting.isWrapper("'/x/stellwerk-bridge' hook --socket /s"))
    }
}
