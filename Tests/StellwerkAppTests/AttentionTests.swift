import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

extension AppHarness {
    func summary(_ token: String) throws -> SessionSummary {
        model.summary(of: try #require(model.session(token)))
    }

    func waitPermission(_ token: String, tool: String = "Bash") {
        route(token, .userPromptSubmit)
        route(token, .permissionRequest(tool: tool))
    }

    func saveNotifications(_ change: (inout NotificationSettings) -> Void) {
        var settings = model.workspace.state.settings
        change(&settings.notifications)
        model.saveSettings(settings)
    }
}

@Suite("Waiting list, Dock badge and notifications")
@MainActor
struct AttentionTests {
    // MARK: Waiting list and badge

    @Test("waiting list: all buckets, longest wait first, Open reveals; rail and badge count, cleared on close")
    func waitingListAndBadge() async throws {
        try await withHarness { h in
            let group = try h.addGroup("Shop")
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            h.model.moveSession(b, to: .group(group))
            let c = try await h.newIndependent("Spike")
            let d = try await h.newSession("d")
            #expect(h.model.waitingRows == [])
            #expect(h.badge.count == 0)

            let first = h.clock.now
            h.waitPermission(c)
            h.clock.advance(by: 10)
            h.waitPermission(a, tool: "Edit")
            h.clock.advance(by: 10)
            h.waitPermission(b)
            h.route(d, .userPromptSubmit)
            h.model.select(a)

            #expect(h.model.waitingRows == [
                WaitingRow(
                    token: c, name: try h.summary(c).name, reason: L10n.format("status.waiting.permissionTool", "Bash"),
                    waitingSince: first, isShown: false
                ),
                WaitingRow(
                    token: a, name: try h.summary(a).name, reason: L10n.format("status.waiting.permissionTool", "Edit"),
                    waitingSince: first.addingTimeInterval(10), isShown: true
                ),
                WaitingRow(
                    token: b, name: try h.summary(b).name, reason: L10n.format("status.waiting.permissionTool", "Bash"),
                    waitingSince: first.addingTimeInterval(20), isShown: false
                ),
            ])
            #expect(h.badge.count == 3)

            h.model.reveal(b)
            #expect(h.model.selectedToken == b)
            #expect(h.model.waitingRows.map(\.isShown) == [false, false, true])
            h.model.setArrangement(.overview)
            #expect(h.model.waitingRows.map(\.isShown) == [false, false, false])
            h.model.reveal(c)
            #expect(h.model.selectedToken == c)
            #expect(h.model.workspace.state.arrangement == .tabs)

            h.route(a, .stop(lastAssistantMessage: "Edited."))
            #expect(h.model.waitingRows.map(\.token) == [c, b])
            #expect(h.badge.count == 2)

