import Foundation

/// Token counts of API responses, split by kind.
public struct TokenUsage: Equatable, Sendable {
    public var input: Int
    public var output: Int
    public var cacheWrite: Int
    public var cacheRead: Int

    public static let zero = TokenUsage(input: 0, output: 0, cacheWrite: 0, cacheRead: 0)

    public init(input: Int, output: Int, cacheWrite: Int, cacheRead: Int) {
        self.input = input
        self.output = output
        self.cacheWrite = cacheWrite
        self.cacheRead = cacheRead
    }

    public var total: Int { input + output + cacheWrite + cacheRead }

    public static func + (lhs: TokenUsage, rhs: TokenUsage) -> TokenUsage {
        TokenUsage(
            input: lhs.input + rhs.input,
            output: lhs.output + rhs.output,
            cacheWrite: lhs.cacheWrite + rhs.cacheWrite,
            cacheRead: lhs.cacheRead + rhs.cacheRead
        )
    }
}

/// Usage of one conversation: its main transcript plus the transcripts of its subagents.
public struct ConversationUsage: Equatable, Sendable {
    public let main: TokenUsage
    public let subagents: TokenUsage
    /// Subagent transcripts that held usage.
    public let subagentCount: Int

    public init(main: TokenUsage, subagents: TokenUsage, subagentCount: Int) {
        self.main = main
        self.subagents = subagents
        self.subagentCount = subagentCount
    }

    public var combined: TokenUsage { main + subagents }
}
