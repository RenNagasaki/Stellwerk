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
    public var tokens: Int?
    public var cost: Double?
    public var statusSince: Date
    public var lastActivity: SessionActivity?
    /// Fixed at launch: started as an independent session, not derived from the path.
    public var isIndependent: Bool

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
        statusSince: Date,
        lastActivity: SessionActivity? = nil,
        isIndependent: Bool = false
    ) {
        self.token = token
        self.name = name
        self.projectPath = projectPath
        self.groupID = groupID
        self.status = status
        self.isLive = isLive
        self.tokens = tokens
        self.cost = cost
        self.statusSince = statusSince
        self.lastActivity = lastActivity
        self.isIndependent = isIndependent
    }
}
