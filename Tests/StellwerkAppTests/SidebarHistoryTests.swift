import Foundation
@testable import Stellwerk
import StellwerkCore
import Synchronization
import Testing

private final class Flag: Sendable {
    private let value = Mutex(false)

    var isSet: Bool { value.withLock { $0 } }

    func set() {
        value.withLock { $0 = true }
    }
}

extension AppHarness {
    var berlinCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    /// History ids per section key, in the sidebar's order.
    var sidebarHistoryIDs: [SectionKey: [String]] {
        Dictionary(uniqueKeysWithValues: model.sections.map { ($0.key, $0.history.map(\.id)) })
    }

    func saveSidebarHistory(show: Bool = true, period: SidebarHistoryPeriod) {
        var draft = model.workspace.state.settings
        draft.sidebarHistory = SidebarHistorySettings(show: show, period: period)
        model.saveSettings(draft)
    }
}

@Suite("Sidebar history: rows, selection, detail actions and menus")
@MainActor
struct SidebarHistoryTests {
    // MARK: Sections

    @Test("records go to their group, Ungrouped for a vanished group, Independent; newest first")
    func placement() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let a = try await h.newSession("a")
            h.model.moveSession(a, to: .group(shop))
            let inGroup = h.record(in: try h.folder("web"), resumeID: "1", name: "In shop", groupID: shop)
            let newer = h.record(
                in: try h.folder("web"), resumeID: "2", name: "Newer", groupID: shop,
                endedAt: h.clock.now.addingTimeInterval(-60)
            )
            let vanished = h.record(in: try h.folder("api"), resumeID: "3", groupID: GroupID())
            let independent = h.record(in: try h.folder("notes"), resumeID: "4", groupID: GroupID(), isIndependent: true)
            h.seedHistory([inGroup, vanished, independent, newer])

