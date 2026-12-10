import Foundation

public enum HookEventError: Error, Equatable {
    case invalidJSON
    case missingField(String)
}

public enum NotificationType: Equatable, Sendable {
    case permissionPrompt
    case idlePrompt
    case elicitationDialog
    case quotaAutoResumeFired
    case quotaAutoResumeStale
    case quotaAutoResumeDisabled
    case other(String)

    init(raw: String) {
        switch raw {
        case "permission_prompt": self = .permissionPrompt
        case "idle_prompt": self = .idlePrompt
        case "elicitation_dialog": self = .elicitationDialog
        case "quota_auto_resume_fired": self = .quotaAutoResumeFired
        case "quota_auto_resume_stale": self = .quotaAutoResumeStale
        case "quota_auto_resume_disabled": self = .quotaAutoResumeDisabled
        default: self = .other(raw)
        }
    }
}

public enum StopFailureReason: Equatable, Sendable {
    case rateLimit
    case authenticationFailed
    case billingError
    case serverError
    case other(String)

    init(raw: String) {
        switch raw {
        case "rate_limit": self = .rateLimit
        case "authentication_failed": self = .authenticationFailed
        case "billing_error": self = .billingError
        case "server_error": self = .serverError
        default: self = .other(raw)
        }
    }
}

public struct HookEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case sessionStart(source: String)
        case userPromptSubmit
        /// `summary` is the envelope's `tool_summary` (see `ToolSummary`); a raw payload carries none.
        case preToolUse(tool: String, summary: String? = nil)
        case permissionRequest(tool: String, summary: String? = nil)
        case permissionDenied(tool: String)
        case postToolUse(tool: String)
        case postToolUseFailure(tool: String, error: String, isInterrupt: Bool)
        case preCompact(trigger: String)
        case postCompact(trigger: String)
        case elicitation
        case notification(NotificationType, message: String)
        case stop(lastAssistantMessage: String?)
        case stopFailure(StopFailureReason, details: String?, lastAssistantMessage: String? = nil)
        case sessionEnd(reason: String)
        /// Carries `agentID` and `agentType`; an internal agent has an empty `agentType`.
        case subagentStart
        case subagentStop
        case other(name: String)
    }

    public let sessionID: String
    public let cwd: String?
    public let permissionMode: String?
    public let kind: Kind
    /// Present on `PreToolUse`, `PostToolUse` and `PostToolUseFailure`; not on `PermissionRequest`.
    public let toolUseID: String?
    /// Set on every hook fired from inside a subagent and on `SubagentStart`/`SubagentStop` (docs/m0-spike.md,
    /// "Subagents (T0)").
    public let agentID: String?
    public let agentType: String?
    /// The background tasks still running, on `Stop` and `SubagentStop` only; nil when the payload has none.
    public let backgroundTasks: [BackgroundTask]?

    public init(
        sessionID: String,
        cwd: String?,
        permissionMode: String?,
        kind: Kind,
        toolUseID: String? = nil,
        agentID: String? = nil,
        agentType: String? = nil,
        backgroundTasks: [BackgroundTask]? = nil
    ) {
        self.sessionID = sessionID
        self.cwd = cwd
        self.permissionMode = permissionMode
        self.kind = kind
        self.toolUseID = toolUseID
        self.agentID = agentID
        self.agentType = agentType
        self.backgroundTasks = backgroundTasks
    }

    public static func decode(_ data: Data) throws -> HookEvent {
        let raw: RawHookPayload
        do {
            raw = try JSONDecoder().decode(RawHookPayload.self, from: data)
        } catch {
            throw HookEventError.invalidJSON
        }
        guard let sessionID = raw.session_id, !sessionID.isEmpty else {
            throw HookEventError.missingField("session_id")
        }
        guard let name = raw.hook_event_name, !name.isEmpty else {
            throw HookEventError.missingField("hook_event_name")
        }
        let kind = try kind(named: name, from: raw)
        let carriesTasks: Bool = switch kind {
        case .stop, .subagentStop: true
        default: false
        }
        return HookEvent(
            sessionID: sessionID,
            cwd: raw.cwd,
            permissionMode: raw.permission_mode,
            kind: kind,
            toolUseID: raw.tool_use_id,
            agentID: raw.agent_id.flatMap { $0.isEmpty ? nil : $0 },
            agentType: raw.agent_type,
            backgroundTasks: carriesTasks ? raw.background_tasks?.tasks : nil
        )
    }

    private static func kind(named name: String, from raw: RawHookPayload) throws -> Kind {
        func required(_ value: String?, _ field: String) throws -> String {
            guard let value else { throw HookEventError.missingField(field) }
            return value
        }
        switch name {
        case "SessionStart": return .sessionStart(source: raw.source ?? "startup")
        case "UserPromptSubmit": return .userPromptSubmit
        case "PreToolUse":
            return .preToolUse(tool: try required(raw.tool_name, "tool_name"), summary: raw.tool_summary)
        case "PermissionRequest":
            return .permissionRequest(tool: try required(raw.tool_name, "tool_name"), summary: raw.tool_summary)
        case "PermissionDenied": return .permissionDenied(tool: try required(raw.tool_name, "tool_name"))
        case "PostToolUse": return .postToolUse(tool: try required(raw.tool_name, "tool_name"))
        case "PostToolUseFailure":
            return .postToolUseFailure(
                tool: try required(raw.tool_name, "tool_name"),
                error: raw.error ?? "",
                isInterrupt: raw.is_interrupt ?? false
            )
        case "PreCompact": return .preCompact(trigger: try required(raw.trigger, "trigger"))
        case "PostCompact": return .postCompact(trigger: try required(raw.trigger, "trigger"))
        case "Elicitation": return .elicitation
        case "Notification":
            let type = try required(raw.notification_type, "notification_type")
            return .notification(NotificationType(raw: type), message: raw.message ?? "")
        case "Stop": return .stop(lastAssistantMessage: raw.last_assistant_message)
        case "StopFailure":
            let error = try required(raw.error, "error")
            return .stopFailure(
                StopFailureReason(raw: error), details: raw.error_details,
                lastAssistantMessage: raw.last_assistant_message
            )
        case "SessionEnd": return .sessionEnd(reason: raw.reason ?? "other")
        case "SubagentStart": return .subagentStart
        case "SubagentStop": return .subagentStop
        default: return .other(name: name)
        }
    }
}

