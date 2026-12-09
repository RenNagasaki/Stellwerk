import Foundation

/// One session as the sidebar, panes and overview see it. The app builds these in start order.
public struct SessionSummary: Equatable, Sendable, Identifiable {
    public let token: String
    public var name: String
    public var projectPath: String
    public var groupID: GroupID?
    public var status: SessionStatus
    /// The process runs (as opposed to the status `running`).
    public var isLive: Bool
    /// All tokens of the current conversation, its subagents included (`usage.combined.total`).
    public var tokens: Int?
    public var cost: Double?
    public var usage: ConversationUsage?
    /// The status line's context fill in percent.
    public var contextUsedPercentage: Double?
    public var statusSince: Date
    public var lastActivity: SessionActivity?
    /// Fixed at launch: started as an independent session, not derived from the path.
    public var isIndependent: Bool
    /// The process ends once the current turn is over.
    public var pausePending: Bool
    public var waitingSince: Date?
    public var limitReset: Date?
    /// When the session resumes on its own after a usage limit.
    public var autoResumeAt: Date?

    public var id: String { token }

    public init(
        token: String,
        name: String,
        projectPath: String,
        groupID: GroupID? = nil,
        status: SessionStatus,
        isLive: Bool,
        tokens: Int? = nil,
        cost: Double? = nil,
        usage: ConversationUsage? = nil,
        contextUsedPercentage: Double? = nil,
        statusSince: Date,
        lastActivity: SessionActivity? = nil,
        isIndependent: Bool = false,
        pausePending: Bool = false,
        waitingSince: Date? = nil,
        limitReset: Date? = nil,
        autoResumeAt: Date? = nil
    ) {
        self.token = token
        self.name = name
        self.projectPath = projectPath
        self.groupID = groupID
        self.status = status
        self.isLive = isLive
        self.tokens = tokens
        self.cost = cost
        self.usage = usage
        self.contextUsedPercentage = contextUsedPercentage
        self.statusSince = statusSince
        self.lastActivity = lastActivity
        self.isIndependent = isIndependent
        self.pausePending = pausePending
        self.waitingSince = waitingSince
        self.limitReset = limitReset
        self.autoResumeAt = autoResumeAt
    }
}
