import Darwin
import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

extension AppHarness {
    /// `/clear` as Claude Code reports it: `SessionEnd` with the old id, then `SessionStart` with `newID`.
    func clear(_ token: String, newID: String) {
        route(token, .sessionEnd(reason: "clear"))
        route(token, .sessionStart(source: "clear"), sessionID: newID)
    }
}

@Suite("Conversations ended by /clear in the history")
@MainActor
struct ClearHistoryTests {
    @Test("a prompted conversation ended by /clear becomes a history record; the row follows the new id")
    func clearRecordsTheConversation() async throws {
        try await withHarness(live: true) { h in
            let rowStart = h.clock.now
            let (a, _) = try await h.startPrompted("a")
            h.setTitle(a, "\u{2733} Fix login")
            h.route(a, .userPromptSubmit)
            h.route(a, .stop(lastAssistantMessage: "Login fixed.\nDetails follow."))
            h.clock.advance(by: 300)
            let clearedAt = h.clock.now
            h.clear(a, newID: "after-clear")
            h.setTitle(a, "\u{2733} Claude Code")

            let record = try #require(h.model.history.first)
            #expect(h.model.history.count == 1)
            #expect(record.id != a)
            #expect(record.resumeSessionID == a)
            #expect(record.outcome == .done)
            #expect(record.startedAt == rowStart)
            #expect(record.endedAt == clearedAt)
            #expect(record.lastActivity == .answer("Login fixed."))
            #expect(record.name == "Fix login")
            #expect(record.folder == ProjectPath.standardize(try h.folder("a").path))
            #expect(h.model.isLive(a))
            #expect(try await h.savedOpenRows().map(\.isPrompted) == [false])

            h.clock.advance(by: 5)
            h.route(a, .userPromptSubmit)
            h.setTitle(a, "\u{2733} Write docs")
            h.route(a, .stop(lastAssistantMessage: "Docs written."))
            #expect(h.model.history.first?.name == "Fix login")
            let current = try #require(try await h.savedOpenRows().first?.record)
            #expect(current.id == a)
            #expect(current.resumeSessionID == "after-clear")
            #expect(current.startedAt == clearedAt)
            #expect(h.model.session(a)?.startedAt == rowStart)
        }
    }

    @Test("/clear drops the Claude title: the row shows the folder until the new conversation's title arrives")
    func clearResetsTheRowName() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            let session = try #require(h.model.session(a))
            let folderName = try h.folder("a").lastPathComponent
            h.setTitle(a, "\u{2733} One")
            #expect(h.model.displayName(of: session) == "One")

            h.route(a, .sessionEnd(reason: "clear"))
            h.setTitle(a, "\u{2733} Claude Code")
            h.route(a, .sessionStart(source: "clear"), sessionID: "after-clear")
            #expect(h.model.displayName(of: session) == folderName)
            #expect(h.model.history.map(\.name) == ["One"])

