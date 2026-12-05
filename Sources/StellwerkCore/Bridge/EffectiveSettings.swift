import CoreFoundation
import Foundation

public enum FileEntryKind: Equatable, Sendable {
    case file
    case directory
}

public protocol SettingsFileReading: Sendable {
    func contents(atPath path: String) -> Data?
    func entryKind(atPath path: String) -> FileEntryKind?
    func fileNames(inDirectory path: String) -> [String]
}

extension SettingsFileReading {
    public func fileNames(inDirectory path: String) -> [String] { [] }
}

/// Reads managed preferences (MDM). Values are property list objects.
public protocol ManagedPreferenceReading: Sendable {
    func value(forKey key: String) -> Any?
}

public struct FileSystemSettingsReader: SettingsFileReading {
    public init() {}

    public func contents(atPath path: String) -> Data? {
        FileManager.default.contents(atPath: path)
    }

    public func entryKind(atPath path: String) -> FileEntryKind? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return nil }
        return isDirectory.boolValue ? .directory : .file
    }

    public func fileNames(inDirectory path: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
    }
}

/// Claude Code's MDM preference domain. Only values forced by a configuration profile count as managed.
public struct ClaudeCodeManagedPreferences: ManagedPreferenceReading {
    public static let domain = "com.anthropic.claudecode"

    public init() {}

    public func value(forKey key: String) -> Any? {
        let domain = Self.domain as CFString
        guard CFPreferencesAppValueIsForced(key as CFString, domain) else { return nil }
        return CFPreferencesCopyAppValue(key as CFString, domain)
    }
}

/// The Claude Code settings Stellwerk depends on, resolved in Claude Code's precedence:
/// managed (MDM, then the drop-ins in `managed-settings.d/`, then the managed file) > local > project > user.
/// Stellwerk's own `--settings` file is skipped.
public struct EffectiveSettings: Equatable, Sendable {
    public static let managedFilePath = "/Library/Application Support/ClaudeCode/managed-settings.json"
    public static let managedFileOverrideVariable = "STELLWERK_MANAGED_SETTINGS"

    /// The status line Claude Code would run for this project, nil when none or when hooks are disabled.
    public let statusLine: StatusLineSetting?
    /// True when hooks or the status line wrapper cannot report: Stellwerk sees no signals.
    public let signalsBlocked: Bool

    public init(statusLine: StatusLineSetting?, signalsBlocked: Bool) {
        self.statusLine = statusLine
        self.signalsBlocked = signalsBlocked
    }

    public static func resolve(
        projectDir: String,
        environment: [String: String],
        files: SettingsFileReading = FileSystemSettingsReader(),
        preferences: ManagedPreferenceReading = ClaudeCodeManagedPreferences()
    ) -> EffectiveSettings {
        let project = standardized(projectDir)
        let home = environment["HOME"].map(standardized)
        let managedPath = environment[managedFileOverrideVariable] ?? managedFilePath
        let userPath: String
        if let configDir = environment["CLAUDE_CONFIG_DIR"], !configDir.isEmpty {
            userPath = join(standardized(configDir), "settings.json")
        } else {
            userPath = join(home ?? NSHomeDirectory(), ".claude/settings.json")
        }
        let localRoot = localSettingsRoot(projectDir: project, home: home, files: files)

        let mdm = Source(preferences: preferences)
        let managedFile = Source(file: managedPath, files: files)
        // Drop-ins are merged over the base file in name order, so the last name wins.
        let dropInDirectory = join((managedPath as NSString).deletingLastPathComponent, "managed-settings.d")
        let dropIns = files.fileNames(inDirectory: dropInDirectory)
            .filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }
            .sorted()
            .reversed()
            .map { Source(file: join(dropInDirectory, $0), files: files) }
        let others = [
            Source(file: join(localRoot, ".claude/settings.local.json"), files: files),
            Source(file: join(project, ".claude/settings.json"), files: files),
            Source(file: userPath, files: files),
        ]
        let managed = [mdm] + dropIns + [managedFile]
        let all = managed + others

        let managedHooksOnly = managed.contains { $0.allowManagedHooksOnly == true }
        let hooksDisabled = all.contains { $0.disableAllHooks == true }
        let managedDefinesStatusLine = managed.contains { $0.statusLine != nil }

        let candidates = managedHooksOnly ? managed : all
        let statusLine = hooksDisabled ? nil : candidates.lazy.compactMap(\.statusLine).first

        return EffectiveSettings(
            statusLine: statusLine,
            signalsBlocked: hooksDisabled || managedHooksOnly || managedDefinesStatusLine
        )
    }

    /// The git root of the project dir (for a worktree the main checkout's root), else the project dir;
    /// a root at `$HOME` also falls back to the project dir.
    static func localSettingsRoot(projectDir: String, home: String?, files: SettingsFileReading) -> String {
        var directory = projectDir
        while true {
            let gitPath = join(directory, ".git")
            switch files.entryKind(atPath: gitPath) {
            case .directory:
                return directory == home ? projectDir : directory
            case .file:
                let root = worktreeMainRoot(gitFile: gitPath, directory: directory, files: files) ?? directory
                return root == home ? projectDir : root
            case nil:
                break
            }
            let parent = (directory as NSString).deletingLastPathComponent
            if parent == directory || parent.isEmpty { return projectDir }
            directory = parent
        }
    }

    private static func worktreeMainRoot(gitFile: String, directory: String, files: SettingsFileReading) -> String? {
        guard let data = files.contents(atPath: gitFile), let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        guard let line = text.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("gitdir:") }) else {
            return nil
        }
        var gitDir = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
        if !gitDir.hasPrefix("/") { gitDir = join(directory, gitDir) }
        gitDir = standardized(gitDir)
        guard let range = gitDir.range(of: "/.git/worktrees/") else { return nil }
        return String(gitDir[..<range.lowerBound])
    }

    static func standardized(_ path: String) -> String {
        let result = (path as NSString).standardizingPath
        return result.isEmpty ? path : result
    }

    static func join(_ base: String, _ component: String) -> String {
        (base as NSString).appendingPathComponent(component)
    }
}

private struct Source {
    var statusLine: StatusLineSetting?
    var disableAllHooks: Bool?
    var allowManagedHooksOnly: Bool?

    init(file path: String, files: SettingsFileReading) {
        let object = files.contents(atPath: path)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        self.init(value: { object[$0] })
    }

    init(preferences: ManagedPreferenceReading) {
        self.init(value: preferences.value(forKey:))
    }

    private init(value: (String) -> Any?) {
        if let object = value("statusLine") as? [String: Any],
           let setting = StatusLineSetting(object: object),
           !StatusLineSetting.isWrapper(setting.command) {
            statusLine = setting
        }
        disableAllHooks = Self.bool(value("disableAllHooks"))
        allowManagedHooksOnly = Self.bool(value("allowManagedHooksOnly"))
    }

    private static func bool(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }
}
