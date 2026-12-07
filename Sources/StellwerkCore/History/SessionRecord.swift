import Foundation

public enum SessionOutcome: String, Codable, Sendable, CaseIterable {
    case done
    case stopped
    case error
    case limit
    case paused
}

public enum RecordedFailure: Equatable, Codable, Sendable {
    case exitCode(Int32)
    case signal(Int32?)
    /// The raw `error` value of the `StopFailure` hook, such as `rate_limit`.
    case stopFailure(String)

    public init(_ failure: SessionFailure) {
        switch failure {
        case let .exited(code): self = .exitCode(code)
        case let .signaled(signal): self = .signal(signal)
        case let .stopFailure(reason, _): self = .stopFailure(reason.rawValue)
        }
    }
}

/// The last thing a session did, kept in a session record; the app turns it into the history row's last line.
public enum RecordedActivity: Equatable, Codable, Sendable {
    case answer(String)
    case tool(name: String, summary: String?)
    /// `reason` is `permission`, `question` or `elicitation`.
    case waiting(reason: String, summary: String?)
    case failure(RecordedFailure, text: String?)

    public init?(_ activity: SessionActivity?) {
        switch activity {
        case nil:
            return nil
        case let .answer(text):
            self = .answer(text)
        case let .tool(name, summary):
            self = .tool(name: name, summary: summary)
        case let .waiting(reason, summary):
            self = .waiting(reason: reason.recordedName, summary: summary)
        case let .failure(failure, text):
            self = .failure(RecordedFailure(failure), text: text)
        }
    }
}

/// What sessions.json keeps about one session: enough to show it in the history and to resume it.
public struct SessionRecord: Equatable, Sendable, Identifiable {
    /// New per record.
    public let id: String
    /// The Claude session id for `--resume`; nil when the current id cannot be resumed.
    public var resumeSessionID: String?
    /// Standardized path.
    public var folder: String
    public var workingRoot: String?
    public var isIndependent: Bool
    public var groupID: GroupID?
    public var userName: String?
    /// Display name at the time of recording.
    public var name: String
    public var lastActivity: RecordedActivity?
    public var outcome: SessionOutcome
    /// Start of the last run of the session.
    public var startedAt: Date
    public var endedAt: Date
    public var baseline: ChangesBaseline?

    public init(
        id: String = UUID().uuidString.lowercased(),
        resumeSessionID: String?,
        folder: String,
        workingRoot: String? = nil,
        isIndependent: Bool = false,
        groupID: GroupID? = nil,
        userName: String? = nil,
        name: String,
        lastActivity: RecordedActivity? = nil,
        outcome: SessionOutcome,
        startedAt: Date,
        endedAt: Date,
        baseline: ChangesBaseline? = nil
    ) {
        self.id = id
        self.resumeSessionID = resumeSessionID
        self.folder = folder
        self.workingRoot = workingRoot
        self.isIndependent = isIndependent
        self.groupID = groupID
        self.userName = userName
        self.name = name
        self.lastActivity = lastActivity
        self.outcome = outcome
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.baseline = baseline
    }
}

/// Lenient: an unknown outcome reads as done and a broken optional field as nil. A record without id, folder or
/// dates fails to decode; the archive decoder drops it.
extension SessionRecord: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, resumeSessionID, folder, workingRoot, isIndependent, groupID, userName, name, lastActivity, outcome
        case startedAt, endedAt, baseline
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let folder = try c.decode(String.self, forKey: .folder)
        guard !folder.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .folder, in: c, debugDescription: "empty folder")
        }
        let outcome = (try? c.decodeIfPresent(String.self, forKey: .outcome)).flatMap { $0 }
        self.init(
            id: try c.decode(String.self, forKey: .id),
            resumeSessionID: (try? c.decodeIfPresent(String.self, forKey: .resumeSessionID)) ?? nil,
            folder: folder,
            workingRoot: (try? c.decodeIfPresent(String.self, forKey: .workingRoot)) ?? nil,
            isIndependent: ((try? c.decodeIfPresent(Bool.self, forKey: .isIndependent)) ?? nil) ?? false,
            groupID: (try? c.decodeIfPresent(GroupID.self, forKey: .groupID)) ?? nil,
            userName: (try? c.decodeIfPresent(String.self, forKey: .userName)) ?? nil,
            name: ((try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil) ?? URL(fileURLWithPath: folder).lastPathComponent,
            lastActivity: (try? c.decodeIfPresent(RecordedActivity.self, forKey: .lastActivity)) ?? nil,
            outcome: outcome.flatMap(SessionOutcome.init(rawValue:)) ?? .done,
            startedAt: try c.decode(Date.self, forKey: .startedAt),
            endedAt: try c.decode(Date.self, forKey: .endedAt),
            baseline: (try? c.decodeIfPresent(ChangesBaseline.self, forKey: .baseline)) ?? nil
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(resumeSessionID, forKey: .resumeSessionID)
        try c.encode(folder, forKey: .folder)
        try c.encodeIfPresent(workingRoot, forKey: .workingRoot)
        try c.encode(isIndependent, forKey: .isIndependent)
        try c.encodeIfPresent(groupID, forKey: .groupID)
        try c.encodeIfPresent(userName, forKey: .userName)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(lastActivity, forKey: .lastActivity)
        try c.encode(outcome, forKey: .outcome)
        try c.encode(startedAt, forKey: .startedAt)
        try c.encode(endedAt, forKey: .endedAt)
        try c.encodeIfPresent(baseline, forKey: .baseline)
    }
}

extension WaitReason {
    var recordedName: String {
        switch self {
        case .permission: "permission"
        case .question: "question"
        case .elicitation: "elicitation"
        }
    }
}

extension StopFailureReason {
    /// The hook's raw `error` value.
    public var rawValue: String {
        switch self {
        case .rateLimit: "rate_limit"
        case .authenticationFailed: "authentication_failed"
        case .billingError: "billing_error"
        case .serverError: "server_error"
        case let .other(raw): raw
        }
    }
}
