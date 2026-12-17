import Foundation
import Testing
@testable import StellwerkCore

private struct FakePreferences: ManagedPreferenceReading, @unchecked Sendable {
    var values: [String: Any] = [:]
    func value(forKey key: String) -> Any? { values[key] }
}

private func statusLine(_ command: String) -> String {
    #"{"statusLine":{"type":"command","command":"\#(command)"}}"#
}

/// home/, config/, managed.json, and a project under home/work/repo.
private struct Layout {
    let folder = TempFolder()
    var home: String { folder.url("home") }
    var config: String { folder.url("config") }
    var managed: String { folder.url("managed.json") }

    init() {
        folder.makeDirectory("home")
        folder.makeDirectory("config")
    }

    func environment(configDir: Bool = true) -> [String: String] {
        var environment = ["HOME": home, EffectiveSettings.managedFileOverrideVariable: managed]
        if configDir { environment["CLAUDE_CONFIG_DIR"] = config }
        return environment
    }

    func resolve(_ projectDir: String, preferences: FakePreferences = FakePreferences(), configDir: Bool = true) -> EffectiveSettings {
        EffectiveSettings.resolve(projectDir: projectDir, environment: environment(configDir: configDir), preferences: preferences)
    }
}

@Suite struct EffectiveSettingsTests {
    @Test func precedenceIsManagedLocalProjectUser() {
        let layout = Layout()
        let repo = layout.folder.makeDirectory("home/work/repo")
        layout.folder.makeDirectory("home/work/repo/.git")
        layout.folder.write("managed.json", statusLine("managed"))
        layout.folder.write("home/work/repo/.claude/settings.local.json", statusLine("local"))
        layout.folder.write("home/work/repo/.claude/settings.json", statusLine("project"))
        layout.folder.write("config/settings.json", statusLine("user"))

        #expect(layout.resolve(repo).statusLine?.command == "managed")
        try? FileManager.default.removeItem(atPath: layout.managed)
        #expect(layout.resolve(repo).statusLine?.command == "local")
        try? FileManager.default.removeItem(atPath: layout.folder.url("home/work/repo/.claude/settings.local.json"))
        #expect(layout.resolve(repo).statusLine?.command == "project")
        try? FileManager.default.removeItem(atPath: layout.folder.url("home/work/repo/.claude/settings.json"))
        #expect(layout.resolve(repo) == EffectiveSettings(
            statusLine: StatusLineSetting(object: ["type": "command", "command": "user"]), signalsBlocked: false
        ))
    }

    @Test func mdmPreferenceWinsOverManagedFile() {
        let layout = Layout()
        let project = layout.folder.makeDirectory("home/p")
        layout.folder.write("managed.json", statusLine("managed-file"))
        let preferences = FakePreferences(values: ["statusLine": ["type": "command", "command": "mdm"] as NSDictionary])
        #expect(layout.resolve(project, preferences: preferences).statusLine?.command == "mdm")
    }

    @Test func managedDropInsOverrideTheManagedFileAndTheLastNameWins() {
        let layout = Layout()
        let project = layout.folder.makeDirectory("home/p")
        layout.folder.write("managed.json", statusLine("managed-file"))
        layout.folder.makeDirectory("managed-settings.d")
        layout.folder.write("managed-settings.d/10-base.json", statusLine("drop-in-10"))
        layout.folder.write("managed-settings.d/20-team.json", statusLine("drop-in-20"))
        layout.folder.write("managed-settings.d/30-notes.txt", statusLine("not-json"))
        #expect(layout.resolve(project).statusLine?.command == "drop-in-20")
    }

    @Test func disableAllHooksInAManagedDropInBlocksSignals() {
        let layout = Layout()
        let project = layout.folder.makeDirectory("home/p")
        layout.folder.makeDirectory("managed-settings.d")
        layout.folder.write("managed-settings.d/policy.json", #"{"disableAllHooks": true}"#)
        #expect(layout.resolve(project) == EffectiveSettings(statusLine: nil, signalsBlocked: true))
    }

    @Test func localFileIsReadAtTheGitRootForASubfolder() {
        let layout = Layout()
        layout.folder.makeDirectory("home/work/repo/.git")
        let sub = layout.folder.makeDirectory("home/work/repo/app/src")
        layout.folder.write("home/work/repo/.claude/settings.local.json", statusLine("root-local"))
        layout.folder.write("home/work/repo/app/src/.claude/settings.local.json", statusLine("sub-local"))
        layout.folder.write("home/work/repo/app/src/.claude/settings.json", statusLine("project"))
        #expect(layout.resolve(sub).statusLine?.command == "root-local")
    }

    @Test func worktreeGitFileResolvesToTheMainCheckoutRoot() {
        let layout = Layout()
        let main = layout.folder.makeDirectory("home/work/main")
        layout.folder.makeDirectory("home/work/main/.git/worktrees/feature")
        layout.folder.write("home/work/main/.claude/settings.local.json", statusLine("main-local"))
        layout.folder.write("home/work/feature/.git", "gitdir: \(main)/.git/worktrees/feature\n")
        layout.folder.write("home/work/feature/.claude/settings.local.json", statusLine("worktree-local"))
        let project = layout.folder.makeDirectory("home/work/feature/pkg")
        #expect(layout.resolve(project).statusLine?.command == "main-local")
    }

    @Test func relativeWorktreeGitDirIsResolved() {
        let layout = Layout()
        layout.folder.makeDirectory("home/work/main/.git/worktrees/wt")
        layout.folder.write("home/work/main/.claude/settings.local.json", statusLine("main-local"))
        layout.folder.write("home/work/wt/.git", "gitdir: ../main/.git/worktrees/wt\n")
        #expect(layout.resolve(layout.folder.url("home/work/wt")).statusLine?.command == "main-local")
    }

    @Test func gitRootAtHomeFallsBackToTheProjectDir() {
        let layout = Layout()
        layout.folder.makeDirectory("home/.git")
        layout.folder.write("home/.claude/settings.local.json", statusLine("home-local"))
        let project = layout.folder.makeDirectory("home/notes")
        layout.folder.write("home/notes/.claude/settings.local.json", statusLine("project-local"))
        #expect(layout.resolve(project).statusLine?.command == "project-local")
    }

    @Test func outsideGitTheLocalFileIsInTheProjectDir() {
        let layout = Layout()
        let project = layout.folder.makeDirectory("home/plain")
        layout.folder.write("home/plain/.claude/settings.local.json", statusLine("plain-local"))
        layout.folder.write("config/settings.json", statusLine("user"))
        #expect(layout.resolve(project).statusLine?.command == "plain-local")
    }

    @Test func claudeConfigDirReplacesTheHomeSettings() {
        let layout = Layout()
        let project = layout.folder.makeDirectory("home/p")
        layout.folder.write("config/settings.json", statusLine("config-dir"))
        layout.folder.write("home/.claude/settings.json", statusLine("home-dot-claude"))
        #expect(layout.resolve(project).statusLine?.command == "config-dir")
        #expect(layout.resolve(project, configDir: false).statusLine?.command == "home-dot-claude")
    }

    @Test func invalidJSONIsSkipped() {
        let layout = Layout()
        let project = layout.folder.makeDirectory("home/p")
        layout.folder.write("home/p/.claude/settings.json", #"{"statusLine": {"#)
        layout.folder.write("config/settings.json", statusLine("user"))
        #expect(layout.resolve(project).statusLine?.command == "user")
    }

    @Test func statusLineWithoutCommandCountsAsAbsent() {
        let layout = Layout()
        let project = layout.folder.makeDirectory("home/p")
        layout.folder.write("home/p/.claude/settings.json", #"{"statusLine":{"type":"command"}}"#)
        layout.folder.write("home/p/.claude/settings.local.json", #"{"statusLine":{"type":"command","command":"  "}}"#)
        layout.folder.write("config/settings.json", statusLine("user"))
        #expect(layout.resolve(project).statusLine?.command == "user")
    }

    @Test func wrapperCommandCountsAsAbsent() {
        let layout = Layout()
        let project = layout.folder.makeDirectory("home/p")
        layout.folder.write("home/p/.claude/settings.json", statusLine("'/x/stellwerk-bridge' statusline --socket '/s' --launch 't'"))
        #expect(layout.resolve(project).statusLine == nil)
        layout.folder.write("config/settings.json", statusLine("user"))
        #expect(layout.resolve(project).statusLine?.command == "user")
    }

    @Test func nothingConfiguredGivesNoStatusLineAndNoBlock() {
        let layout = Layout()
        let project = layout.folder.makeDirectory("home/p")
        #expect(layout.resolve(project) == EffectiveSettings(statusLine: nil, signalsBlocked: false))
    }

    @Test func managedStatusLineBlocksSignals() {
        let layout = Layout()
        let project = layout.folder.makeDirectory("home/p")
        layout.folder.write("managed.json", statusLine("managed"))
        #expect(layout.resolve(project).signalsBlocked)
    }

    @Test func managedDisableAllHooksBlocksAndRemovesTheStatusLine() {
        let layout = Layout()
        let project = layout.folder.makeDirectory("home/p")
        layout.folder.write("managed.json", #"{"disableAllHooks":true}"#)
        layout.folder.write("config/settings.json", statusLine("user"))
        #expect(layout.resolve(project) == EffectiveSettings(statusLine: nil, signalsBlocked: true))
    }

    @Test func userDisableAllHooksBlocks() {
        let layout = Layout()
        let project = layout.folder.makeDirectory("home/p")
        layout.folder.write("config/settings.json", #"{"disableAllHooks":true,"statusLine":{"type":"command","command":"user"}}"#)
        #expect(layout.resolve(project) == EffectiveSettings(statusLine: nil, signalsBlocked: true))
    }

    @Test func disableAllHooksFalseDoesNotBlock() {
        let layout = Layout()
        let project = layout.folder.makeDirectory("home/p")
        layout.folder.write("config/settings.json", #"{"disableAllHooks":false,"statusLine":{"type":"command","command":"user"}}"#)
        #expect(layout.resolve(project).signalsBlocked == false)
        #expect(layout.resolve(project).statusLine?.command == "user")
    }

    @Test func managedHooksOnlyBlocksAndLimitsTheStatusLineToManagedSources() {
        let layout = Layout()
        let project = layout.folder.makeDirectory("home/p")
        layout.folder.write("managed.json", #"{"allowManagedHooksOnly":true}"#)
        layout.folder.write("config/settings.json", statusLine("user"))
        #expect(layout.resolve(project) == EffectiveSettings(statusLine: nil, signalsBlocked: true))
    }

    @Test func managedHooksOnlyFromMDMBlocks() {
        let layout = Layout()
        let project = layout.folder.makeDirectory("home/p")
        let preferences = FakePreferences(values: ["allowManagedHooksOnly": true])
        #expect(layout.resolve(project, preferences: preferences).signalsBlocked)
    }

    @Test func managedHooksOnlyInUserSettingsIsIgnored() {
        let layout = Layout()
        let project = layout.folder.makeDirectory("home/p")
        layout.folder.write("config/settings.json", #"{"allowManagedHooksOnly":true,"statusLine":{"type":"command","command":"user"}}"#)
        #expect(layout.resolve(project) == EffectiveSettings(
            statusLine: StatusLineSetting(object: ["type": "command", "command": "user"]), signalsBlocked: false
        ))
    }

    @Test func otherStatusLineKeysAreKept() throws {
        let layout = Layout()
        let project = layout.folder.makeDirectory("home/p")
        layout.folder.write("config/settings.json", #"{"statusLine":{"type":"command","command":"user","padding":1}}"#)
        let setting = try #require(layout.resolve(project).statusLine)
        #expect(setting.object["padding"] as? Int == 1)
    }
}