            h.setTitle(a, "\u{2733} Two")
            #expect(h.model.displayName(of: session) == "Two")
        }
    }

    @Test("/clear keeps a name the user gave the row")
    func clearKeepsTheUserName() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            let session = try #require(h.model.session(a))
            h.setTitle(a, "\u{2733} One")
            #expect(h.model.rename(.session(a), to: "Night build"))

            h.route(a, .sessionEnd(reason: "clear"))
            h.setTitle(a, "\u{2733} Claude Code")
            h.route(a, .sessionStart(source: "clear"), sessionID: "after-clear")
            #expect(h.model.displayName(of: session) == "Night build")
            #expect(h.model.history.map(\.name) == ["Night build"])

            h.setTitle(a, "\u{2733} Two")
            #expect(h.model.displayName(of: session) == "Night build")
        }
    }

    @Test("/clear of an unprompted conversation also drops the Claude title")
    func unpromptedClearResetsTheRowName() async throws {
        try await withHarness(live: true) { h in
            let a = try await h.newSession("a")
            try await h.waitSessionStart(a)
            let session = try #require(h.model.session(a))
            h.setTitle(a, "\u{2733} One")
            #expect(h.model.displayName(of: session) == "One")

            h.clear(a, newID: "after-clear")
            #expect(h.model.history == [])
            #expect(h.model.displayName(of: session) == (try h.folder("a").lastPathComponent))
        }
    }

    @Test("history Resume of a clear record starts --resume <old id> in a new row while the old row keeps running")
    func resumeClearRecord() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            h.clear(a, newID: "after-clear")
            h.route(a, .userPromptSubmit, sessionID: "after-clear")
            h.model.select(a)
            let record = try #require(h.model.history.first)

            await h.model.resumeFromHistory(record.id)
            let b = try h.newToken(except: [a])
            try await h.waitStarts("a", count: 2)
            #expect(try h.starts(in: "a").last == ["--resume", a] + h.settingsArgument(b))
            #expect(h.model.history == [])
            #expect(h.model.isLive(a))
            #expect(h.model.session(a)?.tracker?.currentSessionID == "after-clear")
            #expect(h.model.selectedToken == b)
        }
    }

    @Test("/clear before any prompt writes no history record")
    func clearWithoutPrompt() async throws {
        try await withHarness(live: true) { h in
            let a = try await h.newSession("a")
            try await h.waitSessionStart(a)
            h.clear(a, newID: "after-clear")
            #expect(h.model.history == [])
            h.model.close(a)
            #expect(h.model.history == [])
        }
    }

    @Test("a conversation resumed from the history and cleared without a new prompt is recorded without an answer")
    func resumedThenCleared() async throws {
        try await withHarness(live: true) { h in
            let folder = try h.folder("a")
            h.seedHistory([h.record(in: folder, resumeID: "old-id", name: "Old work")])
            await h.model.resumeFromHistory(try #require(h.model.history.first).id)
            let a = try h.newToken(except: [])
            try await h.waitSessionStart(a)
            let resumedAt = h.clock.now
            h.clock.advance(by: 60)
            h.clear(a, newID: "after-clear")

            let record = try #require(h.model.history.first)
            #expect(h.model.history.count == 1)
            #expect(record.resumeSessionID == "old-id")
            #expect(record.lastActivity == nil)
            #expect(record.startedAt == resumedAt)
            #expect(record.endedAt == resumedAt.addingTimeInterval(60))
            #expect(try await h.savedOpenRows().map(\.isPrompted) == [false])
        }
    }

    @Test("two clears give two records, newest first, the second without the first one's answer")
    func twoClears() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            h.clock.advance(by: 100)
            let firstClear = h.clock.now
            h.clear(a, newID: "second")
            h.route(a, .userPromptSubmit)
            h.clock.advance(by: 50)
            let secondClear = h.clock.now
            h.clear(a, newID: "third")

            #expect(h.model.history.map(\.resumeSessionID) == ["second", a])
            let second = h.model.history[0]
            let first = h.model.history[1]
            #expect(first.lastActivity == .answer("Done."))
            #expect(second.lastActivity == nil)
            #expect(first.endedAt == firstClear)
            #expect(second.startedAt == firstClear)
            #expect(second.endedAt == secondClear)
        }
    }

    @Test("a row whose prompted conversations are all in the history has no record, also after a relaunch")
    func archivedRowHasNoRecord() async throws {
        try await withHarness(live: true) { h in
            let (a, pid) = try await h.startPrompted("a")
            h.clear(a, newID: "after-clear")
            #expect(try await h.savedOpenRows().map(\.isPrompted) == [false])
            kill(pid, SIGKILL)
            try await h.waitEnded(a)
            h.model.resume(a)
            try await h.waitStarts("a", count: 2)
            try await h.waitSessionStart(a)
            #expect(try await h.savedOpenRows().map(\.isPrompted) == [false])
            h.model.close(a)
            #expect(h.model.history.map(\.resumeSessionID) == [a])
        }
    }

    @Test("an in-terminal /resume back to a cleared conversation takes its record out of the history")
    func inTerminalResumeReentersTheRecord() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            h.clear(a, newID: "after-clear")
            #expect(h.model.history.map(\.resumeSessionID) == [a])
            h.route(a, .sessionEnd(reason: "resume"))
            h.route(a, .sessionStart(source: "resume"), sessionID: a)
            #expect(h.model.history == [])
            let current = try #require(try await h.savedOpenRows().first)
            #expect(current.isPrompted)
            #expect(current.record.resumeSessionID == a)

            h.model.close(a)
            #expect(h.model.history.map(\.resumeSessionID) == [a])
        }
    }

    @Test("without signals the row is recorded as before and no clear record exists")
    func noSignals() async throws {
        try await withHarness(live: true) { h in
            try PauseAndResumeTests.blockSignals(in: h.folder("a"))
            let rowStart = h.clock.now
            let a = try await h.newSession("a")
            try await h.waitStarts("a", count: 1)
            h.clock.advance(by: 30)
            #expect(try await h.savedOpenRows().map(\.record.id) == [a])
            #expect(try await h.savedOpenRows().map(\.isPrompted) == [true])
            h.model.close(a)
            #expect(h.model.history.count == 1)
            #expect(h.model.history.first?.id == a)
            #expect(h.model.history.first?.startedAt == rowStart)
        }
    }
}