// Field names mirror the hook payload documented by Claude Code.
private struct RawHookPayload: Decodable {
    let session_id: String?
    let hook_event_name: String?
    let cwd: String?
    let permission_mode: String?
    let source: String?
    let tool_name: String?
    let tool_use_id: String?
    let tool_summary: String?
    let is_interrupt: Bool?
    let trigger: String?
    let notification_type: String?
    let message: String?
    let last_assistant_message: String?
    let error: String?
    let error_details: String?
    let reason: String?
    let agent_id: String?
    let agent_type: String?
    let background_tasks: LossyBackgroundTasks?
}

/// One entry of `background_tasks`.
public struct BackgroundTask: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case subagent
        case shell
        case monitor
        case other(String)

        init(raw: String) {
            switch raw {
            case "subagent": self = .subagent
            case "shell": self = .shell
            case "monitor": self = .monitor
            default: self = .other(raw)
            }
        }
    }

    public let id: String
    public let kind: Kind
    /// `running` in every recorded payload; kept raw because other values were never observed.
    public let status: String
    public let agentType: String?

    public init(id: String, kind: Kind, status: String, agentType: String? = nil) {
        self.id = id
        self.kind = kind
        self.status = status
        self.agentType = agentType
    }

    public var isRunning: Bool { status == "running" }
}

// A value that is no list reads as no list; an entry without id, type or status is dropped.
private struct LossyBackgroundTasks: Decodable {
    let tasks: [BackgroundTask]?

    init(from decoder: Decoder) throws {
        tasks = (try? decoder.singleValueContainer().decode([LossyBackgroundTask].self))?.compactMap(\.task)
    }
}

private struct LossyBackgroundTask: Decodable {
    let task: BackgroundTask?

    private enum CodingKeys: String, CodingKey {
        case id, type, status, agent_type
    }

    init(from decoder: Decoder) throws {
        guard let c = try? decoder.container(keyedBy: CodingKeys.self),
              let id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? nil, !id.isEmpty,
              let type = (try? c.decodeIfPresent(String.self, forKey: .type)) ?? nil,
              let status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? nil
        else {
            task = nil
            return
        }
        task = BackgroundTask(
            id: id, kind: BackgroundTask.Kind(raw: type), status: status,
            agentType: (try? c.decodeIfPresent(String.self, forKey: .agent_type)) ?? nil
        )
    }
}
