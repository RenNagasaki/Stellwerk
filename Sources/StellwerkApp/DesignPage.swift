import AppKit
import Observation
import StellwerkCore
import SwiftUI

/// The content of one design window: the link state of its folder, link entry and load errors. The web view
/// loads only when the window shows a linked design, and again on Reload.
@MainActor
@Observable
final class DesignPage: DesignContent {
    enum LinkError: Equatable {
        case invalidURL
        case failed(DesignLinkWriteFailure)
    }

    let location: DesignLinkLocation
    private(set) var link: DesignLinkState
    var entry = ""
    private(set) var linkError: LinkError?
    private(set) var loadProblem: DesignLoadProblem?
    /// Raised by the first show of a linked design and by every Reload; the web view loads on each change.
    private(set) var loadRequest = 0

    @ObservationIgnored let urlOpener: URLOpening
    @ObservationIgnored let registry: DesignWebViewRegistry
    @ObservationIgnored let homeDirectory: String
    @ObservationIgnored private var hostingView: NSView?

    init(location: DesignLinkLocation, urlOpener: URLOpening, registry: DesignWebViewRegistry, homeDirectory: String) {
        self.location = location
        self.urlOpener = urlOpener
        self.registry = registry
        self.homeDirectory = homeDirectory
        link = DesignLink.read(location)
        if case .linked = link {
            loadRequest = 1
        }
    }

    var view: NSView {
        if let hostingView { return hostingView }
        let view = NSHostingView(rootView: DesignPageView(page: self))
        view.sizingOptions = []
        hostingView = view
        return view
    }

    func close() {
        hostingView = nil
    }

    /// Reads `design.json` again and shows what it holds now; a linked design loads again.
    func reload() {
        link = DesignLink.read(location)
        linkError = nil
        loadProblem = nil
        if case .linked = link {
            loadRequest += 1
        }
    }

    func openInBrowser() {
        guard case let .linked(url) = link else { return }
        urlOpener.open(url)
    }

    func showInFinder() {
        urlOpener.revealInFinder(URL(fileURLWithPath: location.linkFile))
    }

    /// Writes the entered link; an existing file is never replaced but read instead.
    func linkEntry() {
        switch DesignLinkWriter.write(entry, to: location) {
        case let .written(url):
            linkError = nil
            loadProblem = nil
            link = .linked(url)
            loadRequest += 1
        case .alreadyExists:
            reload()
        case .invalidURL:
            linkError = .invalidURL
        case let .failed(failure):
            linkError = .failed(failure)
        }
    }

    func loadStarted() {
        loadProblem = nil
    }

    func loadFailed(_ problem: DesignLoadProblem) {
        loadProblem = problem
    }

    var linkHint: String {
        let root = PathDisplay.abbreviate(location.root, home: homeDirectory)
        return location.excludeFile == nil
            ? L10n.format("design.empty.hintNoGit", root)
            : L10n.format("design.empty.hintGit", root)
    }

    static func text(_ error: LinkError) -> String {
        switch error {
        case .invalidURL: L10n.string("design.link.invalidURL")
        case .failed(.folderMissing): L10n.string("design.link.folderMissing")
        case .failed(.claudeFolderBlocked): L10n.string("design.link.claudeFolderBlocked")
        case .failed(.notWritable): L10n.string("design.link.notWritable")
        case .failed(.excludeNotWritable): L10n.string("design.link.excludeNotWritable")
        case let .failed(.io(code)): L10n.format("design.link.io", String(code))
        }
    }

    static func text(_ problem: DesignLinkProblem) -> String {
        switch problem {
        case .unreadable: L10n.string("design.invalid.unreadable")
        case .notJSON: L10n.string("design.invalid.notJSON")
        case .missingURL: L10n.string("design.invalid.missingURL")
        case .notArtifactURL: L10n.string("design.invalid.notArtifactURL")
        }
    }
}

struct DesignPageView: View {
    let page: DesignPage

    var body: some View {
        VStack(spacing: 0) {
            DesignToolbar(page: page)
            switch page.link {
            case let .linked(url):
                if let problem = page.loadProblem {
                    NoticeBar(text: problem.text) {
                        Button(L10n.string("design.reload"), action: page.reload)
                            .buttonStyle(DesignButtonStyle())
                    }
                }
                DesignWebView(url: url, loadRequest: page.loadRequest, page: page)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .none:
                DesignLinkEntry(page: page)
            case let .invalid(problem):
                DesignInvalidLink(page: page, problem: problem)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .foregroundStyle(Theme.text)
    }
}

private struct DesignToolbar: View {
    let page: DesignPage

    var body: some View {
        let isLinked = if case .linked = page.link { true } else { false }
        HStack(spacing: 8) {
            Spacer()
            Button(action: page.reload) {
                Label(L10n.string("design.reload"), systemImage: "arrow.clockwise")
            }
            .buttonStyle(DesignButtonStyle())
            .help(L10n.string("menu.reloadDesign"))
            Button(action: page.openInBrowser) {
                Label(L10n.string("design.openInBrowser"), systemImage: "safari")
            }
            .buttonStyle(DesignButtonStyle())
            .disabled(!isLinked)
            .help(L10n.string("menu.openDesignInBrowser"))
        }
        .font(.system(size: 13))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Theme.sidebar)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.border).frame(height: 1)
        }
    }
}

private struct DesignLinkEntry: View {
    @Bindable var page: DesignPage

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.string("design.empty.title"))
                .font(.system(size: 17, weight: .semibold))
            Text(L10n.string("design.empty.message"))
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                TextField(
                    L10n.string("design.empty.field"),
                    text: $page.entry,
                    prompt: Text(L10n.string("design.empty.prompt"))
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13, design: .monospaced))
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.inputBorder, lineWidth: 1))
                .onSubmit(page.linkEntry)
                .accessibilityLabel(L10n.string("design.empty.field"))
                Button(L10n.string("design.empty.link"), action: page.linkEntry)
                    .buttonStyle(DesignButtonStyle.primary)
                    .disabled(page.entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let error = page.linkError {
                Text(DesignPage.text(error))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(page.linkHint)
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 560)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct DesignInvalidLink: View {
    let page: DesignPage
    let problem: DesignLinkProblem

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(DesignPage.text(problem))
                .font(.system(size: 13))
                .foregroundStyle(Theme.error)
                .fixedSize(horizontal: false, vertical: true)
            Text(PathDisplay.abbreviate(page.location.linkFile, home: page.homeDirectory))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack(spacing: 8) {
                Button(L10n.string("design.invalid.showInFinder"), action: page.showInFinder)
                    .buttonStyle(DesignButtonStyle())
                Button(L10n.string("design.reload"), action: page.reload)
                    .buttonStyle(DesignButtonStyle())
            }
        }
        .frame(maxWidth: 560, alignment: .leading)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
