import Foundation

/// Every session is in exactly one bucket: a user group, Ungrouped or Independent.
public enum SessionBucket: Hashable, Sendable {
    case group(GroupID)
    case ungrouped
    case independent

    /// The only rule for where a session belongs: a membership of an existing group wins; otherwise the flag
    /// fixed at launch decides between Independent and Ungrouped.
    public static func of(
        token: String,
        isIndependent: Bool,
        membership: Membership,
        groups: [SessionGroup]
    ) -> SessionBucket {
        if let id = membership[token], groups.contains(where: { $0.id == id }) {
            return .group(id)
        }
        return isIndependent ? .independent : .ungrouped
    }

    public static func of(_ summary: SessionSummary, membership: Membership, groups: [SessionGroup]) -> SessionBucket {
        of(token: summary.token, isIndependent: summary.isIndependent, membership: membership, groups: groups)
    }
}