            h.model.requestClose(c)
            #expect(h.model.waitingRows.map(\.token) == [b])
            #expect(h.badge.count == 1)
            h.model.requestClose(b)
            #expect(h.model.waitingRows == [])
            #expect(h.badge.count == 0)
        }
    }

    // MARK: Notifications

    @Test("waiting notification: delivered on entry, removed on leaving; nothing while active, removal still")
    func waitingNotification() async throws {
        try await withHarness { h in
            let a = try await h.newSession("a")
            h.waitPermission(a)
            let waitingID = "waiting.\(a)"
            #expect(h.notifier.delivered == [AttentionNotification(
                id: waitingID,
                title: L10n.format("notification.waiting.title", try h.summary(a).name),
                body: L10n.format("status.waiting.permissionTool", "Bash"),
                sound: true,
                token: a,
                category: nil
            )])
            h.route(a, .permissionRequest(tool: "Edit"))
            #expect(h.notifier.delivered.count == 1)

            h.route(a, .stop(lastAssistantMessage: "Done."))
            #expect(h.notifier.removed == [waitingID])
            #expect(h.notifier.shown[waitingID] == nil)

            h.activity.isActive = true
            h.waitPermission(a)
            #expect(h.notifier.delivered.count == 1)
            h.route(a, .stop(lastAssistantMessage: "Done."))
            #expect(h.notifier.removed == [waitingID, waitingID])

            h.activity.isActive = false
            h.saveNotifications { $0.sound = false }
            h.waitPermission(a)
            #expect(h.notifier.delivered.map(\.sound) == [true, false])

            h.route(a, .stop(lastAssistantMessage: "Done."))
            h.saveNotifications { $0.waiting = false }
            h.waitPermission(a)
            #expect(h.notifier.delivered.count == 2)
        }
    }

    @Test("done notification: answer line and turn duration while the process runs; sound follows the switch")
    func doneNotification() async throws {
        try await withHarness(live: true) { h in
            let a = try await h.newSession("a")
            try await h.waitStarts("a", count: 1)
            try await h.waitSessionStart(a)
            let start = h.clock.now
            h.route(a, .userPromptSubmit)
            h.clock.advance(by: 125)
            h.route(a, .stop(lastAssistantMessage: "All green.\nDetails follow."))
            let doneID = "done.\(a)"
            #expect(h.notifier.delivered(id: doneID) == [AttentionNotification(
                id: doneID,
                title: L10n.format("notification.done.title", try h.summary(a).name),
                body: L10n.format(
                    "notification.done.body", "All green.",
                    StatusPresentation.duration(from: start, to: start.addingTimeInterval(125))
                ),
                sound: true,
                token: a,
                category: nil
            )])

            h.saveNotifications { $0.sound = false }
            h.route(a, .userPromptSubmit)
            h.route(a, .stop(lastAssistantMessage: "Again."))
            #expect(h.notifier.delivered(id: doneID).map(\.sound) == [true, false])

            h.activity.isActive = true
            h.route(a, .userPromptSubmit)
            h.route(a, .stop(lastAssistantMessage: "Quiet."))
            #expect(h.notifier.delivered(id: doneID).count == 2)
        }
    }

    @Test("error notification for a process that failed on its own")
    func errorNotification() async throws {
        try await withHarness(live: true) { h in
            let folder = try h.folder("a")
            try Data("3".utf8).write(to: folder.appendingPathComponent(StubClaude.exitEarlyFileName))
            let a = try await h.newSession("a")
            let errorID = "error.\(a)"
            try await waitUntil("error notification") { !h.notifier.delivered(id: errorID).isEmpty }
            let summary = try h.summary(a)
            #expect(summary.status == .error(.exited(3)))
            #expect(h.notifier.delivered(id: errorID) == [AttentionNotification(
                id: errorID,
                title: L10n.format("notification.error.title", summary.name),
                body: try #require(StatusPresentation.failureText(summary)),
                sound: true,
                token: a,
                category: nil
            )])
            #expect(h.notifier.delivered(id: "done.\(a)") == [])
        }
    }

    @Test("closing a session removes its notifications")
    func closeRemovesNotifications() async throws {
        try await withHarness { h in
            let a = try await h.newSession("a")
            h.waitPermission(a)
            h.model.requestClose(a)
            #expect(h.notifier.removed == ["waiting.\(a)", "done.\(a)", "error.\(a)"])
            #expect(h.notifier.shown == [:])
        }
    }

    @Test("limit notification: one shared, count and body follow the sessions, removed at zero, not while active")
    func limitNotification() async throws {
        try await withHarness(live: true) { h in
            h.activity.isActive = true
            let (a, resetA) = try await h.interruptedByLimit("a", resetIn: 3600)
            #expect(h.notifier.delivered(id: "limit") == [])
            #expect(h.model.attention.deliveredLimit == nil)

            h.activity.isActive = false
            h.clock.advance(by: 5)
            let (b, resetB) = try await h.interruptedByLimit("b", resetIn: 7200)
            #expect(h.model.attention.deliveredLimit == .init(count: 2, resumeAt: nil))
            #expect(h.notifier.delivered(id: "limit") == [AttentionNotification(
                id: "limit",
                title: L10n.plural("notification.limit.title", 2),
                body: L10n.plural("notification.limit.manual", 2),
                sound: true,
                token: nil,
                category: nil
            )])

            h.enableAutoResume()
            let resumeAt = resetA.addingTimeInterval(LimitResumePlanner.grace)
            #expect(h.model.attention.deliveredLimit == .init(count: 2, resumeAt: resumeAt))
            #expect(h.notifier.delivered(id: "limit").last == AttentionNotification(
                id: "limit",
                title: L10n.plural("notification.limit.title", 2),
                body: L10n.plural(
                    "notification.limit.resumes",
                    2,
                    StatusPresentation.time(resumeAt, now: h.clock.now, timeZone: h.timeZone)
                ),
                sound: true,
                token: nil,
                category: .limit
            ))

            h.model.close(a)
            #expect(h.model.attention.deliveredLimit == .init(
                count: 1, resumeAt: resetB.addingTimeInterval(LimitResumePlanner.grace)
            ))
            #expect(h.notifier.delivered(id: "limit").count == 3)
            h.activity.isActive = true
            h.model.close(b)
            #expect(h.model.attention.deliveredLimit == nil)
            #expect(h.notifier.removed.last == "limit")
            #expect(h.notifier.shown["limit"] == nil)
        }
    }

    @Test("a delivered limit notification is removed, not replaced, once the limit switch is off")
    func limitNotificationFollowsItsSwitch() async throws {
        try await withHarness(live: true) { h in
            _ = try await h.interruptedByLimit("a", resetIn: 3600)
            #expect(h.notifier.delivered(id: "limit").count == 1)

            h.saveNotifications { $0.limit = false }
            #expect(h.model.attention.deliveredLimit == nil)
            #expect(h.notifier.removed.last == "limit")

            h.clock.advance(by: 5)
            _ = try await h.interruptedByLimit("b", resetIn: 7200)
            #expect(h.notifier.delivered(id: "limit").count == 1)
            #expect(h.notifier.shown["limit"] == nil)
        }
    }

    // MARK: Clicks

    @Test("a click opens its session; a click for a closed session only activates the app")
    func clickOpensSession() async throws {
        try await withHarness { h in
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            let c = try await h.newSession("c")
            h.model.select(b)
            h.notifier.respond(.open(a))
            try await waitUntil("click handled") { h.activity.activations == 1 }
            #expect(h.model.selectedToken == a)

            h.model.select(b)
            h.model.requestClose(c)
            h.notifier.respond(.open(c))
            try await waitUntil("click handled") { h.activity.activations == 2 }
            #expect(h.model.selectedToken == b)
        }
    }

    @Test("limit click opens the session longest in limit; Don't resume opts out every session in limit")
    func limitClickAndAction() async throws {
        try await withHarness(live: true) { h in
            h.enableAutoResume()
            let (a, _) = try await h.interruptedByLimit("a", resetIn: 3600)
            h.clock.advance(by: 5)
            let (b, _) = try await h.interruptedByLimit("b", resetIn: 3600)
            let other = try await h.newSession("c")
            h.model.select(other)
            #expect(h.notifier.delivered(id: "limit").last?.category == .limit)

            h.notifier.respond(.openLimit)
            try await waitUntil("limit click handled") { h.activity.activations == 1 }
            #expect(h.model.selectedToken == a)

            h.notifier.respond(.dontResumeLimit)
            try await waitUntil("action handled") { h.model.attention.optedOut == [a, b] }
            #expect(h.activity.activations == 1)
            #expect(h.model.attention.deliveredLimit == .init(count: 2, resumeAt: nil))
            #expect(h.notifier.delivered(id: "limit").last?.category == nil)
            #expect(h.model.limitNotice(of: a)?.autoResume == .optedOut)
            #expect(h.model.limitNotice(of: b)?.autoResume == .optedOut)
        }
    }

    // MARK: Authorization

    @Test("authorization is requested at start when a notification kind is on")
    func authorizationAtStart() async throws {
        try await withHarness { h in
            try await waitUntil("authorization") { h.model.notificationAuthorization == .authorized }
            #expect(h.notifier.authorizationRequests == 1)
        }
    }

    @Test("with every kind off only the state is read; Save turning one on asks; denied shows the hint")
    func authorizationAfterSave() async throws {
        var state = WorkspaceState()
        state.settings.notifications = NotificationSettings(waiting: false, done: false, error: false, limit: false)
        try await withHarness(store: MemoryWorkspaceStore(state)) { h in
            try await waitUntil("authorization read") { h.model.notificationAuthorization == .authorized }
            #expect(h.notifier.authorizationRequests == 0)

            h.notifier.state = .denied
            h.saveNotifications { $0.sound = false }
            h.saveNotifications { $0.done = true }
            try await waitUntil("authorization requested") { h.model.notificationAuthorization == .denied }
            #expect(h.notifier.authorizationRequests == 1)

            h.saveNotifications { $0.done = true }
            h.saveNotifications { $0.limit = true }
            try await waitUntil("second request") { h.notifier.authorizationRequests == 2 }
            #expect(h.model.notificationAuthorization == .denied)

            h.model.openNotificationSettings()
            #expect(h.urlOpener.opened == [
                URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!,
            ])
        }
    }

    @Test("a process without an app bundle gets the unavailable notifier")
    func unavailableWithoutBundle() async throws {
        let notifier = Notifiers.forCurrentProcess()
        #expect(notifier is UnavailableNotifier)
        #expect(await notifier.requestAuthorization() == .unavailable)
        #expect(await notifier.authorization() == .unavailable)
    }
}
