import Foundation

public enum DesignNavigationDecision: Equatable, Sendable {
    case allow
    case openExternally
    case cancel
}

/// Navigation rules of the design web view (docs/m0-spike.md > Design view T1).
public enum DesignNavigationPolicy {
    static let allowedMainFrameHost = "claude.ai"

    public static func decide(url: URL, isMainFrame: Bool, opensNewWindow: Bool) -> DesignNavigationDecision {
        let scheme = url.scheme?.lowercased()
        if opensNewWindow {
            return scheme == "https" ? .openExternally : .cancel
        }
        if isMainFrame {
            guard scheme == "https" else { return .cancel }
            return url.host(percentEncoded: false)?.lowercased() == allowedMainFrameHost ? .allow : .openExternally
        }
        return scheme == "https" || scheme == "about" ? .allow : .cancel
    }
}
