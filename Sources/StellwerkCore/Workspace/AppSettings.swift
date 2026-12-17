import Foundation

public enum GroupMode: String, CaseIterable, Codable, Sendable {
    case manual
    case fromFolders
}

public enum GroupNameMode: String, CaseIterable, Codable, Sendable {
    /// The folder's own name, with parent components added only where names clash.
    case folderName
    /// The path relative to the main folder.
    case wholePath
}

/// Which notifications the app delivers (M4), with or without sound, and whether a session interrupted by a
/// usage limit resumes on its own.
public struct NotificationSettings: Equatable, Sendable {
    public var waiting: Bool
    public var done: Bool
    public var error: Bool
    public var limit: Bool
    public var sound: Bool
    public var autoResume: Bool

    public init(
        waiting: Bool = true,
        done: Bool = true,
        error: Bool = true,
        limit: Bool = true,
        sound: Bool = true,
        autoResume: Bool = false
    ) {
        self.waiting = waiting
        self.done = done
        self.error = error
        self.limit = limit
        self.sound = sound
        self.autoResume = autoResume
    }
}

extension NotificationSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case waiting, done, error, limit, sound, autoResume
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = NotificationSettings()
        func flag(_ key: CodingKeys, _ fallback: Bool) -> Bool {
            (try? c.decodeIfPresent(Bool.self, forKey: key)) ?? fallback
        }
        self.init(
            waiting: flag(.waiting, defaults.waiting),
            done: flag(.done, defaults.done),
            error: flag(.error, defaults.error),
            limit: flag(.limit, defaults.limit),
            sound: flag(.sound, defaults.sound),
            autoResume: flag(.autoResume, defaults.autoResume)
        )
    }
}

public enum SidebarHistoryPeriod: String, CaseIterable, Codable, Sendable {
    case today
    case sevenDays
    case thirtyDays
    case all
}

/// Whether ended sessions from the history show as rows in the sidebar sections, and how far back.
public struct SidebarHistorySettings: Equatable, Sendable {
    public var show: Bool
    public var period: SidebarHistoryPeriod

    public init(show: Bool = true, period: SidebarHistoryPeriod = .sevenDays) {
        self.show = show
        self.period = period
    }
}

extension SidebarHistorySettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case show, period
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = SidebarHistorySettings()
        self.init(
            show: (try? c.decodeIfPresent(Bool.self, forKey: .show)) ?? defaults.show,
            period: c.decodeLenient(SidebarHistoryPeriod.self, forKey: .period, default: defaults.period)
        )
    }
}

public struct AppSettings: Equatable, Sendable {
    public static let defaultIndependentFolderName = "claude-sessions"

    /// Absolute and standardized; nil when no main folder is set.
    public var mainFolder: String?
    /// nil means `<home>/claude-sessions`.
    public var independentRoot: String?
    public var groupMode: GroupMode
    public var groupNameMode: GroupNameMode
    public var notifications: NotificationSettings
    public var showTokens: Bool
    public var showCost: Bool
    /// Strength of the group colour tint on terminal backgrounds, 0...`TerminalTint.maxStrength`.
    public var terminalTint: Double
    public var designOpening: DesignOpening
    public var sidebarHistory: SidebarHistorySettings
    /// One click on an inactive Stellwerk window both activates it and acts.
    public var acceptFirstClick: Bool
    public var waitingPulse: WaitingPulseSettings

    public init(
        mainFolder: String? = nil,
        independentRoot: String? = nil,
        groupMode: GroupMode = .manual,
        groupNameMode: GroupNameMode = .folderName,
        notifications: NotificationSettings = NotificationSettings(),
        showTokens: Bool = true,
        showCost: Bool = false,
        terminalTint: Double = TerminalTint.defaultStrength,
        designOpening: DesignOpening = .window,
        sidebarHistory: SidebarHistorySettings = SidebarHistorySettings(),
        acceptFirstClick: Bool = true,
        waitingPulse: WaitingPulseSettings = WaitingPulseSettings()
    ) {
        self.terminalTint = TerminalTint.clamp(terminalTint)
        self.mainFolder = mainFolder
        self.independentRoot = independentRoot
        self.groupMode = groupMode
        self.groupNameMode = groupNameMode
        self.notifications = notifications
        self.showTokens = showTokens
        self.showCost = showCost
        self.designOpening = designOpening
        self.sidebarHistory = sidebarHistory
        self.acceptFirstClick = acceptFirstClick
        self.waitingPulse = waitingPulse
    }

    /// The folder independent sessions are created in.
    public func resolvedIndependentRoot(home: URL) -> URL {
        if let independentRoot {
            return URL(fileURLWithPath: independentRoot, isDirectory: true)
        }
        return home.appendingPathComponent(Self.defaultIndependentFolderName, isDirectory: true)
    }
}

extension AppSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case mainFolder, independentRoot, groupMode, groupNameMode, notifications, showTokens, showCost, terminalTint,
            designOpening, sidebarHistory, acceptFirstClick, waitingPulse
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            mainFolder: Self.nonEmpty(try? c.decodeIfPresent(String.self, forKey: .mainFolder)),
            independentRoot: Self.nonEmpty(try? c.decodeIfPresent(String.self, forKey: .independentRoot)),
            groupMode: c.decodeLenient(GroupMode.self, forKey: .groupMode, default: .manual),
            groupNameMode: c.decodeLenient(GroupNameMode.self, forKey: .groupNameMode, default: .folderName),
            notifications: (try? c.decodeIfPresent(NotificationSettings.self, forKey: .notifications))
                ?? NotificationSettings(),
            showTokens: (try? c.decodeIfPresent(Bool.self, forKey: .showTokens)) ?? true,
            showCost: (try? c.decodeIfPresent(Bool.self, forKey: .showCost)) ?? false,
            terminalTint: (try? c.decodeIfPresent(Double.self, forKey: .terminalTint)) ?? TerminalTint.defaultStrength,
            designOpening: c.decodeLenient(DesignOpening.self, forKey: .designOpening, default: .window),
            sidebarHistory: (try? c.decodeIfPresent(SidebarHistorySettings.self, forKey: .sidebarHistory))
                ?? SidebarHistorySettings(),
            acceptFirstClick: (try? c.decodeIfPresent(Bool.self, forKey: .acceptFirstClick)) ?? true,
            waitingPulse: (try? c.decodeIfPresent(WaitingPulseSettings.self, forKey: .waitingPulse))
                ?? WaitingPulseSettings()
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(mainFolder, forKey: .mainFolder)
        try c.encodeIfPresent(independentRoot, forKey: .independentRoot)
        try c.encode(groupMode, forKey: .groupMode)
        try c.encode(groupNameMode, forKey: .groupNameMode)
        try c.encode(notifications, forKey: .notifications)
        try c.encode(showTokens, forKey: .showTokens)
        try c.encode(showCost, forKey: .showCost)
        try c.encode(terminalTint, forKey: .terminalTint)
        try c.encode(designOpening, forKey: .designOpening)
        try c.encode(sidebarHistory, forKey: .sidebarHistory)
        try c.encode(acceptFirstClick, forKey: .acceptFirstClick)
        try c.encode(waitingPulse, forKey: .waitingPulse)
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}
