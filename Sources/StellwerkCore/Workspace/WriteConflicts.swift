public struct ConflictInput: Equatable, Sendable {
    public var token: String
    /// Standardized git toplevel or folder; nil when unknown.
    public var workingRoot: String?
    public var isLive: Bool
    public var hadWriteCall: Bool

    public init(token: String, workingRoot: String?, isLive: Bool, hadWriteCall: Bool) {
        self.token = token
        self.workingRoot = workingRoot
        self.isLive = isLive
        self.hadWriteCall = hadWriteCall
    }
}

/// Live sessions that wrote in the same working root.
public enum WriteConflicts {
    /// Token -> the other conflicting tokens in input order; sessions without a conflict are absent.
    public static func detect(_ sessions: [ConflictInput]) -> [String: [String]] {
        let writers = sessions.compactMap { session -> (token: String, root: String)? in
            guard session.isLive, session.hadWriteCall, let root = session.workingRoot else { return nil }
            return (session.token, root)
        }
        var result: [String: [String]] = [:]
        for writer in writers {
            let others = writers.filter { $0.root == writer.root && $0.token != writer.token }.map(\.token)
            if !others.isEmpty {
                result[writer.token] = others
            }
        }
        return result
    }
}
