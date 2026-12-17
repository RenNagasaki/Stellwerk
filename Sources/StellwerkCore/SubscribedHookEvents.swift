/// Hook events Stellwerk registers per session. Only events whose payload was recorded from a real Claude Code
/// run belong here (see docs/m0-spike.md); each needs a recorded fixture test.
public enum SubscribedHookEvents {
    public static let names: [String] = [
        "SessionStart",
        "UserPromptSubmit",
        "PreToolUse",
        "PermissionRequest",
        "PostToolUse",
        "PostToolUseFailure",
        "Notification",
        "Stop",
        "StopFailure",
        "SessionEnd",
        "PreCompact",
        "PostCompact",
        "SubagentStart",
        "SubagentStop",
    ]

    /// Events whose hook configuration takes a matcher; an empty matcher matches everything.
    public static let withMatcher: Set<String> = [
        "SessionStart", "PreToolUse", "PermissionRequest", "PostToolUse", "PostToolUseFailure",
        "Notification", "StopFailure", "SessionEnd", "PreCompact", "PostCompact",
        "SubagentStart", "SubagentStop",
    ]
}
