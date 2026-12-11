import Darwin
import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

extension AppHarness {
    /// A history or offer record of a session in `folder`.
    func record(
        in folder: URL,
        resumeID: String?,
        name: String = "Old session",
        groupID: GroupID? = nil,
        isIndependent: Bool = false,
        userName: String? = nil,
        outcome: SessionOutcome = .done,
        endedAt: Date? = nil
    ) -> SessionRecord {
        let end = endedAt ?? clock.now.addingTimeInterval(-3600)
        return SessionRecord(
            resumeSessionID: resumeID,
            folder: ProjectPath.standardize(folder.path),
            workingRoot: ProjectPath.standardize(folder.path),
            isIndependent: isIndependent,
            groupID: groupID,
            userName: userName,
            name: name,
            lastActivity: .answer("Done."),
            outcome: outcome,
            startedAt: end.addingTimeInterval(-600),
            endedAt: end
        )
    }

    func seedHistory(_ records: [SessionRecord]) {
        model.archive.update { $0.history = records }
    }

    /// The only session that is not `except`.
    func newToken(except old: Set<String>) throws -> String {
        let fresh = model.sessions.map(\.token).filter { !old.contains($0) }
        try #require(fresh.count == 1)
        return fresh[0]
    }
}

@Suite("History: recording on close and resume from the history")
@MainActor
struct HistoryTests {
    // MARK: Recording

