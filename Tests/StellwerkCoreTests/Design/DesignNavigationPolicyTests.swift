import Foundation
import StellwerkCore
import Testing

@Suite struct DesignNavigationPolicyTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let url: String
        let isMainFrame: Bool
        let opensNewWindow: Bool
        let expected: DesignNavigationDecision

        var testDescription: String { "\(url) main=\(isMainFrame) new=\(opensNewWindow)" }
    }

    @Test(arguments: [
        Case(url: "https://claude.ai/artifact/abc", isMainFrame: true, opensNewWindow: false, expected: .allow),
        Case(url: "https://claude.ai/login?returnTo=%2Fartifact", isMainFrame: true, opensNewWindow: false,
             expected: .allow),
        Case(url: "https://CLAUDE.AI/artifact/abc", isMainFrame: true, opensNewWindow: false, expected: .allow),
        Case(url: "https://www.claude.ai/", isMainFrame: true, opensNewWindow: false, expected: .openExternally),
        Case(url: "https://claude.ai.example.org/", isMainFrame: true, opensNewWindow: false,
             expected: .openExternally),
        Case(url: "https://accounts.google.com/o/oauth2", isMainFrame: true, opensNewWindow: false,
             expected: .openExternally),
        Case(url: "https://example.org/docs", isMainFrame: true, opensNewWindow: false, expected: .openExternally),
        Case(url: "http://claude.ai/artifact/abc", isMainFrame: true, opensNewWindow: false, expected: .cancel),
        Case(url: "about:blank", isMainFrame: true, opensNewWindow: false, expected: .cancel),
        Case(url: "file:///etc/hosts", isMainFrame: true, opensNewWindow: false, expected: .cancel),
        Case(url: "mailto:someone@example.org", isMainFrame: true, opensNewWindow: false, expected: .cancel),
        Case(url: "javascript:alert(1)", isMainFrame: true, opensNewWindow: false, expected: .cancel),
        Case(url: "data:text/html,hi", isMainFrame: true, opensNewWindow: false, expected: .cancel),
        Case(url: "https://0f3a.frame.claudeusercontent.com/", isMainFrame: false, opensNewWindow: false,
             expected: .allow),
        Case(url: "https://newassets.hcaptcha.com/captcha", isMainFrame: false, opensNewWindow: false,
             expected: .allow),
        Case(url: "about:blank", isMainFrame: false, opensNewWindow: false, expected: .allow),
        Case(url: "about:srcdoc", isMainFrame: false, opensNewWindow: false, expected: .allow),
        Case(url: "http://example.org/", isMainFrame: false, opensNewWindow: false, expected: .cancel),
        Case(url: "data:text/html,hi", isMainFrame: false, opensNewWindow: false, expected: .cancel),
        Case(url: "javascript:void(0)", isMainFrame: false, opensNewWindow: false, expected: .cancel),
        Case(url: "file:///etc/hosts", isMainFrame: false, opensNewWindow: false, expected: .cancel),
        Case(url: "https://example.org/", isMainFrame: false, opensNewWindow: true, expected: .openExternally),
        Case(url: "https://claude.ai/artifact/abc", isMainFrame: true, opensNewWindow: true,
             expected: .openExternally),
        Case(url: "http://example.org/", isMainFrame: false, opensNewWindow: true, expected: .cancel),
        Case(url: "about:blank", isMainFrame: false, opensNewWindow: true, expected: .cancel),
        Case(url: "mailto:someone@example.org", isMainFrame: true, opensNewWindow: true, expected: .cancel),
    ])
    func decision(_ check: Case) throws {
        let url = try #require(URL(string: check.url))

        #expect(DesignNavigationPolicy.decide(url: url, isMainFrame: check.isMainFrame,
                                              opensNewWindow: check.opensNewWindow) == check.expected)
    }
}