            #expect(h.model.sections.map(\.key) == [.independent, .group(shop), .ungrouped])
            #expect(h.sidebarHistoryIDs == [
                .independent: [independent.id],
                .group(shop): [newer.id, inGroup.id],
                .ungrouped: [vanished.id],
            ])
            let shopSection = try #require(h.model.sections.first { $0.key == .group(shop) })
            #expect(shopSection.sessions.map(\.token) == [a])
            #expect(shopSection.rowCount == 3)
            #expect(h.model.sessions.count == 1)
            #expect(h.model.visibleOrder == [a])
            #expect(h.model.sidebarProjectLabels[inGroup.folder] == "web")
            #expect(HistoryPresentation.projectLabel(independent, labels: h.model.sidebarProjectLabels)
                == L10n.string("history.noProject"))
        }
    }

    @Test("the 7-day window starts at midnight six days back in the app's zone; show off hides all")
    func periodEdgeAndShowOff() async throws {
        try await withHarness { h in
            let start = try #require(SidebarHistory.windowStart(of: .sevenDays, now: h.clock.now, calendar: h.berlinCalendar))
            let folder = try h.folder("a")
            let atStart = h.record(in: folder, resumeID: "edge", endedAt: start)
            let before = h.record(in: folder, resumeID: "before", endedAt: start.addingTimeInterval(-1))
            h.seedHistory([atStart, before])
            #expect(h.sidebarHistoryIDs == [.ungrouped: [atStart.id]])

            h.saveSidebarHistory(period: .all)
            #expect(h.sidebarHistoryIDs == [.ungrouped: [atStart.id, before.id]])
            h.saveSidebarHistory(show: false, period: .all)
            #expect(h.model.sections == [])
            #expect(h.model.history.count == 2)
        }
    }

    @Test("Save with history off or a shorter period changes the sections at once")
    func settingsApplyAtOnce() async throws {
        try await withHarness { h in
            #expect(h.model.workspace.state.settings.sidebarHistory == SidebarHistorySettings(show: true, period: .sevenDays))
            let threeDays = h.record(in: try h.folder("a"), resumeID: "1", endedAt: h.clock.now.addingTimeInterval(-3 * 86_400))
            h.seedHistory([threeDays])
            #expect(h.sidebarHistoryIDs == [.ungrouped: [threeDays.id]])

            h.model.openSettings()
            h.saveSidebarHistory(period: .today)
            h.model.closeSheet()
            #expect(h.model.sections == [])
            #expect(h.model.workspace.state.settings.sidebarHistory.period == .today)
            h.saveSidebarHistory(period: .thirtyDays)
            #expect(h.sidebarHistoryIDs == [.ungrouped: [threeDays.id]])
        }
    }

    @Test("the minute tick re-evaluates the period: a record moves out once its window has passed")
    func minuteTickMovesRecordOut() async throws {
        try await withHarness { h in
            let record = h.record(in: try h.folder("a"), resumeID: "1")
            h.seedHistory([record])
            #expect(h.sidebarHistoryIDs == [.ungrouped: [record.id]])

            let changed = Flag()
            withObservationTracking {
                _ = h.model.sections
            } onChange: {
                changed.set()
            }
            h.clock.advance(by: 7 * 86_400)
            #expect(!changed.isSet)
            h.minuteSleeper.fire()
            try await waitUntil("minute tick") { h.model.minuteTick == h.clock.now }
            #expect(changed.isSet)
            #expect(h.model.sections == [])
            #expect(h.minuteSleeper.requests.first == AppModel.minuteTickInterval)
        }
    }

    @Test("a record whose Claude session is open in a row is not a history row")
    func openConversationHidden() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            let open = h.record(in: try h.folder("a"), resumeID: a)
            let closed = h.record(in: try h.folder("a"), resumeID: "other")
            h.seedHistory([open, closed])
            #expect(h.model.sections.flatMap(\.history).map(\.id) == [closed.id])
        }
    }

    // MARK: Selection

    @Test("selecting a history row leaves no session selected; selecting a session ends it")
    func selectHistoryThenSession() async throws {
        try await withHarness { h in
            let a = try await h.newSession("a")
            let record = h.record(in: try h.folder("a"), resumeID: "1")
            h.seedHistory([record])
            h.model.showMainScreen(.history)

            h.model.selectHistory(record.id)
            #expect(h.model.selectedHistoryID == record.id)
            #expect(h.model.selectedHistoryRecord == record)
            #expect(h.model.mainScreen == .sessions)
            #expect(h.model.selectedToken == nil)
            #expect(h.model.selectedSession == nil)
            #expect(h.model.sessionsOnScreen.isEmpty)
            #expect(h.model.sessions.map(\.token) == [a])

            h.model.select(a)
            #expect(h.model.selectedHistoryID == nil)
            #expect(h.model.selectedToken == a)
        }
    }

    @Test("an id that is no sidebar history row is not selected")
    func selectUnknown() async throws {
        try await withHarness { h in
            let old = h.record(in: try h.folder("a"), resumeID: "1", endedAt: h.clock.now.addingTimeInterval(-40 * 86_400))
            h.seedHistory([old])
            h.model.selectHistory(old.id)
            #expect(h.model.selectedHistoryID == nil)
            h.model.selectHistory("missing")
            #expect(h.model.selectedHistoryID == nil)
        }
    }

    @Test("a plus menu start, closing a session and the history screen end the history selection")
    func startCloseAndScreenEndSelection() async throws {
        try await withHarness { h in
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            let record = h.record(in: try h.folder("x"), resumeID: "1")
            h.seedHistory([record])

            h.model.selectHistory(record.id)
            let c = try #require(h.model.startKnownProject(path: ProjectPath.standardize(try h.folder("a").path)))
            #expect(h.model.selectedHistoryID == nil)
            #expect(h.model.selectedToken == c)

            h.model.select(a)
            h.model.selectHistory(record.id)
            h.model.close(b)
            #expect(h.model.selectedHistoryID == nil)
            #expect(h.model.selectedToken == a)

            h.model.selectHistory(record.id)
            h.model.showMainScreen(.history)
            #expect(h.model.selectedHistoryID == nil)
        }
    }

    @Test("Remove, show off, an excluding period and a search without a match end the history selection")
    func recordLeavingEndsSelection() async throws {
        try await withHarness { h in
            let folder = try h.folder("a")
            let first = h.record(in: folder, resumeID: "1", name: "Checkout fix", endedAt: h.clock.now.addingTimeInterval(-2 * 86_400))
            let second = h.record(in: folder, resumeID: "2", name: "Login")
            h.seedHistory([first, second])

            h.model.selectHistory(second.id)
            h.model.removeFromHistory(second.id)
            #expect(h.model.selectedHistoryID == nil)
            #expect(h.model.history.map(\.id) == [first.id])

            h.model.selectHistory(first.id)
            h.saveSidebarHistory(show: false, period: .sevenDays)
            #expect(h.model.selectedHistoryID == nil)

            h.saveSidebarHistory(period: .sevenDays)
            h.model.selectHistory(first.id)
            h.saveSidebarHistory(period: .today)
            #expect(h.model.selectedHistoryID == nil)

            h.saveSidebarHistory(period: .sevenDays)
            h.model.selectHistory(first.id)
            h.model.searchQuery = "checkout"
            try await waitUntil("search kept") { h.model.sections.count == 1 }
            #expect(h.model.selectedHistoryID == first.id)
            h.model.searchQuery = "nothing"
            try await waitUntil("selection ended by search") { h.model.selectedHistoryID == nil }
            h.model.searchQuery = ""
            #expect(h.model.selectedHistoryID == nil)
        }
    }

    // MARK: Actions

    @Test("Resume from the selected row starts --resume, takes the record out and selects the new row")
    func resumeSelected() async throws {
        try await withHarness(live: true) { h in
            let record = h.record(in: try h.folder("a"), resumeID: "resume-me")
            h.seedHistory([record])
            h.model.selectHistory(record.id)
            #expect(h.model.canResumeSelectedHistory)

            await h.model.resumeSelectedHistory()
            let b = try h.newToken(except: [])
            #expect(h.model.selectedHistoryID == nil)
            #expect(h.model.selectedToken == b)
            #expect(h.model.history == [])
            #expect(h.model.sections.flatMap(\.history) == [])
            try await h.waitStarts("a", count: 1)
            #expect(try h.starts(in: "a").last == ["--resume", "resume-me"] + h.settingsArgument(b))
        }
    }

    @Test("Start New from the selected row starts --session-id, takes the record out and selects the new row")
    func startNewSelected() async throws {
        try await withHarness(live: true) { h in
            let record = h.record(in: try h.folder("a"), resumeID: nil)
            h.seedHistory([record])
            h.model.selectHistory(record.id)
            #expect(!h.model.canResumeSelectedHistory)
            #expect(h.model.canStartNewSelectedHistory)

            h.model.startNewSelectedHistory()
            let b = try h.newToken(except: [])
            #expect(h.model.selectedHistoryID == nil)
            #expect(h.model.selectedToken == b)
            #expect(h.model.history == [])
            try await h.waitStarts("a", count: 1)
            #expect(try h.starts(in: "a").last == ["--session-id", b] + h.settingsArgument(b))
        }
    }

    @Test("a resume blocked as running elsewhere starts nothing, keeps the record and the selection")
    func blockedResumeKeepsSelection() async throws {
        try await withHarness(live: true) { h in
            let record = h.record(in: try h.folder("a"), resumeID: "elsewhere")
            h.seedHistory([record])
            try h.writeAgents([(pid: 4242, sessionID: "elsewhere", status: "idle")])
            h.model.selectHistory(record.id)

            await h.model.resumeSelectedHistory()
            #expect(h.model.sessions.isEmpty)
            #expect(h.model.selectedHistoryID == record.id)
            #expect(h.model.history.map(\.id) == [record.id])
            #expect(h.model.historyActions(of: record)
                == HistoryActions(block: .runningElsewhere(pid: 4242), canResume: false, canStartNew: false))
            #expect(!h.model.canResumeSelectedHistory)
            #expect(!h.model.canStartNewSelectedHistory)
            #expect(h.model.canRemoveSelectedHistory)
        }
    }

    @Test("action rules: folder missing blocks both, no resumable id allows only Start New, no start while starting")
    func actionRules() async throws {
        try await withHarness { h in
            let gone = h.record(in: h.root.appendingPathComponent("projects/gone", isDirectory: true), resumeID: "1")
            let fresh = h.record(in: try h.folder("a"), resumeID: nil)
            let resumable = h.record(in: try h.folder("a"), resumeID: "2")
            h.seedHistory([gone, fresh, resumable])
            #expect(h.model.historyActions(of: gone) == HistoryActions(block: .folderMissing, canResume: false, canStartNew: false))
            #expect(h.model.historyActions(of: fresh) == HistoryActions(block: nil, canResume: false, canStartNew: true))
            #expect(h.model.historyActions(of: resumable) == HistoryActions(block: nil, canResume: true, canStartNew: true))

            h.model.selectHistory(resumable.id)
            h.picker.holds = true
            let pick = Task { await h.model.pickFolder(for: .mainFolder) }
            try await waitUntil("panel open") { h.model.isPickingFolder }
            #expect(h.model.historyActions(of: resumable) == HistoryActions(block: nil, canResume: false, canStartNew: false))
            #expect(!h.model.canResumeSelectedHistory)
            #expect(!h.model.canStartNewSelectedHistory)
            #expect(!h.model.canRemoveSelectedHistory)
            h.model.startNewSelectedHistory()
            #expect(h.model.sessions.isEmpty)
            #expect(h.model.selectedHistoryID == resumable.id)
            h.picker.release()
            _ = await pick.value
            #expect(h.model.canRemoveSelectedHistory)
        }
    }

    @Test("a double click resumes, starts new without an id and does nothing when blocked")
    func doubleClickAction() async throws {
        try await withHarness(live: true) { h in
            let gone = h.record(in: h.root.appendingPathComponent("projects/gone", isDirectory: true), resumeID: "g")
            let resumable = h.record(in: try h.folder("a"), resumeID: "r")
            let fresh = h.record(in: try h.folder("b"), resumeID: nil)
            h.seedHistory([gone, resumable, fresh])

            await h.model.runHistoryAction(gone.id)
            #expect(h.model.sessions.isEmpty)

            await h.model.runHistoryAction(resumable.id)
            let a = try h.newToken(except: [])
            try await h.waitStarts("a", count: 1)
            #expect(try h.starts(in: "a").last == ["--resume", "r"] + h.settingsArgument(a))

            await h.model.runHistoryAction(fresh.id)
            let b = try h.newToken(except: [a])
            try await h.waitStarts("b", count: 1)
            #expect(try h.starts(in: "b").last == ["--session-id", b] + h.settingsArgument(b))
            #expect(h.model.history.map(\.id) == [gone.id])
            #expect(h.model.selectedToken == b)
        }
    }

    // MARK: Menus and keyboard

    @Test("while a history row is selected the selected-session commands are off; a focused group keeps its own")
    func menuFlags() async throws {
        let git = FakeGitRunner()
        try await withHarness(gitRunner: git) { h in
            let shop = try h.addGroup("Shop")
            git.addRepo(try h.folder("repo"))
            let repo = try await h.startLocated("repo")
            h.model.moveSession(repo, to: .group(shop))
            let record = h.record(in: try h.folder("x"), resumeID: "1")
            h.seedHistory([record])
            #expect(h.model.canViewSelectedChanges)
            #expect(h.model.canShowSelectedDesign)
            #expect(h.model.menuBucket == .group(shop))
            #expect(!h.model.canResumeSelectedHistory)
            #expect(!h.model.canStartNewSelectedHistory)
            #expect(!h.model.canRemoveSelectedHistory)

            h.model.selectHistory(record.id)
            #expect(!h.model.canViewSelectedChanges)
            #expect(!h.model.canShowSelectedDesign)
            #expect(!h.model.canFocusTerminal)
            #expect(h.model.menuBucket == nil)
            #expect(h.model.canResumeSelectedHistory)
            #expect(h.model.canStartNewSelectedHistory)
            #expect(h.model.canRemoveSelectedHistory)
            h.model.focusedGroup = shop
            #expect(h.model.menuBucket == .group(shop))

            h.model.removeSelectedHistory()
            #expect(h.model.history == [])
            #expect(h.model.selectedToken == repo)
            #expect(h.model.canViewSelectedChanges)
        }
    }

    @Test("Move Focus to Session List falls back to the first history row when no open row exists")
    func focusFallback() async throws {
        try await withHarness { h in
            let record = h.record(in: try h.folder("x"), resumeID: "1")
            let older = h.record(in: try h.folder("x"), resumeID: "2", endedAt: h.clock.now.addingTimeInterval(-7200))
            h.seedHistory([older, record])
            h.model.focusSessionList()
            #expect(h.model.sessionListFocusRequested)
            #expect(!h.model.searchFocusRequested)
            let sections = h.model.sections
            #expect(SessionSidebar.focusTarget(in: sections, selectedToken: nil, selectedHistoryID: nil) == .history(record.id))
            #expect(SessionSidebar.focusTarget(in: sections, selectedToken: nil, selectedHistoryID: older.id) == .history(older.id))

            let a = try await h.newSession("a")
            let withOpen = h.model.sections
            #expect(SessionSidebar.focusTarget(in: withOpen, selectedToken: nil, selectedHistoryID: nil) == .session(a))
            #expect(SessionSidebar.focusTarget(in: withOpen, selectedToken: nil, selectedHistoryID: older.id) == .history(older.id))
            #expect(SessionSidebar.focusTarget(in: [], selectedToken: nil, selectedHistoryID: nil) == nil)

            h.model.sessionListFocusRequested = false
            h.saveSidebarHistory(show: false, period: .sevenDays)
            h.model.close(a)
            h.model.focusSessionList()
            #expect(!h.model.sessionListFocusRequested)
            #expect(h.model.searchFocusRequested)
        }
    }

    // MARK: Texts

    @Test("VoiceOver texts of a history row and of a section with history rows")
    func accessibilityTexts() {
        L10n.$bundle.withValue(AccessibilityLabelTests.english) {
            let locale = Locale(identifier: "en_US")
            let berlin = TimeZone(identifier: "Europe/Berlin")!
            let now = Date(timeIntervalSince1970: 1_773_493_500)
            let record = SessionRecord(
                resumeSessionID: "1", folder: "/tmp/shop", name: "Fix checkout", outcome: .done,
                startedAt: now.addingTimeInterval(-3600), endedAt: now.addingTimeInterval(-600)
            )
            let endedAt = HistoryPresentation.endedAt(record, now: now, timeZone: berlin, locale: locale)
            #expect(endedAt == "Ended 1:55\u{202F}PM")
            #expect(AccessibilityText.historyRow(name: record.name, endedAt: endedAt, projectLabel: "shop")
                == "Fix checkout, Ended 1:55\u{202F}PM, shop")

            let counts = StatusCounts([.running, .ended])
            #expect(AccessibilityText.section(sessions: 4, counts: counts, history: 2) == "4 sessions, 1 running, 3 ended")
            #expect(AccessibilityText.section(sessions: 1, counts: StatusCounts(), history: 1) == "1 session, 1 ended")
            #expect(AccessibilityText.rowCounts(StatusCounts([.running]), history: 0).map(\.text) == ["1 running"])
            #expect(SettingsSheet.periodLabel(.sevenDays) == "7 days")
            #expect(SidebarHistoryPeriod.allCases.map(SettingsSheet.periodLabel) == ["Today", "7 days", "30 days", "All"])
        }
    }
}