    @Test("closing an idle session after its answer records done with the answer line and every field")
    func closeRecordsDone() async throws {
        try await withHarness(live: true) { h in
            let shop = try h.addGroup("Shop")
            let start = h.clock.now
            let (a, _) = try await h.startPrompted("a")
            h.model.moveSession(a, to: .group(shop))
            #expect(h.model.rename(.session(a), to: "Fix checkout"))
            let open = try await h.savedOpenRows()
            #expect(open.map(\.record.id) == [a])
            #expect(open.first?.record.name == "Fix checkout")
            h.clock.advance(by: 600)

            h.model.close(a)
            let folder = ProjectPath.standardize(try h.folder("a").path)
            #expect(h.model.archive.archive.openRows == [])
            #expect(h.model.history == [SessionRecord(
                id: a,
                resumeSessionID: a,
                folder: folder,
                workingRoot: folder,
                isIndependent: false,
                groupID: shop,
                userName: "Fix checkout",
                name: "Fix checkout",
                lastActivity: .answer("Done."),
                outcome: .done,
                startedAt: start,
                endedAt: start.addingTimeInterval(600),
                baseline: nil
            )])
        }
    }

    @Test("closing a live session mid-turn records stopped with its last tool")
    func closeMidTurnRecordsStopped() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            h.route(a, .userPromptSubmit)
            h.route(a, .preToolUse(tool: "Bash", summary: "npm test -- --runInBand"), toolUseID: "t1")
            h.model.close(a)
            let record = try #require(h.model.history.first)
            #expect(record.outcome == .stopped)
            #expect(record.lastActivity == .tool(name: "Bash", summary: "npm test -- --runInBand"))
            #expect(HistoryLastLine(record) == .stoppedDuring("Bash(npm test -- --runInBand)"))
        }
    }

    @Test("a stop at idle then close records done; a stop mid-turn then close records stopped")
    func stoppedThenClosed() async throws {
        try await withHarness(live: true) { h in
            let (idle, _) = try await h.startPrompted("idle")
            let (busy, _) = try await h.startPrompted("busy")
            h.route(busy, .userPromptSubmit)
            h.route(busy, .preToolUse(tool: "Edit", summary: "Sources/App.swift"), toolUseID: "t1")
            h.model.confirm(.stop(idle))
            h.model.confirm(.stop(busy))
            try await h.waitEnded(idle)
            try await h.waitEnded(busy)
            #expect(h.model.session(idle)?.status == .ended)
            #expect(h.model.session(busy)?.status == .ended)

            h.model.close(idle)
            h.model.close(busy)
            let byID = Dictionary(uniqueKeysWithValues: h.model.history.map { ($0.id, $0) })
            #expect(byID[idle]?.outcome == .done)
            #expect(byID[idle]?.lastActivity == .answer("Done."))
            #expect(byID[busy]?.outcome == .stopped)
            #expect(byID[busy]?.lastActivity == .tool(name: "Edit", summary: "Sources/App.swift"))
        }
    }

    @Test("an error records its exit code; a failed resume leaves no resumable id")
    func errorWithExitCode() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            try await h.pauseIdle(a)
            try "3".write(
                to: try h.folder("a").appendingPathComponent(StubClaude.exitEarlyFileName), atomically: true, encoding: .utf8
            )
            h.model.resume(a)
            try await waitUntil("resume ended") { h.model.session(a)?.status == .error(.exited(3)) }
            h.model.close(a)
            let record = try #require(h.model.history.first)
            #expect(record.outcome == .error)
            #expect(record.lastActivity == .failure(.exitCode(3), text: nil))
            #expect(record.resumeSessionID == nil)
            #expect(HistoryLastLine(record) == .error(.exitCode(3), text: nil))
            #expect(h.model.historyAction(of: record) == .startNew)
        }
    }

    @Test("a StopFailure error records its text; a limit records the tool it cut; a pause records paused")
    func errorLimitPaused() async throws {
        try await withHarness(live: true) { h in
            let (failed, _) = try await h.startPrompted("failed")
            let (limited, _) = try await h.startPrompted("limited")
            let (paused, _) = try await h.startPrompted("paused")
            h.route(failed, .userPromptSubmit)
            h.route(failed, .stopFailure(.serverError, details: "Connection lost"))
            h.route(limited, .userPromptSubmit)
            h.route(limited, .preToolUse(tool: "Edit", summary: "azure-pipelines.yml"), toolUseID: "t1")
            h.route(limited, .stopFailure(.rateLimit, details: nil))
            #expect(h.model.session(limited)?.status == .limit(resetsAt: nil))
            try await h.pauseIdle(paused)

            for token in [failed, limited, paused] {
                h.model.close(token)
            }
            let byID = Dictionary(uniqueKeysWithValues: h.model.history.map { ($0.id, $0) })
            #expect(byID[failed]?.outcome == .error)
            #expect(byID[failed]?.lastActivity == .failure(.stopFailure("server_error"), text: "Connection lost"))
            #expect(byID[limited]?.outcome == .limit)
            #expect(byID[limited]?.lastActivity == .tool(name: "Edit", summary: "azure-pipelines.yml"))
            #expect(byID[paused]?.outcome == .paused)
            #expect(byID[paused]?.lastActivity == nil)
            #expect(byID[paused]?.resumeSessionID == paused)
            #expect(byID[failed].map(HistoryLastLine.init) == .error(.stopFailure("server_error"), text: "Connection lost"))
            #expect(byID[failed].map { HistoryLastLine($0).text } == "Connection lost")
            #expect(byID[limited].map(HistoryLastLine.init) == .limitAt("Edit(azure-pipelines.yml)"))
            #expect(byID[paused].map(HistoryLastLine.init) == .paused)
        }
    }

    @Test("the record's start is the start of the last run; the header's since stays the row start")
    func recordStartsAtLastRun() async throws {
        try await withHarness(live: true) { h in
            let rowStart = h.clock.now
            let (a, _) = try await h.startPrompted("a")
            try await h.pauseIdle(a)
            h.clock.advance(by: 3600)
            let resumedAt = h.clock.now
            h.model.resume(a)
            try await h.waitStarts("a", count: 2)
            try await h.waitSessionStart(a)
            h.route(a, .userPromptSubmit)
            h.route(a, .stop(lastAssistantMessage: "Done again."))
            h.clock.advance(by: 120)
            #expect(h.model.session(a)?.startedAt == rowStart)

            h.model.close(a)
            let record = try #require(h.model.history.first)
            #expect(record.startedAt == resumedAt)
            #expect(record.endedAt == resumedAt.addingTimeInterval(120))
            #expect(StatusPresentation.duration(from: record.startedAt, to: record.endedAt)
                == StatusPresentation.duration(from: resumedAt, to: resumedAt.addingTimeInterval(120)))
            #expect(StatusPresentation.duration(from: record.startedAt, to: record.endedAt)
                != StatusPresentation.duration(from: rowStart, to: record.endedAt))
        }
    }

    @Test("a session without a prompt adds no history entry")
    func noPromptNoRecord() async throws {
        try await withHarness(live: true) { h in
            let a = try await h.newSession("a")
            try await h.waitSessionStart(a)
            #expect(try await h.savedOpenRows().map(\.isPrompted) == [false])
            h.model.close(a)
            #expect(h.model.history == [])
            #expect(h.model.archive.archive.openRows == [])
        }
    }

    @Test("a session without signals is recorded as resumable")
    func noSignalsResumable() async throws {
        try await withHarness(live: true) { h in
            try PauseAndResumeTests.blockSignals(in: h.folder("a"))
            let a = try await h.newSession("a")
            try await h.waitStarts("a", count: 1)
            h.model.close(a)
            let record = try #require(h.model.history.first)
            #expect(record.resumeSessionID == a)
            #expect(h.model.historyAction(of: record) == .resume)
        }
    }

    // MARK: Last line texts

    @Test("last lines per outcome with and without a tool")
    func lastLines() throws {
        let base = SessionRecord(
            resumeSessionID: nil, folder: "/tmp/x", name: "x", outcome: .done,
            startedAt: Date(timeIntervalSince1970: 0), endedAt: Date(timeIntervalSince1970: 60)
        )
        func line(_ outcome: SessionOutcome, _ activity: RecordedActivity?) -> HistoryLastLine {
            var record = base
            record.outcome = outcome
            record.lastActivity = activity
            return HistoryLastLine(record)
        }
        #expect(line(.done, .answer("14 files generated")) == .done(answer: "14 files generated"))
        #expect(line(.done, .answer("14 files generated")).text == "\u{2713} 14 files generated")
        #expect(line(.done, nil) == .done(answer: nil))
        #expect(line(.done, nil).text == "\u{2713}")
        #expect(line(.stopped, .tool(name: "Bash", summary: "npm test")) == .stoppedDuring("Bash(npm test)"))
        #expect(line(.stopped, .tool(name: "Read", summary: nil)) == .stoppedDuring("Read"))
        #expect(line(.stopped, nil) == .stopped)
        #expect(line(.limit, .tool(name: "Edit", summary: "a.yml")) == .limitAt("Edit(a.yml)"))
        #expect(line(.limit, nil) == .limit)
        #expect(line(.error, .failure(.signal(9), text: nil)) == .error(.signal(9), text: nil))
        #expect(line(.error, .failure(.exitCode(2), text: "boom")).text == "boom")
        #expect(line(.error, nil) == .error(nil, text: nil))
        #expect(line(.paused, .answer("ignored")) == .paused)
    }

    // MARK: Resume and Start new

    @Test("history Resume runs claude --resume <id> --settings in the recorded folder, group and user name")
    func resumeFromHistory() async throws {
        try await withHarness(live: true) { h in
            let shop = try h.addGroup("Shop")
            let (a, _) = try await h.startPrompted("a")
            h.model.moveSession(a, to: .group(shop))
            #expect(h.model.rename(.session(a), to: "Night build"))
            h.model.close(a)
            let entry = try #require(h.model.history.first)
            h.model.showMainScreen(.history)

            await h.model.resumeFromHistory(entry.id)
            let b = try h.newToken(except: [])
            try await h.waitStarts("a", count: 2)
            let argv = try #require(try h.starts(in: "a").last)
            #expect(argv == ["--resume", a] + h.settingsArgument(b))
            #expect(!argv.contains("--session-id"))
            #expect(h.model.session(b)?.folder.path == ProjectPath.standardize(try h.folder("a").path))
            #expect(h.model.groupID(of: b) == shop)
            #expect(h.model.userNames[b] == "Night build")
            #expect(h.model.selectedToken == b)
            #expect(h.model.mainScreen == .sessions)
            #expect(h.model.history == [])
            try await h.waitSessionStart(b)
            #expect(h.model.session(b)?.canResume == true)
        }
    }

    @Test("a recorded group that is gone starts Ungrouped; an independent record starts Independent")
    func goneGroup() async throws {
        try await withHarness(live: true) { h in
            let project = try h.folder("p")
            let independent = h.home.appendingPathComponent("claude-sessions/2026-12-01-notes", isDirectory: true)
            try FileManager.default.createDirectory(at: independent, withIntermediateDirectories: true)
            let projectRecord = h.record(in: project, resumeID: "id-p", groupID: GroupID())
            let independentRecord = h.record(in: independent, resumeID: "id-i", groupID: GroupID(), isIndependent: true)
            h.seedHistory([projectRecord, independentRecord])

            await h.model.resumeFromHistory(projectRecord.id)
            let p = try h.newToken(except: [])
            await h.model.resumeFromHistory(independentRecord.id)
            let i = try h.newToken(except: [p])
            #expect(h.model.bucket(of: p) == .ungrouped)
            #expect(h.model.bucket(of: i) == .independent)
            #expect(h.model.session(i)?.isIndependent == true)
            try await h.waitStarts("p", count: 1)
            #expect(try h.starts(in: "p").last == ["--resume", "id-p"] + h.settingsArgument(p))
        }
    }

    @Test("a history resume that exits 1 before Claude Code's session start offers Restart next")
    func failedHistoryResume() async throws {
        try await withHarness(live: true) { h in
            let folder = try h.folder("a")
            try "1".write(to: folder.appendingPathComponent(StubClaude.exitEarlyFileName), atomically: true, encoding: .utf8)
            let entry = h.record(in: folder, resumeID: "never-prompted")
            h.seedHistory([entry])
            await h.model.resumeFromHistory(entry.id)
            let b = try h.newToken(except: [])
            try await waitUntil("resume ended") { h.model.session(b)?.status == .error(.exited(1)) }
            #expect(h.model.session(b)?.resumeAction == .restart)

            try FileManager.default.removeItem(at: folder.appendingPathComponent(StubClaude.exitEarlyFileName))
            h.model.resume(b)
            try await h.waitStarts("a", count: 2)
            #expect(try h.starts(in: "a").last == ["--session-id", h.launchToken(of: b)] + h.settingsArgument(b))
        }
    }

    @Test("Start new launches --session-id in the folder and removes the entry")
    func startNew() async throws {
        try await withHarness(live: true) { h in
            let entry = h.record(in: try h.folder("a"), resumeID: nil, userName: "Notes")
            h.seedHistory([entry])
            #expect(h.model.historyAction(of: entry) == .startNew)
            h.model.startNewFromHistory(entry.id)
            let b = try h.newToken(except: [])
            try await h.waitStarts("a", count: 1)
            #expect(try h.starts(in: "a").last == ["--session-id", b] + h.settingsArgument(b))
            #expect(h.model.userNames[b] == "Notes")
            #expect(h.model.history == [])
        }
    }

    @Test("an entry whose folder is gone shows Folder missing and starts nothing")
    func folderMissing() async throws {
        try await withHarness(live: true) { h in
            let gone = h.root.appendingPathComponent("projects/gone", isDirectory: true)
            let entry = h.record(in: gone, resumeID: "id-gone")
            let fresh = h.record(in: gone, resumeID: nil)
            h.seedHistory([entry, fresh])
            #expect(h.model.historyAction(of: entry) == .blocked(.folderMissing))
            #expect(h.model.historyAction(of: fresh) == .blocked(.folderMissing))
            await h.model.resumeFromHistory(entry.id)
            h.model.startNewFromHistory(fresh.id)
            #expect(h.model.sessions.isEmpty)
            #expect(h.model.history.map(\.id) == [entry.id, fresh.id])
        }
    }

    @Test("an id already open in a row only reveals that row")
    func idAlreadyOpen() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            let (b, _) = try await h.startPrompted("b")
            let entry = h.record(in: try h.folder("a"), resumeID: a)
            h.seedHistory([entry])
            h.model.select(b)
            h.model.showMainScreen(.history)

            await h.model.resumeFromHistory(entry.id)
            #expect(h.model.sessions.map(\.token) == [a, b])
            #expect(h.model.selectedToken == a)
            #expect(h.model.mainScreen == .sessions)
            #expect(h.model.history.map(\.id) == [entry.id])
            #expect(try h.starts(in: "a").count == 1)
        }
    }

    @Test("an id running in a process outside Stellwerk is not started and the row names the pid")
    func runningElsewhere() async throws {
        try await withHarness(live: true) { h in
            let entry = h.record(in: try h.folder("a"), resumeID: "elsewhere-id")
            h.seedHistory([entry])
            try h.writeAgents([(pid: 4242, sessionID: "elsewhere-id", status: "idle")])

            await h.model.resumeFromHistory(entry.id)
            #expect(h.model.sessions.isEmpty)
            #expect(h.model.historyAction(of: entry) == .blocked(.runningElsewhere(pid: 4242)))
            #expect(h.model.history.map(\.id) == [entry.id])
            #expect(try h.starts(in: "a") == [])

            try h.writeAgents([(pid: Int32, sessionID: String, status: String)]())
            await h.model.resumeFromHistory(entry.id)
            let b = try h.newToken(except: [])
            try await h.waitStarts("a", count: 1)
            #expect(try h.starts(in: "a").last == ["--resume", "elsewhere-id"] + h.settingsArgument(b))
            #expect(h.model.history == [])
        }
    }

    @Test("a failing agents probe lets the resume proceed")
    func probeFailureProceeds() async throws {
        try await withHarness(live: true) { h in
            let entry = h.record(in: try h.folder("a"), resumeID: "some-id")
            h.seedHistory([entry])
            try Data("not json".utf8).write(to: h.agentsFile)
            await h.model.resumeFromHistory(entry.id)
            let b = try h.newToken(except: [])
            try await h.waitStarts("a", count: 1)
            #expect(try h.starts(in: "a").last == ["--resume", "some-id"] + h.settingsArgument(b))
        }
    }

    @Test("Remove from history drops the entry")
    func removeFromHistory() async throws {
        try await withHarness { h in
            let folder = try h.folder("a")
            let first = h.record(in: folder, resumeID: "one")
            let second = h.record(in: folder, resumeID: "two")
            h.seedHistory([first, second])
            h.model.removeFromHistory(first.id)
            #expect(h.model.history.map(\.id) == [second.id])
        }
    }

    // MARK: Screen and presentation

    @Test("the main screen follows the History entry, the switch, a start and a reveal")
    func mainScreenSwitches() async throws {
        try await withHarness(live: true) { h in
            #expect(h.model.mainScreen == .sessions)
            h.model.showMainScreen(.history)
            #expect(h.model.mainScreen == .history)
            let a = try await h.newSession("a")
            #expect(h.model.mainScreen == .sessions)
            h.model.showMainScreen(.history)
            h.model.reveal(a)
            #expect(h.model.mainScreen == .sessions)
            h.model.showMainScreen(.history)
            h.model.select(a)
            #expect(h.model.mainScreen == .sessions)
        }
    }

    @Test("sections, filters and row labels of the history in Europe/Berlin")
    func sectionsAndFilters() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let projectA = try h.folder("webshop")
            let projectB = try h.folder("portal")
            let notes = try h.folder("notes")
            let today = h.record(in: projectA, resumeID: "1", groupID: shop, endedAt: h.clock.now.addingTimeInterval(-60))
            let yesterday = h.record(in: projectB, resumeID: "2", endedAt: h.clock.now.addingTimeInterval(-86_400))
            let independent = h.record(
                in: notes, resumeID: "3", isIndependent: true, endedAt: h.clock.now.addingTimeInterval(-4 * 86_400)
            )
            h.seedHistory([independent, yesterday, today])

            #expect(h.model.historySections.flatMap(\.records).map(\.id) == [today.id, yesterday.id, independent.id])
            #expect(h.model.historySections.map(\.kind).prefix(2) == [.today, .yesterday])
            h.model.historyFilter = HistoryFilter(project: .project(projectA.path))
            #expect(h.model.historySections.flatMap(\.records).map(\.id) == [today.id])
            h.model.historyFilter = HistoryFilter(project: .noProject)
            #expect(h.model.historySections.flatMap(\.records).map(\.id) == [independent.id])
            h.model.historyFilter = HistoryFilter(group: .group(shop))
            #expect(h.model.historySections.flatMap(\.records).map(\.id) == [today.id])
            h.model.historyFilter = HistoryFilter(group: .noGroup)
            #expect(h.model.historySections.flatMap(\.records).map(\.id) == [yesterday.id])
            h.model.historyFilter = HistoryFilter(group: .independent)
            #expect(h.model.historySections.flatMap(\.records).map(\.id) == [independent.id])

            let labels = h.model.historyProjectLabels
            #expect(HistoryPresentation.projectLabel(today, labels: labels) == "webshop")
            #expect(HistoryPresentation.projectLabel(independent, labels: labels) == L10n.string("history.noProject"))
            let groups = h.model.workspace.state.groups
            #expect(HistoryPresentation.groupLabel(today, groups: groups) == "Shop")
            #expect(HistoryPresentation.groupLabel(yesterday, groups: groups) == L10n.string("history.noGroup"))
            #expect(HistoryPresentation.groupLabel(independent, groups: groups) == L10n.string("section.independent"))
            #expect(h.model.historyProjects.map(\.label) == ["portal", "webshop"])
        }
    }

    @Test("the harness keeps snapshots below its temp folder and git answers not a repository")
    func testIsolation() async throws {
        try await withHarness { h in
            let temp = ProjectPath.standardize(FileManager.default.temporaryDirectory.path)
            let root = ProjectPath.standardize(h.root.path)
            #expect(ProjectPath.isInside(root, folder: temp))
            #expect(ProjectPath.isInside(h.model.snapshotsRoot.path, folder: h.root.path))
            #expect(h.model.gitRunner.run(executable: "/usr/bin/git", arguments: ["rev-parse"], environment: [:], timeout: .seconds(1))?.exitStatus == 128)
        }
    }

    @Test("the quit alert counts working sessions, says their turn stops and that every session comes back; none for 0")
    func quitAlertText() throws {
        let support = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Support", isDirectory: true)
        let english = try #require(Bundle(url: support.appendingPathComponent("en.lproj", isDirectory: true)))
        let german = try #require(Bundle(url: support.appendingPathComponent("de.lproj", isDirectory: true)))
        func texts(_ working: Int, _ bundle: Bundle) -> [String]? {
            L10n.$bundle.withValue(bundle) { QuitAlert.texts(working: working).map { [$0.title, $0.message] } }
        }
        #expect(texts(0, english) == nil)
        #expect(texts(0, german) == nil)
        #expect(texts(1, english) == [
            "1 session is still working",
            "Quitting stops the current turn of 1 session.\n\n"
                + "Every session comes back at the next start; a stopped turn does not continue by itself.",
        ])
        #expect(texts(2, english) == [
            "2 sessions are still working",
            "Quitting stops the current turn of 2 sessions.\n\n"
                + "Every session comes back at the next start; a stopped turn does not continue by itself.",
        ])
        #expect(texts(1, german) == [
            "1 Sitzung arbeitet noch",
            "Beenden bricht die laufende Antwort von 1 Sitzung ab.\n\n"
                + "Alle Sitzungen kommen beim n\u{00E4}chsten Start zur\u{00FC}ck; eine abgebrochene Antwort wird nicht "
                + "von selbst fortgesetzt.",
        ])
        #expect(texts(2, german) == [
            "2 Sitzungen arbeiten noch",
            "Beenden bricht die laufende Antwort von 2 Sitzungen ab.\n\n"
                + "Alle Sitzungen kommen beim n\u{00E4}chsten Start zur\u{00FC}ck; eine abgebrochene Antwort wird nicht "
                + "von selbst fortgesetzt.",
        ])
    }
}
