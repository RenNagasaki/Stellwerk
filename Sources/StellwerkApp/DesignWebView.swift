import AppKit
import StellwerkCore
import SwiftUI
import WebKit

/// The design view data store: WebKit keeps the claude.ai sign-in there. Never keep a store instance outside a
/// window, or removing it fails.
enum DesignWebStore {
    static let identifier = UUID(uuidString: "8F3C2A61-4B7E-4D2A-9C1F-3E5B7A9D0C42")!
}

/// Counts the design web views alive now and tells whether WebKit ran in this process.
@MainActor
final class DesignWebViewRegistry {
    private(set) var liveCount = 0
    private(set) var webKitStarted = false

    func created() {
        liveCount += 1
        webKitStarted = true
    }

    func released() {
        liveCount = max(0, liveCount - 1)
    }

    func noteWebKitStarted() {
        webKitStarted = true
    }
}

/// Why the page did not load; the texts never come from WebKit.
enum DesignLoadProblem: Equatable {
    case offline
    case timedOut
    case unreachable
    case insecure
    case pageEnded
    case other

    /// nil for a load that was cancelled (a navigation the policy stopped, or a newer load).
    init?(domain: String, code: Int) {
        if domain == NSURLErrorDomain {
            switch code {
            case NSURLErrorCancelled: return nil
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorDataNotAllowed:
                self = .offline
            case NSURLErrorTimedOut: self = .timedOut
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed:
                self = .unreachable
            case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
                 NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateHasUnknownRoot,
                 NSURLErrorServerCertificateNotYetValid, NSURLErrorClientCertificateRejected,
                 NSURLErrorClientCertificateRequired, NSURLErrorAppTransportSecurityRequiresSecureConnection:
                self = .insecure
            default: self = .other
            }
            return
        }
        // WebKitErrorFrameLoadInterruptedByPolicyChange: the policy cancelled the navigation.
        if domain == WKErrorDomain || domain == "WebKitErrorDomain", code == 102 { return nil }
        self = .other
    }

    var text: String {
        switch self {
        case .offline: L10n.string("design.load.offline")
        case .timedOut: L10n.string("design.load.timedOut")
        case .unreachable: L10n.string("design.load.unreachable")
        case .insecure: L10n.string("design.load.insecure")
        case .pageEnded: L10n.string("design.load.pageEnded")
        case .other: L10n.string("design.load.other")
        }
    }
}

/// The embedded claude.ai page: the design view data store, no Safe Browsing lookups, not inspectable. Every
/// navigation passes `DesignNavigationPolicy`; no script is injected and no cookie or storage is read.
struct DesignWebView: NSViewRepresentable {
    let url: URL
    /// A new value loads `url` again: the first show and every Reload.
    let loadRequest: Int
    let page: DesignPage

    func makeCoordinator() -> DesignWebCoordinator {
        DesignWebCoordinator(page: page, registry: page.registry, urlOpener: page.urlOpener)
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: DesignWebStore.identifier)
        configuration.preferences.isFraudulentWebsiteWarningEnabled = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isInspectable = false
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        context.coordinator.registry.created()
        context.coordinator.loadIfNeeded(webView, url: url, request: loadRequest)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.loadIfNeeded(webView, url: url, request: loadRequest)
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: DesignWebCoordinator) {
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        coordinator.registry.released()
    }
}

@MainActor
final class DesignWebCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
    let registry: DesignWebViewRegistry
    private weak var page: DesignPage?
    private let urlOpener: URLOpening
    private var loadedRequest: Int?

    init(page: DesignPage, registry: DesignWebViewRegistry, urlOpener: URLOpening) {
        self.page = page
        self.registry = registry
        self.urlOpener = urlOpener
    }

    func loadIfNeeded(_ webView: WKWebView, url: URL, request: Int) {
        guard loadedRequest != request else { return }
        loadedRequest = request
        webView.load(URLRequest(url: url))
    }

    private func decide(_ action: WKNavigationAction) -> Bool {
        guard let url = action.request.url, !action.shouldPerformDownload else { return false }
        let decision = DesignNavigationPolicy.decide(
            url: url, isMainFrame: action.targetFrame?.isMainFrame ?? true, opensNewWindow: action.targetFrame == nil
        )
        switch decision {
        case .allow:
            return true
        case .openExternally:
            urlOpener.open(url)
            return false
        case .cancel:
            return false
        }
    }

    // MARK: WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        decisionHandler(decide(navigationAction) ? .allow : .cancel)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
    ) {
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        page?.loadStarted()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        page?.loadFailed(.pageEnded)
    }

    private func failed(_ error: Error) {
        let error = error as NSError
        if let problem = DesignLoadProblem(domain: error.domain, code: error.code) {
            page?.loadFailed(problem)
        }
    }

    // MARK: WKUIDelegate

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url,
           DesignNavigationPolicy.decide(url: url, isMainFrame: false, opensNewWindow: true) == .openExternally {
            urlOpener.open(url)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        decisionHandler(.deny)
    }

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor ([URL]?) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        guard let window = webView.window else {
            completionHandler(nil)
            return
        }
        panel.beginSheetModal(for: window) { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
    }
}

/// Removes the design view data store; fake in tests.
@MainActor
protocol DesignWebDataRemoving: AnyObject {
    /// True when the store is gone afterwards, also when it never existed.
    func remove() async -> Bool
}

@MainActor
final class DesignWebDataRemover: DesignWebDataRemoving {
    private let registry: DesignWebViewRegistry

    init(registry: DesignWebViewRegistry) {
        self.registry = registry
    }

    func remove() async -> Bool {
        if !registry.webKitStarted {
            // Removing a store before WebKit ran in the process crashes inside WebKit (docs/m0-spike.md).
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            _ = WKWebView(frame: .zero, configuration: configuration)
            registry.noteWebKitStarted()
        }
        do {
            try await WKWebsiteDataStore.remove(forIdentifier: DesignWebStore.identifier)
            return true
        } catch {
            return false
        }
    }
}
