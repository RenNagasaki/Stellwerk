import AppKit
@testable import Stellwerk
import StellwerkCore
import SwiftUI
import Testing

/// The changes sheet in an offscreen window: the diff content spans its scroll area and its widest line.
@Suite("Changes sheet layout", .serialized)
@MainActor
struct ChangesLayoutTests {
    private final class Shown {
        var frame = CGRect.null
    }

    private nonisolated static let longLine = "+" + String(repeating: "let value = compute(input) ", count: 6)
    private nonisolated static let longDiff = """
    diff --git a/Sources/App.swift b/Sources/App.swift
    --- a/Sources/App.swift
    +++ b/Sources/App.swift
    @@ -1,1 +1,2 @@
     let a = 1
    \(longLine)

    """

    /// The diff area is the sheet width (860) minus its padding.
    private static let areaWidth: CGFloat = 820

    @Test("The diff content fills the scroll area and is as wide as its widest line", arguments: ["", longDiff])
    func diffStartsTopLeft(unified: String) async throws {
        let git = FakeGitRunner()
        git.setUnified(unified)
        try await withHarness(gitRunner: git) { h in
            let folder = try h.folder("a")
            git.addRepo(folder)
            let token = try await h.startLocated("a")
            try await h.waitChangesIdle(token)
            h.model.openChanges(token)
            try await waitUntil("file diff") { h.model.changes.sheet?.fileDiff != nil }

            let shown = Shown()
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 860, height: 640), styleMask: [.titled], backing: .buffered,
                defer: false
            )
            window.contentView = NSHostingView(
                rootView: ChangesSheet(model: h.model, token: token)
                    .onPreferenceChange(DiffContentFrame.self) { frame in
                        MainActor.assumeIsolated { shown.frame = frame }
                    }
            )
            window.orderBack(nil)
            defer { window.orderOut(nil) }

            try await waitUntil("diff laid out") {
                window.contentView?.layoutSubtreeIfNeeded()
                return !shown.frame.isNull && shown.frame.width > 0
            }
            #expect(shown.frame.minX == 0)
            #expect(shown.frame.minY == 0)
            #expect(shown.frame.width >= Self.areaWidth)
            if !unified.isEmpty {
                let lineWidth = (Self.longLine as NSString).size(
                    withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)]
                ).width
                #expect(shown.frame.width >= lineWidth)
            }
        }
    }
}
