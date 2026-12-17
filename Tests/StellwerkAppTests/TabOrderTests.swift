import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

@Suite("Tab bar reorder")
@MainActor
struct TabOrderTests {
    @Test("a tab dropped on another takes its place, in the bar and in the sidebar")
    func dropOnTab() async throws {
        try await withHarness { h in
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            let c = try await h.newSession("c")
            #expect(h.model.dropTab(a, onto: c))
            #expect(h.model.sessions(in: .ungrouped).map(\.token) == [b, c, a])
            #expect(h.model.dropTab(a, onto: b))
            #expect(h.model.sessions(in: .ungrouped).map(\.token) == [a, b, c])
            h.model.setSortMode(.groups)
            #expect(h.model.sections.map { $0.sessions.map(\.token) } == [[a, b, c]])
        }
    }

    @Test("a session from another group joins the target's group at its place; sessions outside keep theirs")
    func dropFromOtherGroup() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            let c = try await h.newSession("c")
            let d = try await h.newSession("d")
            h.model.moveSession(a, to: .group(shop))
            h.model.moveSession(b, to: .group(shop))
            #expect(h.model.dropTab(d, onto: a))
            #expect(h.model.groupID(of: d) == shop)
            #expect(h.model.sessions(in: .group(shop)).map(\.token) == [d, a, b])
            #expect(h.model.sessions(in: .ungrouped).map(\.token) == [c])
        }
    }

    @Test("a project session dropped on an Independent tab is refused and stays where it is")
    func refusedDrop() async throws {
        try await withHarness { h in
            let a = try await h.newSession("a")
            let notes = try await h.newIndependent("Notes")
            #expect(!h.model.dropTab(a, onto: notes))
            #expect(h.model.bucket(of: a) == .ungrouped)
            #expect(h.model.sessions.map(\.token) == [a, notes])
        }
    }

    @Test("an independent session dropped on an Ungrouped tab is refused, its launch decided its bucket")
    func independentOnUngrouped() async throws {
        try await withHarness { h in
            let notes = try await h.newIndependent("Notes")
            let a = try await h.newSession("a")
            #expect(!h.model.dropTab(notes, onto: a))
            #expect(h.model.bucket(of: notes) == .independent)
            #expect(h.model.sessions.map(\.token) == [notes, a])
        }
    }

    @Test("the area behind the last tab puts the session last; an empty bucket and unknown tokens refuse")
    func dropAtEnd() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            let c = try await h.newSession("c")
            #expect(h.model.dropTabAtEnd(a, of: .ungrouped))
            #expect(h.model.sessions(in: .ungrouped).map(\.token) == [b, c, a])
            #expect(!h.model.dropTabAtEnd(b, of: .group(shop)))
            #expect(!h.model.dropTabAtEnd("missing", of: .ungrouped))
            #expect(!h.model.dropTab(a, onto: "missing"))
            #expect(h.model.sessions.map(\.token) == [b, c, a])
        }
    }

    @Test("move left and right step over the bucket's tabs only and stop at the edges")
    func keyboardMove() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let a = try await h.newSession("a")
            let x = try await h.newSession("x")
            let b = try await h.newSession("b")
            h.model.moveSession(a, to: .group(shop))
            h.model.moveSession(b, to: .group(shop))
            h.model.moveTab(b, by: -1)
            #expect(h.model.sessions.map(\.token) == [b, a, x])
            h.model.moveTab(b, by: -1)
            #expect(h.model.sessions.map(\.token) == [b, a, x])
            h.model.moveTab(b, by: 1)
            #expect(h.model.sessions.map(\.token) == [a, b, x])
            h.model.moveTab(b, by: 1)
            #expect(h.model.sessions.map(\.token) == [a, b, x])
        }
    }
}
