import AppKit
@testable import Stellwerk
import StellwerkCore
import SwiftUI
import Testing

/// The real sidebar in an offscreen window; rows report what they show through `SessionRowLabels`.
@Suite("Sidebar rows follow their session", .serialized)
@MainActor
struct SidebarRefreshTests {
    private final class Shown {
        var labels: [String: String] = [:]
    }

    private func host(_ model: AppModel, into shown: Shown) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 800), styleMask: [.titled], backing: .buffered,
            defer: false
        )
        window.contentView = NSHostingView(
            rootView: SessionSidebar(model: model)
                .frame(width: 300, height: 800)
                .onPreferenceChange(SessionRowLabels.self) { labels in
                    MainActor.assumeIsolated { shown.labels = labels }
                }
        )
        window.orderBack(nil)
        return window
    }

    private func expected(_ token: String, in model: AppModel) throws -> String {
        let session = try #require(model.session(token))
        let summary = model.summary(of: session)
        return AccessibilityText.sessionRow(
            summary,
            projectLabel: model.projectLabel(of: summary, labels: model.sidebarProjectLabels),
            tokens: model.visibleUsage(of: summary).tokens,
            hasConflict: model.showsConflictMark(token)
        )
    }

    private func waitShown(_ token: String, in model: AppModel, _ shown: Shown, window: NSWindow) async throws {
        let target = try expected(token, in: model)
        try await waitUntil("row shows \(target)") {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            return shown.labels[token] == target
        }
    }

    @Test("Status sort: a row that changes section shows its new status", arguments: [SortMode.status, .groups])
    func rowFollowsStatusChange(sort: SortMode) async throws {
        try await withHarness { h in
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            h.route(a, .userPromptSubmit)
            h.route(a, .stop(lastAssistantMessage: "first"))
            h.model.setSortMode(sort)
            let shown = Shown()
            let window = host(h.model, into: shown)
            defer { window.orderOut(nil) }
            try await waitShown(a, in: h.model, shown, window: window)

            h.route(a, .userPromptSubmit)
            #expect(h.model.session(a)?.status == .running)
            try await waitShown(a, in: h.model, shown, window: window)

            h.route(a, .stop(lastAssistantMessage: "second"))
            h.route(b, .userPromptSubmit)
            #expect(h.model.session(a)?.status == .done)
            #expect(h.model.session(b)?.status == .running)
            try await waitShown(a, in: h.model, shown, window: window)
            try await waitShown(b, in: h.model, shown, window: window)
        }
    }
}
