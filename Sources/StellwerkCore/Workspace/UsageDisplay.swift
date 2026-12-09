import Foundation

public enum UsageDisplay {
    /// What a view may show of a session's usage: the token switch off hides the cost too; a missing token
    /// figure keeps the cost.
    public static func visible(tokens: Int?, cost: Double?, settings: AppSettings) -> (tokens: Int?, cost: Double?) {
        guard settings.showTokens else { return (nil, nil) }
        return (tokens, settings.showCost ? cost : nil)
    }
}

public enum PathDisplay {
    /// `home` itself becomes `~`, a path below it `~/...`; any other path stays as it is.
    public static func abbreviate(_ path: String, home: String) -> String {
        let inner = path.split(separator: "/")
        let outer = home.split(separator: "/")
        guard !outer.isEmpty, inner.count >= outer.count, Array(inner.prefix(outer.count)) == outer else {
            return path
        }
        let rest = inner.dropFirst(outer.count)
        return rest.isEmpty ? "~" : "~/" + rest.joined(separator: "/")
    }
}
