import Foundation
import Observation
import StellwerkCore

/// App-wide state: bridge, login environment, sessions in order (start order until a tab moves), selection, membership, workspace and
/// session archive. Bridge messages reach their session by launch token only, through `launchIndex`.
@MainActor
@Observable
final class AppModel {
    private(set) var loginEnvironment: [String: String]?
    private(set) var sessions: [SessionController] = []
    private(set) var isPickingFolder = false
    private var sessionSelection: String? {
        didSet { selectionMayHaveChanged() }
    }
    /// The sidebar history row whose detail the main area shows; while it is set no session counts as selected.
    private(set) var selectedHistoryID: String? {
        didSet { selectionMayHaveChanged() }
    }
    /// The `selectedToken` the pulse center last heard of.
    @ObservationIgnored private var notifiedSelection: String?
    /// The `selectedToken` setter writes both fields; the state between the writes is no selection.
    @ObservationIgnored private var writingSelection = false
    /// Refreshed every minute, so the sidebar's history period moves on while nothing else changes.
    private(set) var minuteTick: Date
    private(set) var membership: Membership = [:]
    private(set) var userNames: [String: String] = [:]
    private(set) var renameTarget: RenameTarget?
    private(set) var confirmation: Confirmation?
    private(set) var sheet: Sheet?
    /// The new project sheet's state while it is open.
    private(set) var newProject: NewProjectModel?
    /// A start is creating its folder or launching; the start buttons are disabled meanwhile.
    private(set) var isStarting = false
    /// From `start()` until the previous run's rows exist again; start, history and offer actions wait for it.
    private(set) var isRestoring = false
    /// Why the last independent start failed, shown in its sheet.
    private(set) var independentError: String?
    var searchQuery = ""
    /// Set by Cmd+K; the sidebar focuses its search field and clears the flag.
    var searchFocusRequested = false
    /// A sidebar row or group header has keyboard focus; a newly shown terminal then leaves the focus there.
    var sidebarHoldsFocus = false
    /// Set by Move Focus to Session List; the sidebar focuses the selected row and clears the flag.
    var sessionListFocusRequested = false
    /// Raised by Move Focus to Terminal; the selected session's terminal takes the focus on each change.
    private(set) var terminalFocusRequest = 0
    /// The sidebar group header with keyboard focus; the Group menu acts on it.
    var focusedGroup: GroupID?
    var overviewOnlyWaiting = false
    private(set) var mainScreen: MainScreen = .sessions
    var historyFilter = HistoryFilter()
    /// Record id -> pid of the process outside Stellwerk that runs its Claude session, from the last check.
    private(set) var runningElsewhere: [String: Int32] = [:]
    /// Same-folder warnings the user closed, per pair of session tokens.
    private(set) var dismissedConflicts: Set<ConflictPair> = []
    /// Sessions that were in a same-folder conflict at some point.
    private(set) var everConflicted: Set<String> = []
    /// The worktree sheet's state while it is open.
    private(set) var worktreeMove: WorktreeMoveModel?
    /// Sessions whose `git worktree add` runs now.
    private(set) var creatingWorktree: Set<String> = []
    /// Moves into a worktree that are pending or under way, by session token.
    private(set) var moves: [String: WorktreeMoveInfo] = [:]
    /// Notes under a session header after a cancelled move.
    private(set) var moveNotices: [String: WorktreeMoveInfo] = [:]
    /// The design view data store is being removed; the design entry points are disabled meanwhile.
    var isRemovingDesignData = false
    /// The last removal's result, shown in the settings sheet until it closes.
    var designDataRemoval: DesignDataRemoval?

    let workspace: WorkspaceModel
    let archive: SessionArchiveModel
    /// Where changes baselines keep their objects; never a project folder.
    let snapshotsRoot: URL
    let split: SplitModel
    let homeDirectory: URL
    let folderLister: FolderListing

    @ObservationIgnored private var controllers: [String: SessionController] = [:]
    /// Launch token -> session token, for the current launch of every open session.
    @ObservationIgnored private(set) var launchIndex: [String: String] = [:]
    @ObservationIgnored private let files: SessionFiles
    @ObservationIgnored private let helperPath: String
    @ObservationIgnored private let folderPicker: FolderPicking
    @ObservationIgnored private let folderScanner: FolderScanning
    @ObservationIgnored private let timeZone: TimeZone
    /// The injected clock's current time, for display.
    var now: Date { clock() }
    var zone: TimeZone { timeZone }
    @ObservationIgnored private let probeRunner: CommandRunning
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private let loadEnvironment: @Sendable () async -> [String: String]
    @ObservationIgnored private let probeSleep: ActivityProbeService.Sleep
    @ObservationIgnored private let pauseSleep: ActivityProbeService.Sleep
    @ObservationIgnored let urlOpener: URLOpening
    @ObservationIgnored let designPresenter: DesignWindowPresenting
    @ObservationIgnored let designDataRemover: DesignWebDataRemoving
    @ObservationIgnored private let launchGateSleep: ActivityProbeService.Sleep
    @ObservationIgnored private let restoreSleep: ActivityProbeService.Sleep
    /// The open rows and view state are written to the archive on every change while this is set.
    @ObservationIgnored private var savesOpenRows = false
    /// Counts the snapshot writes, so a test knows the snapshot after a change was taken.
    @ObservationIgnored private(set) var openRowsWrites = 0
    /// Dormant rows whose running-elsewhere check before their first launch is under way.
    @ObservationIgnored private var dormantChecks: Set<String> = []
    @ObservationIgnored private let minuteTickSleep: ActivityProbeService.Sleep
    @ObservationIgnored private var minuteTickTask: Task<Void, Never>?
    /// Set once at the end of `init`; its closures need `self`.
    @ObservationIgnored private(set) var changes: ChangesService!
    @ObservationIgnored let gitRunner: ErrorReportingCommandRunning
    /// Set once at the end of `init`; its closures need `self`.
    @ObservationIgnored private(set) var attention: AttentionCenter!
    /// Set once at the end of `init`; its closures need `self`.
    @ObservationIgnored private(set) var colorPanel: GroupColorPanel!
    /// Set once at the end of `init`; its closures need `self`.
    @ObservationIgnored private(set) var usage: UsageService!
    /// Set once at the end of `init`; its closures need `self`.
    @ObservationIgnored private(set) var pulse: WaitingPulseCenter!
    @ObservationIgnored private var probe: ActivityProbeService?
    @ObservationIgnored private var server: BridgeServer?
    @ObservationIgnored private var bridgeFailure: String?
    @ObservationIgnored private var messageTask: Task<Void, Never>?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var scanGeneration = 0
    /// Folder group scans that came back, applied or dropped as stale.
    @ObservationIgnored private(set) var finishedScans = 0

    init(
        files: SessionFiles,
        helperPath: String,
        folderPicker: FolderPicking,
        workspaceStore: WorkspaceStore,
        probeRunner: CommandRunning,
        clock: @escaping @MainActor () -> Date,
        homeDirectory: URL,
        folderScanner: FolderScanning,
        folderLister: FolderListing,
        timeZone: TimeZone,
        archiveStore: SessionArchiveStore,
        snapshotsRoot: URL,
        gitRunner: ErrorReportingCommandRunning,
        designPresenter: DesignWindowPresenting,
        designDataRemover: DesignWebDataRemoving,
        loadEnvironment: @escaping @Sendable () async -> [String: String] = { await LoginEnvironment.load() },
        probeSleep: @escaping ActivityProbeService.Sleep = ActivityProbeService.taskSleep,
        attentionSleep: @escaping ActivityProbeService.Sleep = ActivityProbeService.taskSleep,
        pauseSleep: @escaping ActivityProbeService.Sleep = ActivityProbeService.taskSleep,
        archiveSleep: @escaping ActivityProbeService.Sleep = ActivityProbeService.taskSleep,
        changesSleep: @escaping ActivityProbeService.Sleep = ActivityProbeService.taskSleep,
        launchGateSleep: @escaping ActivityProbeService.Sleep = ActivityProbeService.taskSleep,
        usageSleep: @escaping ActivityProbeService.Sleep = ActivityProbeService.taskSleep,
        minuteTickSleep: @escaping ActivityProbeService.Sleep = ActivityProbeService.taskSleep,
        restoreSleep: @escaping ActivityProbeService.Sleep = ActivityProbeService.taskSleep,
        pulseSleep: @escaping ActivityProbeService.Sleep = ActivityProbeService.taskSleep,
        transcriptFiles: TranscriptFiles = LocalTranscriptFiles(),
        notifier: Notifying = Notifiers.forCurrentProcess(),
        dockBadge: DockBadging = DockBadge(),
        appActivity: AppActivity = ApplicationActivity(),
        urlOpener: URLOpening = WorkspaceURLOpener()
    ) {
        self.files = files
        self.helperPath = helperPath
        self.folderPicker = folderPicker
        self.probeRunner = probeRunner
        self.clock = clock
        self.homeDirectory = homeDirectory
        self.folderScanner = folderScanner
        self.folderLister = folderLister
        self.timeZone = timeZone
        self.loadEnvironment = loadEnvironment
        self.probeSleep = probeSleep
        self.pauseSleep = pauseSleep
        self.urlOpener = urlOpener
        self.designPresenter = designPresenter
        self.designDataRemover = designDataRemover
        self.snapshotsRoot = snapshotsRoot
        self.gitRunner = gitRunner
        self.launchGateSleep = launchGateSleep
        self.minuteTickSleep = minuteTickSleep
        self.restoreSleep = restoreSleep
        minuteTick = clock()
        archive = SessionArchiveModel(store: archiveStore, clock: clock, sleep: archiveSleep)
        let workspace = WorkspaceModel(store: workspaceStore)
        self.workspace = workspace
        split = SplitModel(workspace: workspace)
        attention = AttentionCenter(AttentionCenter.Dependencies(
            clock: clock,
            sleep: attentionSleep,
            timeZone: timeZone,
            notifier: notifier,
            badge: dockBadge,
            activity: appActivity,
            settings: { [weak self] in self?.workspace.state.settings.notifications ?? NotificationSettings() },
            summaries: { [weak self] in self?.summaries ?? [] },
            limitSessions: { [weak self] in self?.limitSessions() ?? [] },
            resume: { [weak self] token in self?.autoResume(token) },
            reveal: { [weak self] token in self?.reveal(token) }
        ))
        changes = ChangesService(
            runner: gitRunner,
            sleep: changesSleep,
            snapshotsRoot: snapshotsRoot,
            isVisible: { [weak self] token in self?.changesVisible(token) ?? false },
            target: { [weak self] token in self?.changesTarget(token) }
        )
        colorPanel = GroupColorPanel(
            colorOf: { [weak self] id in self?.workspace.state.group(id)?.color },
            apply: { [weak self] color, id in self?.setColor(color, of: id) }
        )
        usage = UsageService(
            makeScanner: { TranscriptScanner(files: transcriptFiles) },
            sleep: usageSleep,
            targets: { [weak self] in self?.usageTargets ?? [] }
        )
        pulse = WaitingPulseCenter(WaitingPulseCenter.Dependencies(
            clock: clock,
            sleep: pulseSleep,
            settings: { [weak self] in self?.workspace.state.settings.waitingPulse ?? WaitingPulseSettings() },
            waiting: { [weak self] in self?.waitingStarts ?? [:] },
            selected: { [weak self] in self?.selectedToken }
        ))
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        archive.update { $0.beginRun() }
        isRestoring = archive.archive.pendingRestore != nil
        if !isRestoring, !archive.archive.restoreOffer.isEmpty {
            mainScreen = .history
        }
        startBridge()
        let probe = ActivityProbeService(
            runner: probeRunner,
            sleep: probeSleep,
            targets: { [weak self] in self?.sessions.compactMap(\.probeTarget) ?? [] },
            deliver: { [weak self] messages in
                for message in messages {
                    self?.controllers[message.token]?.receiveActivity(message)
                }
            }
        )
        self.probe = probe
        probe.start()
        attention.start()
        usage.start()
        Task {
            loginEnvironment = await loadEnvironment()
            await applyRestore()
        }
        if !isRestoring {
            watchOpenRows()
        }
        rescanFolderGroups()
        pruneSnapshots(removeCurrent: true)
        watchVisibility()
        watchHistorySelection()
        startMinuteTick()
    }

    static let minuteTickInterval: Duration = .seconds(60)

    private func startMinuteTick() {
        let sleep = minuteTickSleep
        minuteTickTask = Task { [weak self] in
            while !Task.isCancelled {
                await sleep(Self.minuteTickInterval)
                guard !Task.isCancelled, let self else { return }
                minuteTick = clock()
            }
        }
    }

    /// Writes the open rows and view (not while restoring: the pending restore stays for the next start), then
    /// closes every session before the socket and settings files are removed, so no relaunch starts. The archive
    /// is frozen, so late exits cannot overwrite it.
    func shutdown() {
        workspace.flush()
        if started, !isRestoring {
            writeOpenRows()
        }
        savesOpenRows = false
        archive.flush()
        archive.freeze()
        probe?.stop()
        usage.stop()
        minuteTickTask?.cancel()
        attention.shutdown()
        pulse.shutdown()
        for session in sessions {
            session.shutdown()
        }
        messageTask?.cancel()
        server?.stop()
        files.removeOwnFiles()
    }

    // MARK: Sessions

    /// A sheet, the rename sheet, a confirmation or a folder panel is open.
    var isModalActive: Bool {
        sheet != nil || renameTarget != nil || confirmation != nil || isPickingFolder
    }

    /// Cmd+O, Cmd+N and the plus menu.
    var canOpenStartCommands: Bool {
        loginEnvironment != nil && !isRestoring && !isModalActive
    }

    /// The start buttons in the plus menu and the sheets, and every history and offer action.
    var canStartSession: Bool {
        loginEnvironment != nil && !isRestoring && !isStarting && !isPickingFolder
    }

    /// The main area shows a loading state instead of the start screen or the sessions.
    var isLoading: Bool {
        loginEnvironment == nil || isRestoring
    }

    var showsStartScreen: Bool {
        !isLoading && sessions.isEmpty
    }

    var liveCount: Int {
        sessions.filter(\.processRunning).count
    }

    /// Sessions whose process runs a turn or a subagent; quitting asks only while there are any.
    var workingCount: Int {
        sessions.filter { $0.processRunning && $0.tracker?.isWorking == true }.count
    }

    /// The one setter of the session selection; every write ends a history selection.
    private(set) var selectedToken: String? {
        get { selectedHistoryID == nil ? sessionSelection : nil }
        set {
            writingSelection = true
            selectedHistoryID = nil
            sessionSelection = newValue
            writingSelection = false
            selectionMayHaveChanged()
        }
    }

    /// The start of the current wait of every waiting session.
    var waitingStarts: [String: Date] {
        var starts: [String: Date] = [:]
        for session in sessions {
            guard case .waiting = session.status, let tracker = session.tracker else { continue }
            starts[session.token] = tracker.waitingSince ?? tracker.statusSince
        }
        return starts
    }

    private func selectionMayHaveChanged() {
        guard !writingSelection else { return }
        let current = selectedToken
        guard current != notifiedSelection else { return }
        let previous = notifiedSelection
        notifiedSelection = current
        pulse?.selectionChanged(from: previous, to: current)
    }

    var selectedSession: SessionController? {
        selectedToken.flatMap { controllers[$0] }
    }

    func session(_ token: String) -> SessionController? {
        controllers[token]
    }

    func select(_ token: String) {
        guard controllers[token] != nil else { return }
        split.focus(token, shown: splitTokens)
        selectedToken = token
        mainScreen = .sessions
    }

    func selectNext() {
        raiseMainWindow()
        if let token = WorkspaceSelection.next(from: selectedToken, in: visibleOrder) {
            select(token)
        }
    }

    func selectPrevious() {
        raiseMainWindow()
        if let token = WorkspaceSelection.previous(from: selectedToken, in: visibleOrder) {
            select(token)
        }
    }

    /// A click into a terminal: its session is selected and the keyboard focus has left the sidebar.
    func terminalActivated(_ token: String) {
        sidebarHoldsFocus = false
        select(token)
    }

    /// Overview cards open their session in Tabs.
    func open(_ token: String) {
        select(token)
        setArrangement(.tabs)
    }

    func isLive(_ token: String) -> Bool {
        controllers[token]?.processRunning ?? false
    }

    private func stop(_ tokens: [String]) {
        for token in tokens {
            controllers[token]?.stop()
        }
    }

    /// Records the session in the history, then stops and removes it; the next session in sidebar order is
    /// selected, else the previous.
    func close(_ token: String) {
        guard let session = controllers[token] else { return }
        let record = record(of: session)
        let shown = split.anchorOrder(summaries: summaries, membership: membership)
        selectedToken = sessionSelection == token
            ? WorkspaceSelection.afterClose(selected: token, order: visibleOrder)
            : sessionSelection
        session.shutdown()
        controllers[token] = nil
        sessions.removeAll { $0.token == token }
        launchIndex = launchIndex.filter { $0.value != token }
        split.removeSession(token, membership: &membership, userNames: &userNames, shown: shown)
        attention.closed(token)
        pulse.closed(token)
        changes.forget(token)
        usage.forget(token)
        dropConflicts(of: token)
        everConflicted.remove(token)
        moves[token] = nil
        moveNotices[token] = nil
        if sheet == .changes(token) || sheet == .worktree(token) {
            sheet = nil
            worktreeMove = nil
        }
        archive.update { archive in
            if let record {
                archive.closeOpen(token: token, record: record)
            } else {
                archive.openRows.removeAll { $0.token == token }
            }
        }
        pruneSnapshots()
    }

    enum OpenAs {
        case tab
        case columnBeside
    }

    /// Launches `claude` in `folder` in `group` as given; with `resume` the first launch continues that Claude
    /// session. A new session must be on screen so its terminal gets a window and its PTY starts.
    @discardableResult
    func startSession(
        in folder: URL,
        group: GroupID?,
        userName: String? = nil,
        isIndependent: Bool = false,
        openAs: OpenAs = .tab,
        resume: ResumeRequest? = nil,
        baseline: ChangesBaseline? = nil
    ) -> String? {
        guard let environment = loginEnvironment else { return nil }
        let token = UUID().uuidString.lowercased()
        let session = makeSession(
            token: token, folder: folder, isIndependent: isIndependent, environment: environment, resume: resume,
            baseline: baseline
        )
        let anchor = focusedPane
        mainScreen = .sessions
        add(session, group: group, userName: userName)
        if openAs == .columnBeside {
            openAsColumnBeside(token)
            return token
        }
        switch workspace.state.arrangement {
        case .tabs:
            selectedToken = token
        case .sideBySide:
            split.insert(token, after: anchor)
            select(token)
            showPage(of: token)
        case .overview:
            selectedToken = token
            setArrangement(.tabs)
        }
        return token
    }

    private func makeSession(
        token: String,
        folder: URL,
        isIndependent: Bool,
        environment: [String: String],
        resume: ResumeRequest?,
        baseline: ChangesBaseline?,
        launchToken: String? = nil,
        restored: OpenSession? = nil,
        dormant: DormantStatus? = nil
    ) -> SessionController {
        SessionController(
            token: token,
            folder: folder,
            isIndependent: isIndependent,
            environment: environment,
            files: files,
            helperPath: helperPath,
            bridge: { [weak self] in self?.bridgeAvailability ?? .unavailable("") },
            clock: clock,
            pauseSleep: pauseSleep,
            changes: changes,
            gateSleep: launchGateSleep,
            initialResume: resume,
            baseline: baseline,
            launchToken: launchToken,
            restored: restored,
            dormant: dormant,
            onEvent: { [weak self] event in self?.handle(event) }
        )
    }

    /// A new row at the end of the session order; only its current launch token routes bridge messages.
    private func add(_ session: SessionController, group: GroupID?, userName: String?) {
        let token = session.token
        controllers[token] = session
        launchIndex[session.launchToken] = token
        sessions.append(session)
        if let group, workspace.state.group(group) != nil {
            membership[token] = group
        }
        if let name = userName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            userNames[token] = name
        }
    }

    /// The group a new project session joins: the known project's choice or the folder group
    /// (`ProjectGroups.resolve`); when neither applies, the selected session's group.
    func groupForProject(at path: String) -> GroupID? {
        let state = workspace.state
        if let id = ProjectGroups.resolve(
            path: path, knownProjects: state.knownProjects, groups: state.groups, mode: state.settings.groupMode
        ) {
            return id
        }
        if case .noGroup = state.knownProject(at: path)?.group {
            return nil
        }
        return state.group(WorkspaceSelection.groupForNewSession(selected: selectedToken, membership: membership))?.id
    }

    /// A folder the user chose: remembered as a known project with `choice` (nil keeps the stored one), its parent
    /// as the last used folder, then started in the group the recorded choice resolves to.
    @discardableResult
    func startProject(
        at folder: URL,
        choice: ProjectGroupChoice? = nil,
        userName: String? = nil,
        openAs: OpenAs = .tab
    ) -> String? {
        guard canStartSession else { return nil }
        let path = ProjectPath.standardize(folder.path)
        let parent = folderLister.parent(of: URL(fileURLWithPath: path, isDirectory: true))?.path
        let now = clock()
        workspace.update { state in
            state.recordProjectUse(path: path, group: choice, at: now)
            state.lastFolder = parent
        }
        let group = groupForProject(at: path)
        return startSession(in: URL(fileURLWithPath: path, isDirectory: true), group: group, userName: userName, openAs: openAs)
    }

    /// A plus menu entry: starts in the project's resolved group and only updates its last use.
    @discardableResult
    func startKnownProject(path: String) -> String? {
        guard canStartSession, let project = workspace.state.knownProject(at: path) else { return nil }
        let folder = URL(fileURLWithPath: project.path, isDirectory: true)
        guard folderLister.exists(folder) else { return nil }
        let state = workspace.state
        let group = ProjectGroups.resolve(
            path: project.path, knownProjects: state.knownProjects, groups: state.groups, mode: state.settings.groupMode
        )
        let now = clock()
        workspace.update { $0.recordProjectUse(path: project.path, group: nil, at: now) }
        return startSession(in: folder, group: group)
    }

    /// Creates `<independent root>/<date>-<slug>` and starts an independent session there; a given name becomes
    /// the session's user name. On failure the sheet stays open with the error.
    @discardableResult
    func startIndependent(name: String) async -> String? {
        guard canStartSession else { return nil }
        isStarting = true
        defer { isStarting = false }
        independentError = nil
        let root = workspace.state.settings.resolvedIndependentRoot(home: homeDirectory)
        let date = clock()
        let timeZone = timeZone
        do {
            let folder = try await Task.detached(priority: .userInitiated) {
                try IndependentFolder.create(root: root, name: name, date: date, timeZone: timeZone)
            }.value
            if sheet == .independent {
                sheet = nil
            }
            return startSession(in: folder, group: nil, userName: name, isIndependent: true)
        } catch {
            independentError = L10n.format("independent.failed", root.path, error.localizedDescription)
            return nil
        }
    }

    private func startBridge() {
        do {
            try files.prepareDirectory()
            files.removeStale()
            let server = try BridgeServer(socketPath: files.socketPath)
            self.server = server
            messageTask = Task { [weak self] in
                for await message in server.messages {
                    self?.deliver(message)
                }
            }
        } catch {
            bridgeFailure = String(describing: error)
        }
    }

    /// A bridge message reaches the session whose current launch it belongs to; others are dropped.
    func deliver(_ message: RoutedMessage) {
        guard let token = launchIndex[message.token] else { return }
        controllers[token]?.receive(message)
        if case .statusLine = message.input,
           let path = controllers[token]?.tracker?.latestSnapshot?.transcriptPath {
            usage.trigger(token, transcriptPath: path)
        }
    }

    /// Live sessions and the transcript of their current conversation, for the usage tick.
    var usageTargets: [UsageService.Target] {
        sessions.compactMap { session in
            guard session.processRunning, let path = session.tracker?.latestSnapshot?.transcriptPath else { return nil }
            return UsageService.Target(token: session.token, transcriptPath: path)
        }
    }

    private func handle(_ event: SessionEvent) {
        if case let .launched(sessionToken, launchToken, previous) = event {
            launchIndex[previous] = nil
            launchIndex[launchToken] = sessionToken
            usage.rescan(sessionToken)
            pulse.relaunched(sessionToken)
        }
        if case let .statusChanged(change) = event {
            if change.endedBy != nil {
                usage.rescan(change.token)
            }
            pulse.refresh()
        }
        attention.handle(event)
        switch event {
        case let .toolFinished(token, tool):
            if WriteTools.names.contains(tool) {
                changes.trigger(token)
            }
        case let .turnEnded(token):
            changes.trigger(token)
        case let .changesPrepared(token):
            changes.reset(token)
            pruneSnapshots()
        case let .conversationCleared(token, recordID, cleared):
            if let session = controllers[token] {
                let record = session.clearedRecord(
                    cleared, id: recordID, name: displayName(of: session), groupID: groupID(of: token),
                    userName: userNames[token]
                )
                // No open row has a fresh record id as its token, so this only prepends the record to the history.
                archive.update { $0.closeOpen(token: recordID, record: record) }
            }
        case let .clearRecordReentered(_, recordID):
            removeFromHistory(recordID)
        case .statusChanged, .launched, .recordChanged:
            break
        }
        noteConflicts()
        settleMoves()
    }

    private var bridgeAvailability: SessionController.Bridge {
        if let bridgeFailure {
            return .unavailable(bridgeFailure)
        }
        guard FileManager.default.isExecutableFile(atPath: helperPath) else {
            return .unavailable(helperPath)
        }
        return .available
    }

    // MARK: Derived views of the sessions

    var summaries: [SessionSummary] {
        let account = accountLimits
        return sessions.map { summary(of: $0, account: account) }
    }

    func summary(of session: SessionController) -> SessionSummary {
        summary(of: session, account: accountLimits)
    }

    private func summary(of session: SessionController, account: StatusLineSnapshot?) -> SessionSummary {
        let tracker = session.tracker
        let snapshot = tracker?.latestSnapshot
        let limit = limitSession(session, account: account)
        return SessionSummary(
            token: session.token,
            name: displayName(of: session),
            projectPath: session.folder.path,
            groupID: groupID(of: session.token),
            status: session.status,
            isLive: session.processRunning,
            tokens: usage.usages[session.token]?.combined.total,
            cost: snapshot?.totalCostUSD,
            usage: usage.usages[session.token],
            contextUsedPercentage: snapshot?.contextUsedPercentage,
            statusSince: tracker?.statusSince ?? session.startedAt,
            lastActivity: tracker?.lastActivity,
            isIndependent: session.isIndependent,
            pausePending: session.pausePending,
            waitingSince: tracker?.waitingSince,
            limitReset: limit.reset,
            autoResumeAt: attention.autoResumeAt(limit)
        )
    }

    func displayName(of session: SessionController) -> String {
        SessionNaming.displayName(
            userName: userNames[session.token], claudeTitle: session.claudeTitle, folder: session.folder.path
        )
    }

    /// Labels of the project sessions' folders; independent sessions have no project.
    var projectLabels: [String: String] {
        ProjectLabels.make(sessions.filter { !$0.isIndependent }.map(\.folder.path))
    }

    /// The one label map of the sidebar's open and history rows and the history detail.
    var sidebarProjectLabels: [String: String] {
        SidebarSections.projectLabels(summaries: summaries, history: sidebarHistory)
    }

    /// The project label of a row, tab, pane or card.
    func projectLabel(of summary: SessionSummary, labels: [String: String]) -> String {
        if summary.isIndependent {
            return L10n.string("project.none")
        }
        return labels[summary.projectPath] ?? URL(fileURLWithPath: summary.projectPath).lastPathComponent
    }

    /// Tokens and cost as far as the usage switches allow.
    func visibleUsage(of summary: SessionSummary) -> (tokens: Int?, cost: Double?) {
        UsageDisplay.visible(tokens: summary.tokens, cost: summary.cost, settings: workspace.state.settings)
    }

    /// The split behind the token figure; nil while no figure is shown.
    func usageHelp(of summary: SessionSummary) -> String? {
        guard visibleUsage(of: summary).tokens != nil else { return nil }
        return UsagePresentation.tooltip(usage: summary.usage, contextUsedPercentage: summary.contextUsedPercentage)
    }

    var sections: [SidebarSection] {
        SidebarSections.make(
            summaries: summaries,
            groups: workspace.state.groups,
            membership: membership,
            sort: workspace.state.sortMode,
            query: searchQuery,
            history: sidebarHistory
        )
    }

    /// History records the sidebar shows by the setting, before the search; none whose conversation is open.
    var sidebarHistory: [SessionRecord] {
        // Read for observation only: the clock itself is not observable.
        _ = minuteTick
        return SidebarHistory.records(
            history,
            settings: workspace.state.settings.sidebarHistory,
            openSessionIDs: Set(sessions.compactMap { $0.tracker?.currentSessionID }),
            now: clock(),
            calendar: calendar
        )
    }

    /// Session order of the search-filtered sidebar, for keyboard switching and the selection after close.
    var visibleOrder: [String] {
        SidebarSections.order(of: sections)
    }

    /// The group a session belongs to; nil for Ungrouped and Independent, also when its group no longer exists.
    func groupID(of token: String) -> GroupID? {
        workspace.state.group(membership[token])?.id
    }

    func bucket(of token: String) -> SessionBucket {
        SessionBucket.of(
            token: token,
            isIndependent: controllers[token]?.isIndependent ?? false,
            membership: membership,
            groups: workspace.state.groups
        )
    }

    /// Sessions of a bucket in session order.
    func sessions(in bucket: SessionBucket) -> [SessionController] {
        sessions.filter { self.bucket(of: $0.token) == bucket }
    }

    func liveTokens(in bucket: SessionBucket) -> [String] {
        sessions(in: bucket).filter(\.processRunning).map(\.token)
    }

    /// Title of a bucket in menus, the group panel and headers.
    func title(of bucket: SessionBucket) -> String {
        switch bucket {
        case let .group(id): workspace.state.group(id)?.name ?? ""
        case .ungrouped: L10n.string("section.ungrouped")
        case .independent: L10n.string("section.independent")
        }
    }

    var accountLimits: StatusLineSnapshot? {
        AccountLimits.newest(sessions.compactMap { session in
            guard let snapshot = session.tracker?.latestSnapshot, let receivedAt = session.snapshotReceivedAt else {
                return nil
            }
            return (snapshot, receivedAt: receivedAt)
        })
    }

    // MARK: Waiting list and notifications

    /// The "Waiting for you" rows of all buckets, longest wait first.
    var waitingRows: [WaitingRow] {
        let shown = workspace.state.arrangement == .overview ? nil : selectedToken
        return WaitingList.entries(summaries).map { summary in
            WaitingRow(
                token: summary.token,
                name: summary.name,
                reason: StatusPresentation.waitReason(summary) ?? "",
                waitingSince: summary.waitingSince ?? summary.statusSince,
                isShown: summary.token == shown
            )
        }
    }

    var notificationAuthorization: NotificationAuthorization {
        attention.authorization
    }

    static let notificationSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
    )!

    func openNotificationSettings() {
        urlOpener.open(Self.notificationSettingsURL)
    }

    // MARK: Pause, resume and limits

    /// Makes a session visible without rearranging more than needed: Tabs select it; side by side inserts it
    /// after the focused pane when it has none and shows its page; Overview opens it as a tab.
    func reveal(_ token: String) {
        raiseMainWindow()
        guard controllers[token] != nil else { return }
        mainScreen = .sessions
        switch workspace.state.arrangement {
        case .tabs:
            select(token)
        case .sideBySide:
            if !splitTokens.contains(token) {
                split.insert(token, after: focusedPane)
            }
            select(token)
            showPage(of: token)
        case .overview:
            open(token)
        }
    }

    func pause(_ token: String) {
        raiseMainWindow()
        controllers[token]?.pause()
    }

    func cancelPause(_ token: String) {
        raiseMainWindow()
        controllers[token]?.cancelPause()
    }

    /// Resume or Restart of one ended session, which is then shown. A dormant row checks first that its Claude
    /// session does not run elsewhere.
    func resume(_ token: String) {
        raiseMainWindow()
        guard let session = controllers[token], let action = session.resumeAction else { return }
        if session.isDormant {
            Task { await launchDormant(token, prompt: nil, reveal: true) }
            return
        }
        if action == .restart {
            usage.reset(token)
        }
        session.relaunch()
        reveal(token)
    }

    /// The first launch of a dormant row: a prompted one is not started while `claude agents --json` shows its
    /// Claude session running outside Stellwerk (the placeholder names the pid).
    func launchDormant(_ token: String, prompt: String?, reveal shows: Bool) async {
        guard let session = controllers[token], session.isDormant, !dormantChecks.contains(token) else { return }
        if session.canResume, let record = record(of: session) {
            dormantChecks.insert(token)
            let elsewhere = await checkRunningElsewhere([record])
            dormantChecks.remove(token)
            guard elsewhere[token] == nil, controllers[token] === session, session.isDormant else { return }
        }
        session.relaunch(prompt: prompt)
        if shows {
            reveal(token)
        }
    }

    /// The bucket's live sessions that can pause and have no pause pending yet.
    func pausableTokens(in bucket: SessionBucket) -> [String] {
        sessions(in: bucket).filter(\.canPause).map(\.token)
    }

    /// The bucket's paused sessions; other ended sessions are left alone by Resume all.
    func pausedTokens(in bucket: SessionBucket) -> [String] {
        sessions(in: bucket).filter { $0.status == .paused && $0.resumeAction != nil }.map(\.token)
    }

    func pauseAll(_ bucket: SessionBucket) {
        raiseMainWindow()
        for token in pausableTokens(in: bucket) {
            controllers[token]?.pause()
        }
    }

    /// Changes neither selection nor arrangement.
    func resumeAll(_ bucket: SessionBucket) {
        raiseMainWindow()
        for token in pausedTokens(in: bucket) {
            if controllers[token]?.isDormant == true {
                Task { await launchDormant(token, prompt: nil, reveal: false) }
            } else {
                controllers[token]?.relaunch()
            }
        }
    }

    /// The limit cut the session's turn short and its process still runs, or it is a dormant limit row.
    func canContinueNow(_ token: String) -> Bool {
        guard let session = controllers[token], session.processRunning || session.isDormant,
              case .limit = session.status
        else { return false }
        return session.tracker?.limitInterruptedTurn ?? false
    }

    /// Relaunches an interrupted limit session with the continue prompt and shows it.
    func continueNow(_ token: String) {
        guard canContinueNow(token) else { return }
        if controllers[token]?.isDormant == true {
            Task { await launchDormant(token, prompt: continuePrompt, reveal: true) }
            return
        }
        controllers[token]?.relaunch(prompt: continuePrompt)
        reveal(token)
    }

    func setAutoResume(_ token: String, enabled: Bool) {
        guard controllers[token] != nil else { return }
        attention.setAutoResume(token, enabled: enabled)
    }

    /// What the limit notice bar of a session in `limit` shows; nil in any other status.
    func limitNotice(of token: String) -> LimitNotice? {
        guard let session = controllers[token], case .limit = session.status else { return nil }
        let limit = limitSession(session, account: accountLimits)
        let now = clock()
        let canContinue = canContinueNow(token)
        let applies = workspace.state.settings.notifications.autoResume && canContinue && !limit.pausePending
            && limit.reset != nil
        let choice: LimitNotice.AutoResume? = applies
            ? (attention.optedOut.contains(token) ? .optedOut : .on)
            : nil
        return LimitNotice(
            reset: limit.reset.flatMap { $0 > now ? $0 : nil },
            resumeAt: attention.autoResumeAt(limit),
            canContinueNow: canContinue,
            autoResume: choice
        )
    }

    private var continuePrompt: String {
        L10n.string("resume.continuePrompt")
    }

    private func autoResume(_ token: String) {
        if controllers[token]?.isDormant == true {
            Task { await launchDormant(token, prompt: continuePrompt, reveal: false) }
            return
        }
        controllers[token]?.relaunch(prompt: continuePrompt)
    }

    private func limitSession(_ session: SessionController, account: StatusLineSnapshot?) -> AttentionCenter.LimitSession {
        AttentionCenter.LimitSession(
            token: session.token,
            status: session.status,
            processRunning: session.processRunning,
            interrupted: session.tracker?.limitInterruptedTurn ?? false,
            pausePending: session.pausePending,
            reset: LimitTiming.reset(for: session.status, account: account, now: clock()),
            dormant: session.isDormant
        )
    }

    private func limitSessions() -> [AttentionCenter.LimitSession] {
        let account = accountLimits
        return sessions.map { limitSession($0, account: account) }
    }

    // MARK: Workspace

    func setArrangement(_ arrangement: Arrangement) {
        raiseMainWindow()
        workspace.update { $0.arrangement = arrangement }
    }

    func setSortMode(_ mode: SortMode) {
        workspace.update { $0.sortMode = mode }
    }

    func toggleLeftSidebar() {
        raiseMainWindow()
        workspace.update { $0.leftCollapsed.toggle() }
    }

    func toggleRightSidebar() {
        raiseMainWindow()
        workspace.update { $0.rightCollapsed.toggle() }
    }

    /// The Cmd path out of a focused terminal (which takes every other key) into the sidebar list.
    func focusSessionList() {
        raiseMainWindow()
        if workspace.state.leftCollapsed {
            workspace.update { $0.leftCollapsed = false }
        }
        if sessions.isEmpty && !sections.contains(where: { !$0.history.isEmpty }) {
            searchFocusRequested = true
        } else {
            sessionListFocusRequested = true
        }
    }

    var canFocusTerminal: Bool {
        !isModalActive && selectedSession?.terminalView != nil
    }

    /// Shows the selected session where its terminal is visible and gives that terminal the keyboard focus.
    func focusTerminal() {
        raiseMainWindow()
        guard canFocusTerminal, let token = selectedToken else { return }
        sidebarHoldsFocus = false
        focusedGroup = nil
        reveal(token)
        terminalFocusRequest += 1
    }

    /// What the Group menu acts on: the focused group header, else the bucket of the selected session.
    var menuBucket: SessionBucket? {
        if let focusedGroup, workspace.state.group(focusedGroup) != nil {
            return .group(focusedGroup)
        }
        return selectedToken.map(bucket(of:))
    }

    func focusSearch() {
        raiseMainWindow()
        if workspace.state.leftCollapsed {
            workspace.update { $0.leftCollapsed = false }
        }
        searchFocusRequested = true
    }

    func setOverviewGrouping(_ mode: SortMode) {
        workspace.update { $0.overviewGrouping = mode }
    }

    @discardableResult
    func addGroup() -> GroupID? {
        addGroup(named: nextGroupName())
    }

    /// A manual group with the next unused colour; nil for a blank name.
    @discardableResult
    func addGroup(named name: String) -> GroupID? {
        workspace.update { $0.addGroup(named: name) }
    }

    func setColor(_ color: GroupColor, of id: GroupID) {
        workspace.update { $0.setColor(color, of: id) }
    }

    func openColorPanel(for id: GroupID) {
        raiseMainWindow()
        colorPanel.open(for: id)
    }

    /// The tinted surface of a grouped session's terminal; Ungrouped and Independent keep the plain background.
    func terminalBackground(for token: String) -> UInt32 {
        guard case let .group(id) = bucket(of: token), let group = workspace.state.group(id) else {
            return Theme.Hex.background
        }
        return TerminalTint.background(
            base: Theme.Hex.background,
            tint: Theme.groupDisplay(group.color),
            strength: workspace.state.settings.terminalTint
        )
    }

    func moveGroupUp(_ id: GroupID) {
        raiseMainWindow()
        workspace.update { $0.moveGroupUp(id) }
    }

    func moveGroupDown(_ id: GroupID) {
        raiseMainWindow()
        workspace.update { $0.moveGroupDown(id) }
    }

    /// Members move to Ungrouped or back to Independent; saved and temporary layouts on the group show all open
    /// sessions instead. Folder groups are not dissolved.
    func dissolveGroup(_ id: GroupID) {
        raiseMainWindow()
        var membership = self.membership
        guard workspace.update({ $0.dissolveGroup(id, membership: &membership) }) else { return }
        self.membership = membership
        split.groupDissolved(id)
    }

    /// Ungrouped and Independent both put the session back where its launch decided; a project session cannot
    /// move to Independent.
    @discardableResult
    func moveSession(_ token: String, to bucket: SessionBucket) -> Bool {
        raiseMainWindow()
        guard let session = controllers[token] else { return false }
        return workspace.state.moveSession(
            token, isIndependent: session.isIndependent, to: bucket, membership: &membership
        )
    }

    /// A session dropped on a tab takes that tab's place; one from another bucket joins the tab's bucket first.
    @discardableResult
    func dropTab(_ token: String, onto target: String) -> Bool {
        guard controllers[target] != nil else { return false }
        let bucket = bucket(of: target)
        let bar = sessions(in: bucket).map(\.token)
        return placeTab(token, in: bucket, at: SessionOrder.placement(dropping: token, onto: target, bar: bar))
    }

    /// A session dropped behind the last tab of the bucket's bar.
    @discardableResult
    func dropTabAtEnd(_ token: String, of bucket: SessionBucket) -> Bool {
        guard let last = sessions(in: bucket).last?.token else { return false }
        return placeTab(token, in: bucket, at: .after(last))
    }

    /// Keyboard path of the tab drag: one place left (-1) or right (+1) inside the session's bucket.
    func moveTab(_ token: String, by offset: Int) {
        let bar = sessions(in: bucket(of: token)).map(\.token)
        guard let index = bar.firstIndex(of: token), bar.indices.contains(index + offset), offset != 0 else { return }
        let neighbour = bar[index + offset]
        reorder(token, to: offset < 0 ? .before(neighbour) : .after(neighbour))
    }

    private func placeTab(_ token: String, in bucket: SessionBucket, at placement: SessionOrder.Placement) -> Bool {
        guard controllers[token] != nil else { return false }
        raiseMainWindow()
        if self.bucket(of: token) != bucket {
            // Ungrouped cannot take an independent session: the move succeeds but it stays Independent.
            guard moveSession(token, to: bucket), self.bucket(of: token) == bucket else { return false }
        }
        reorder(token, to: placement)
        return true
    }

    private func reorder(_ token: String, to placement: SessionOrder.Placement) {
        guard let order = SessionOrder.moving(token, to: placement, in: sessions.map(\.token)) else { return }
        sessions = order.compactMap { controllers[$0] }
    }

    private func nextGroupName() -> String {
        SessionNaming.nextGroupName(
            existing: workspace.state.groups.map(\.name),
            first: L10n.string("group.defaultName"),
            numbered: { L10n.format("group.defaultNameNumbered", $0) }
        )
    }

    // MARK: Side by side

    /// Tokens of the side-by-side panes in order.
    var splitTokens: [String] {
        split.tokens(summaries: summaries, membership: membership)
    }

    var splitPages: [[String]] {
        split.pages(of: splitTokens)
    }

    /// The shown page, clamped to the pages there are.
    var splitPageIndex: Int {
        min(split.page, max(splitPages.count - 1, 0))
    }

    var canShowNextPage: Bool {
        workspace.state.arrangement == .sideBySide && splitPageIndex + 1 < splitPages.count
    }

    var canShowPreviousPage: Bool {
        workspace.state.arrangement == .sideBySide && splitPageIndex > 0
    }

    func showNextPage() {
        raiseMainWindow()
        guard canShowNextPage else { return }
        split.show(page: splitPageIndex + 1)
    }

    func showPreviousPage() {
        raiseMainWindow()
        guard canShowPreviousPage else { return }
        split.show(page: splitPageIndex - 1)
    }

    /// "Open as column beside": right after the focused pane, then shown and selected.
    func openAsColumnBeside(_ token: String) {
        raiseMainWindow()
        guard controllers[token] != nil else { return }
        split.insert(token, after: focusedPane)
        setArrangement(.sideBySide)
        select(token)
        showPage(of: token)
    }

    /// A session dropped on the side-by-side area; `anchor` nil puts it first.
    func insertColumn(_ token: String, after anchor: String?) {
        guard controllers[token] != nil else { return }
        split.insert(token, after: anchor)
        showPage(of: token)
    }

    func closeColumn(_ token: String) {
        split.close(token)
    }

    /// "All side by side": a temporary layout with the bucket's sessions in one row.
    func showSideBySide(_ bucket: SessionBucket) {
        raiseMainWindow()
        let members = sessions(in: bucket).map(\.token)
        let source: LayoutSource = switch bucket {
        case let .group(id): .group(id)
        case .ungrouped: .ungrouped
        case .independent: .independent
        }
        split.showTemporary(source: source, columns: members.count)
        setArrangement(.sideBySide)
        if let selectedToken {
            split.focus(selectedToken, shown: splitTokens)
        }
    }

    /// The selected session when it has a pane, else the last pane: where new columns go.
    private var focusedPane: String? {
        let tokens = splitTokens
        if let selectedToken, tokens.contains(selectedToken) {
            return selectedToken
        }
        return tokens.last
    }

    private func showPage(of token: String) {
        let layout = split.layout
        if let index = SplitContent.pageIndex(of: token, in: splitTokens, columns: layout.columns, rows: layout.rows) {
            split.show(page: index)
        }
    }

    // MARK: Rename

    enum RenameTarget: Hashable, Identifiable {
        case session(String)
        case group(GroupID)

        var id: Self { self }
    }

    func requestRename(_ target: RenameTarget) {
        raiseMainWindow()
        renameTarget = target
    }

    func cancelRename() {
        renameTarget = nil
    }

    /// The text the rename field starts with.
    func currentName(of target: RenameTarget) -> String {
        switch target {
        case let .session(token): controllers[token].map(displayName(of:)) ?? ""
        case let .group(id): workspace.state.group(id)?.name ?? ""
        }
    }

    /// A blank session name goes back to Claude's title or the folder; a blank group name is refused.
    @discardableResult
    func rename(_ target: RenameTarget, to name: String) -> Bool {
        switch target {
        case let .session(token):
            guard let session = controllers[token] else { return false }
            userNames[token] = SessionNaming.userName(
                current: userNames[token], renamedTo: name, shown: displayName(of: session)
            )
        case let .group(id):
            guard workspace.update({ $0.renameGroup(id, to: name) }) else { return false }
        }
        renameTarget = nil
        return true
    }

    // MARK: Stop and close

    enum Confirmation {
        case stop(String)
        case close(String)
        case stopAll([String])
    }

    /// Stop asks first; an ended session has nothing to stop.
    func requestStop(_ token: String) {
        raiseMainWindow()
        guard isLive(token) else { return }
        confirmation = .stop(token)
    }

    /// Close of a live session asks first, then stops and removes it; an ended session is removed at once.
    func requestClose(_ token: String) {
        raiseMainWindow()
        if isLive(token) {
            confirmation = .close(token)
        } else {
            close(token)
        }
    }

    /// "Stop group" and "Stop all": one action with one confirmation for the live sessions of the list.
    func requestStopAll(_ tokens: [String]) {
        raiseMainWindow()
        let live = tokens.filter(isLive)
        guard !live.isEmpty else { return }
        confirmation = .stopAll(live)
    }

    /// Takes the confirmation the alert presented, so the alert's own dismissal cannot clear it first.
    func confirm(_ confirmation: Confirmation) {
        self.confirmation = nil
        switch confirmation {
        case let .stop(token): stop([token])
        case let .close(token): close(token)
        case let .stopAll(tokens): stop(tokens)
        }
    }

    func dismissConfirmation() {
        confirmation = nil
    }

    // MARK: Sheets

    enum Sheet: Hashable, Identifiable {
        case settings
        case newProject
        case independent
        case restoreSelection
        case changes(String)
        case worktree(String)

        var id: Self { self }
    }

    func openNewProject() {
        raiseMainWindow()
        guard canOpenStartCommands else { return }
        newProject = NewProjectModel(app: self)
        sheet = .newProject
    }

    func openIndependent() {
        raiseMainWindow()
        guard canOpenStartCommands else { return }
        independentError = nil
        sheet = .independent
    }

    func openSettings() {
        raiseMainWindow()
        guard !isModalActive else { return }
        sheet = .settings
    }

    /// A folder panel on top of the sheet keeps it open.
    func closeSheet() {
        guard !isPickingFolder else { return }
        if case .worktree? = sheet, worktreeMove?.isCreating == true { return }
        sheet = nil
        newProject = nil
        worktreeMove = nil
        designDataRemoval = nil
        changes.closeSheet()
    }

    // MARK: History and restore

    enum MainScreen: Hashable {
        case sessions
        case history
    }

    func showMainScreen(_ screen: MainScreen) {
        selectedHistoryID = nil
        mainScreen = screen
    }

    /// The session as the archive keeps it now; nil for a session that never got a prompt.
    private func record(of session: SessionController) -> SessionRecord? {
        session.record(
            name: displayName(of: session),
            groupID: groupID(of: session.token),
            userName: userNames[session.token],
            now: clock()
        )
    }

    /// The open rows in session order and the view state, as the next start restores them.
    func openRowsSnapshot() -> (rows: [OpenSession], view: RunView) {
        let account = accountLimits
        let now = clock()
        let rows = sessions.compactMap { session in
            session.openSession(
                name: displayName(of: session),
                groupID: groupID(of: session.token),
                userName: userNames[session.token],
                optedOut: attention.optedOut.contains(session.token),
                limitResetsAt: LimitTiming.reset(for: session.status, account: account, now: now)
            )
        }
        return (rows, split.view(selectedToken: sessionSelection))
    }

    private func writeOpenRows() {
        let snapshot = openRowsSnapshot()
        archive.update { archive in
            archive.openRows = snapshot.rows
            archive.currentView = snapshot.view
        }
        openRowsWrites += 1
    }

    /// Writes the snapshot after every change of a field it reads; the archive saves only what differs.
    private func watchOpenRows() {
        savesOpenRows = true
        withObservationTracking {
            _ = openRowsSnapshot()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, savesOpenRows, !isRestoring, !archive.isFrozen else { return }
                writeOpenRows()
                watchOpenRows()
            }
        }
    }

    var history: [SessionRecord] { archive.archive.history }

    var restoreOffer: [SessionRecord] { archive.archive.restoreOffer }

    /// Day sections of the filtered history in the app's time zone.
    var historySections: [HistorySection] {
        HistorySections.make(records: history, filter: historyFilter, now: clock(), calendar: calendar)
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = .current
        return calendar
    }

    /// Why a record cannot be started now; nil when Resume or Start new applies.
    func historyBlock(of record: SessionRecord) -> HistoryBlock? {
        if !folderLister.exists(URL(fileURLWithPath: record.folder, isDirectory: true)) {
            return .folderMissing
        }
        if let pid = runningElsewhere[record.id] {
            return .runningElsewhere(pid: pid)
        }
        return nil
    }

    func historyAction(of record: SessionRecord) -> HistoryRowAction {
        if let block = historyBlock(of: record) {
            return .blocked(block)
        }
        return record.resumeSessionID == nil ? .startNew : .resume
    }

    /// Labels of the history's project folders, unique among them.
    var historyProjectLabels: [String: String] {
        ProjectLabels.make(history.filter { !$0.isIndependent }.map(\.folder))
    }

    /// The project filter's choices: the history's project folders by label.
    var historyProjects: [(path: String, label: String)] {
        historyProjectLabels.map { path, label in (path: path, label: label) }
            .sorted { lhs, rhs in
                switch lhs.label.localizedStandardCompare(rhs.label) {
                case .orderedAscending: true
                case .orderedDescending: false
                case .orderedSame: lhs.path < rhs.path
                }
            }
    }

    /// The open session whose current Claude session id is `id`.
    func openSession(forClaudeSession id: String?) -> String? {
        guard let id else { return nil }
        return sessions.first { $0.tracker?.currentSessionID == id }?.token
    }

    /// Resume of a history entry: an id open in a row only reveals that row; an id that runs outside Stellwerk is
    /// not started. Otherwise a new row continues the Claude session and the entry leaves the history.
    func resumeFromHistory(_ id: String) async {
        guard canStartSession, let record = history.first(where: { $0.id == id }) else { return }
        if let open = openSession(forClaudeSession: record.resumeSessionID) {
            reveal(open)
            return
        }
        guard record.resumeSessionID != nil, historyBlock(of: record) != .folderMissing else { return }
        isStarting = true
        defer { isStarting = false }
        let elsewhere = await checkRunningElsewhere([record])
        guard elsewhere[record.id] == nil, let token = start(record, resume: true) else { return }
        archive.update { _ = $0.takeFromHistory(id: id) }
        reveal(token)
        pruneSnapshots()
    }

    /// A plain launch in the entry's folder, for an entry without a resumable id; the entry leaves the history.
    func startNewFromHistory(_ id: String) {
        guard canStartSession, let record = history.first(where: { $0.id == id }),
              historyBlock(of: record) != .folderMissing,
              let token = start(record, resume: false)
        else { return }
        archive.update { _ = $0.takeFromHistory(id: id) }
        reveal(token)
        pruneSnapshots()
    }

    func removeFromHistory(_ id: String) {
        if selectedHistoryID == id {
            selectedHistoryID = nil
        }
        archive.update { $0.removeFromHistory(id: id) }
        runningElsewhere[id] = nil
        pruneSnapshots()
    }

    func restoreAll() async {
        await restore(ids: Set(restoreOffer.map(\.id)))
    }

    /// Starts the chosen offer records in order like a history Resume and selects the first. Missing folders and
    /// records not chosen move to the history; records running elsewhere or not started stay in the offer.
    func restore(ids: Set<String>) async {
        guard canStartSession else { return }
        isStarting = true
        defer { isStarting = false }
        let chosen = restoreOffer.filter { ids.contains($0.id) }
        let elsewhere = await checkRunningElsewhere(chosen)
        var started: Set<String> = []
        var kept: Set<String> = []
        var first: String?
        for record in chosen {
            if historyBlock(of: record) == .folderMissing {
                continue
            }
            if elsewhere[record.id] != nil {
                kept.insert(record.id)
                continue
            }
            if let open = openSession(forClaudeSession: record.resumeSessionID) {
                started.insert(record.id)
                first = first ?? open
                continue
            }
            guard let token = start(record, resume: true) else {
                kept.insert(record.id)
                continue
            }
            started.insert(record.id)
            first = first ?? token
        }
        archive.update { archive in
            archive.restored(ids: started)
            archive.discardOffer(keeping: kept)
        }
        for id in started {
            runningElsewhere[id] = nil
        }
        if let first {
            reveal(first)
        }
        pruneSnapshots()
    }

    /// Moves every offer record to the history.
    func discardOffer() {
        guard canStartSession else { return }
        archive.update { $0.discardOffer() }
        pruneSnapshots()
    }

    func openRestoreSelection() {
        guard canStartSession, !isModalActive, !restoreOffer.isEmpty else { return }
        sheet = .restoreSelection
    }

    /// The restore sheet's choice: the sheet closes, then the chosen records start.
    func confirmRestoreSelection(_ ids: Set<String>) async {
        guard sheet == .restoreSelection else { return }
        sheet = nil
        await restore(ids: ids)
    }

    /// Starts a record in its folder, group (gone: Ungrouped or Independent), user name and independent flag;
    /// `resume` continues its Claude session when it has an id and keeps its baseline.
    private func start(_ record: SessionRecord, resume: Bool) -> String? {
        startSession(
            in: URL(fileURLWithPath: record.folder, isDirectory: true),
            group: record.groupID,
            userName: record.userName,
            isIndependent: record.isIndependent,
            resume: resume ? record.resumeSessionID.map { ResumeRequest(sessionID: $0) } : nil,
            baseline: resume ? record.baseline : nil
        )
    }

    /// One `claude agents --json` before resumed starts: record id -> pid of a process outside Stellwerk that
    /// runs the record's Claude session. When the probe fails the resume proceeds (empty result).
    private func checkRunningElsewhere(_ records: [SessionRecord]) async -> [String: Int32] {
        let candidates = records.filter { $0.resumeSessionID != nil }
        guard !candidates.isEmpty, let entries = await agentEntries() else { return [:] }
        let own = Set(sessions.compactMap { $0.probeTarget?.pid })
        var result: [String: Int32] = [:]
        for record in candidates {
            if let entry = entries.first(where: { $0.sessionID == record.resumeSessionID && !own.contains($0.pid) }) {
                result[record.id] = entry.pid
            }
            runningElsewhere[record.id] = result[record.id]
        }
        return result
    }

    /// `claude agents --json`; nil when it cannot run or its output is unreadable.
    private func agentEntries() async -> [AgentEntry]? {
        guard let environment = loginEnvironment,
              let claude = LaunchCommand.resolve("claude", searchPath: environment["PATH"] ?? "")
        else { return nil }
        let runner = probeRunner
        let output = await Task.detached(priority: .userInitiated) {
            runner.run(
                executable: claude, arguments: ["agents", "--json"], environment: environment, timeout: AgentActivity.timeout
            )
        }.value
        guard let output, output.exitStatus == 0 else { return nil }
        return AgentActivity.parse(output.stdout)
    }

    // MARK: Automatic restore

    /// A process of the previous run may still be exiting; an entry with the row's saved pid counts only if it
    /// still runs this long after.
    static let exitingProcessRecheck: Duration = .seconds(2)

    /// After the login environment: the previous run's rows come back in order with their tokens, groups, names,
    /// view state and selection; running rows launch, the others stay dormant (`RestorePlan`). Leftovers go to
    /// the offer or the history in the same archive mutation that writes the new open rows.
    private func applyRestore() async {
        guard isRestoring else { return }
        guard let pending = archive.archive.pendingRestore, let environment = loginEnvironment, !archive.isFrozen else {
            return
        }
        let lister = folderLister
        let folderExists = { (path: String) in lister.exists(URL(fileURLWithPath: path, isDirectory: true)) }
        let elsewhere = await runningElsewhereAtRestore(pending.rows, folderExists: folderExists)
        guard isRestoring, !archive.isFrozen else { return }
        let plan = RestorePlan.make(
            rows: pending.rows, folderExists: folderExists, runningElsewhere: Set(elsewhere.keys),
            savedSelection: pending.view?.selectedToken
        )
        var offer: [SessionRecord] = []
        var history: [SessionRecord] = []
        for (row, step) in zip(pending.rows, plan.steps) {
            switch step {
            case let .launch(resume):
                restoreRow(row, environment: environment, resume: resume, dormant: nil)
            case let .dormant(status):
                restoreRow(row, environment: environment, resume: nil, dormant: status)
            case .toOffer:
                offer.append(row.record)
                runningElsewhere[row.record.id] = row.record.resumeSessionID.flatMap { elsewhere[$0] }
            case .toHistory:
                history.append(row.record)
            case .drop:
                break
            }
        }
        let restored = Set(sessions.map(\.token))
        attention.restored(optedOut: Set(pending.rows.filter { $0.autoResumeOptedOut }.map(\.token)).intersection(restored))
        split.restore(pending.view ?? RunView(), restored: restored, order: pending.rows.map(\.token))
        selectedToken = plan.selection
        let snapshot = openRowsSnapshot()
        archive.update {
            $0.restoreApplied(openRows: snapshot.rows, view: snapshot.view, offer: offer, history: history)
        }
        isRestoring = false
        if plan.selection == nil, !restoreOffer.isEmpty {
            mainScreen = .history
        }
        watchOpenRows()
        pruneSnapshots()
    }

    /// A restored row keeps its session token and gets a fresh launch token, so messages of a process that
    /// outlived a crash are dropped. It is not revealed: its PTY starts through the terminal's safety net.
    private func restoreRow(
        _ row: OpenSession, environment: [String: String], resume: String?, dormant: DormantStatus?
    ) {
        let record = row.record
        let session = makeSession(
            token: row.token,
            folder: URL(fileURLWithPath: record.folder, isDirectory: true),
            isIndependent: record.isIndependent,
            environment: environment,
            resume: resume.map { ResumeRequest(sessionID: $0) },
            baseline: record.baseline,
            launchToken: UUID().uuidString.lowercased(),
            restored: row,
            dormant: dormant
        )
        add(session, group: record.groupID, userName: record.userName)
    }

    /// Resume id -> pid of the process outside Stellwerk that runs it, for the rows that would launch with a
    /// resume id. An entry with the row's saved `lastPid` is checked once more after `exitingProcessRecheck`.
    private func runningElsewhereAtRestore(
        _ rows: [OpenSession], folderExists: (String) -> Bool
    ) async -> [String: Int32] {
        let candidates = rows.filter { row in
            row.wasRunning && !row.pausePending && !row.limitInterrupted && row.record.resumeSessionID != nil
                && folderExists(row.record.folder)
        }
        guard !candidates.isEmpty, let entries = await agentEntries() else { return [:] }
        var found: [String: Int32] = [:]
        var exiting: [String] = []
        for row in candidates {
            guard let id = row.record.resumeSessionID, let entry = entries.first(where: { $0.sessionID == id }) else {
                continue
            }
            if entry.pid == row.lastPid {
                exiting.append(id)
            } else {
                found[id] = entry.pid
            }
        }
        guard !exiting.isEmpty else { return found }
        await restoreSleep(Self.exitingProcessRecheck)
        guard let again = await agentEntries() else { return found }
        for id in exiting {
            if let entry = again.first(where: { $0.sessionID == id }) {
                found[id] = entry.pid
            }
        }
        return found
    }

    // MARK: Known projects

    /// Rows of the plus menu, most recently used first.
    var plusMenuProjects: [PlusMenuProject] {
        let state = workspace.state
        let known = state.knownProjectsByRecency
        let labels = ProjectLabels.make(known.map(\.path))
        let openCounts = openCountsByPath
        return known.map { project in
            let group = ProjectGroups.resolve(
                path: project.path, knownProjects: state.knownProjects, groups: state.groups,
                mode: state.settings.groupMode
            )
            return PlusMenuProject(
                path: project.path,
                label: labels[project.path] ?? URL(fileURLWithPath: project.path).lastPathComponent,
                groupName: state.group(group)?.name,
                openCount: openCounts[project.path] ?? 0,
                isMissing: !folderLister.exists(URL(fileURLWithPath: project.path, isDirectory: true))
            )
        }
    }

    /// Open project sessions per standardized folder path.
    var openCountsByPath: [String: Int] {
        var counts: [String: Int] = [:]
        for session in sessions where !session.isIndependent {
            counts[ProjectPath.standardize(session.folder.path), default: 0] += 1
        }
        return counts
    }

    /// Forgets the project; the folder itself is never touched.
    func removeKnownProject(path: String) {
        workspace.update { $0.removeKnownProject(path: path) }
    }

    // MARK: Settings and folder groups

    var acceptsFirstClick: Bool { workspace.state.settings.acceptFirstClick }

    /// Applies the settings sheet's draft. Detection without a main folder falls back to manual; manual mode turns
    /// every folder group manual; in detection mode every save scans again and applies that result.
    func saveSettings(_ draft: AppSettings) {
        var settings = draft
        settings.mainFolder = settings.mainFolder.map(ProjectPath.standardize)
        settings.independentRoot = settings.independentRoot.map(ProjectPath.standardize)
        settings.terminalTint = TerminalTint.clamp(settings.terminalTint)
        let previousNotifications = workspace.state.settings.notifications
        if settings.mainFolder == nil {
            settings.groupMode = .manual
        }
        workspace.update { state in
            state.settings = settings
            if settings.groupMode == .manual {
                FolderGroups.convertAllToManual(state: &state)
            }
        }
        attention.settingsChanged(from: previousNotifications)
        pulse.refresh()
        designPresenter.openingChanged(to: settings.designOpening)
        if isHistorySelectionStale {
            selectedHistoryID = nil
        }
        rescanFolderGroups()
    }

    /// Scans the main folder in detection mode and applies the result, unless a newer scan was started or the
    /// settings changed meanwhile.
    func rescanFolderGroups() {
        scanGeneration += 1
        let settings = workspace.state.settings
        guard settings.groupMode == .fromFolders, let mainFolder = settings.mainFolder else { return }
        let generation = scanGeneration
        let scanner = folderScanner
        let home = homeDirectory
        Task {
            let result = await scanner.scanFolders(
                mainFolder: URL(fileURLWithPath: mainFolder, isDirectory: true), home: home
            )
            defer { finishedScans += 1 }
            let current = workspace.state.settings
            guard generation == scanGeneration, current.groupMode == .fromFolders, current.mainFolder == mainFolder
            else { return }
            workspace.update { FolderGroups.reconcile(state: &$0, result: result, mainFolder: mainFolder) }
        }
    }

    /// The empty state's main folder card: the chosen folder is saved like a settings change, so detection mode
    /// scans it.
    func chooseMainFolder() async {
        guard !isModalActive, let folder = await pickFolder(for: .mainFolder) else { return }
        var draft = workspace.state.settings
        draft.mainFolder = ProjectPath.standardize(folder.path)
        saveSettings(draft)
    }

    /// The settings sheet's preview of a draft; never applied.
    func previewScan(mainFolder: String) async -> FolderScanResult {
        await folderScanner.scanFolders(mainFolder: URL(fileURLWithPath: mainFolder, isDirectory: true), home: homeDirectory)
    }

    /// The system folder panel for a settings path; nil when cancelled or a panel is already open.
    func pickFolder(for purpose: FolderPickPurpose) async -> URL? {
        guard !isPickingFolder else { return nil }
        isPickingFolder = true
        defer { isPickingFolder = false }
        return await folderPicker.pickFolder(for: purpose)
    }
}

/// The notice bar of a session in `limit`.
struct LimitNotice: Equatable {
    enum AutoResume: Equatable {
        /// Offers "Don't resume automatically".
        case on
        /// Offers "Resume automatically".
        case optedOut
    }

    /// The reset of the exhausted window while it lies ahead.
    let reset: Date?
    let resumeAt: Date?
    let canContinueNow: Bool
    /// nil when automatic resume does not apply to the session.
    let autoResume: AutoResume?
}

// MARK: - History rows in the sidebar

extension AppModel {
    /// A sidebar history row: its detail replaces the arrangement and no session counts as selected.
    func selectHistory(_ id: String) {
        guard isSidebarHistoryRow(id) else { return }
        selectedHistoryID = id
        mainScreen = .sessions
    }

    /// The selected history row's record.
    var selectedHistoryRecord: SessionRecord? {
        guard let selectedHistoryID else { return nil }
        return history.first { $0.id == selectedHistoryID }
    }

    /// Resume and Start new of a history row, for its detail, context menu and the menu bar. Checks the folder,
    /// so it is evaluated only for the selected row and an opened menu.
    func historyActions(of record: SessionRecord) -> HistoryActions {
        if case let .blocked(block) = historyAction(of: record) {
            return HistoryActions(block: block, canResume: false, canStartNew: false)
        }
        return HistoryActions(
            block: nil,
            canResume: canStartSession && record.resumeSessionID != nil,
            canStartNew: canStartSession
        )
    }

    /// A double click: Resume, else Start new, nothing when blocked.
    func runHistoryAction(_ id: String) async {
        guard let record = history.first(where: { $0.id == id }) else { return }
        switch historyAction(of: record) {
        case .resume: await resumeFromHistory(id)
        case .startNew: startNewFromHistory(id)
        case .blocked: break
        }
    }

    /// The selected history row's actions for the menu bar; nil while none is selected or a sheet is open.
    private var menuHistoryActions: HistoryActions? {
        guard mainScreen == .sessions, !isModalActive, let record = selectedHistoryRecord else { return nil }
        return historyActions(of: record)
    }

    var canResumeSelectedHistory: Bool {
        menuHistoryActions?.canResume ?? false
    }

    var canStartNewSelectedHistory: Bool {
        menuHistoryActions?.canStartNew ?? false
    }

    var canRemoveSelectedHistory: Bool {
        mainScreen == .sessions && !isModalActive && selectedHistoryRecord != nil
    }

    func resumeSelectedHistory() async {
        guard canResumeSelectedHistory, let id = selectedHistoryID else { return }
        await resumeFromHistory(id)
    }

    func startNewSelectedHistory() {
        guard canStartNewSelectedHistory, let id = selectedHistoryID else { return }
        startNewFromHistory(id)
    }

    func removeSelectedHistory() {
        guard canRemoveSelectedHistory, let id = selectedHistoryID else { return }
        removeFromHistory(id)
    }

    func isSidebarHistoryRow(_ id: String) -> Bool {
        sections.contains { $0.history.contains { $0.id == id } }
    }

    var isHistorySelectionStale: Bool {
        guard let selectedHistoryID else { return false }
        return !isSidebarHistoryRow(selectedHistoryID)
    }

    /// Ends the history selection once its record leaves the sidebar's rows (setting, period, search, cap).
    func watchHistorySelection() {
        let stale = withObservationTracking {
            isHistorySelectionStale
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.watchHistorySelection() }
        }
        if stale {
            selectedHistoryID = nil
        }
    }
}

/// What a history row offers now.
struct HistoryActions: Equatable {
    /// Why neither action applies; nil when not blocked.
    let block: HistoryBlock?
    let canResume: Bool
    let canStartNew: Bool
}

/// Why a history or offer record cannot start now.
enum HistoryBlock: Equatable {
    case folderMissing
    case runningElsewhere(pid: Int32)
}

/// One row of the "Waiting for you" list.
struct WaitingRow: Equatable, Identifiable {
    let token: String
    let name: String
    let reason: String
    let waitingSince: Date
    /// The session's terminal is on screen, so the row offers no Open button.
    let isShown: Bool

    var id: String { token }
}

/// One known project in the plus menu.
struct PlusMenuProject: Equatable, Identifiable {
    let path: String
    let label: String
    /// nil shows "no group".
    let groupName: String?
    let openCount: Int
    let isMissing: Bool

    var id: String { path }
}

// MARK: - Changes, same-folder conflicts and worktree moves

extension AppModel {
    // MARK: Changes

    /// Whether a session's changes can be shown, and if not, why.
    func changesAvailability(of token: String) -> ChangesAvailability {
        guard let session = controllers[token], let located = session.gitLocation else { return .locating }
        switch located {
        case let .repo(location):
            return .repo(location)
        case .notRepository:
            return .outsideGit
        case .gitUnavailable:
            return Self.hasGitEntry(above: session.folder.path) ? .unavailable(located) : .outsideGit
        case .refused, .gitTooOld, .filtersInInfoAttributes:
            return .unavailable(located)
        }
    }

    /// The header button and the context menu item: hidden or disabled outside git.
    func hasChangesView(_ token: String) -> Bool {
        switch changesAvailability(of: token) {
        case .repo, .unavailable: true
        case .locating, .outsideGit: false
        }
    }

    /// Cmd+D: the selected session, while no sheet is open.
    var canViewSelectedChanges: Bool {
        guard let selectedToken, mainScreen == .sessions, !isModalActive else { return false }
        return hasChangesView(selectedToken)
    }

    func viewSelectedChanges() {
        guard canViewSelectedChanges, let selectedToken else { return }
        openChanges(selectedToken)
    }

    /// The changes sheet starts with "Since session start" when the session has a baseline.
    func openChanges(_ token: String) {
        raiseMainWindow()
        guard !isModalActive, hasChangesView(token), let session = controllers[token] else { return }
        sheet = .changes(token)
        changes.openSheet(token, base: session.baseline == nil ? .lastCommit : .sessionStart)
    }

    /// Opens a changed file with the plain text app; folders and bundles are revealed in Finder. A deleted file
    /// has nothing to open.
    func openInEditor(_ change: FileChange, of token: String) {
        guard change.change != .deleted, let location = controllers[token]?.repoLocation else { return }
        let url = URL(fileURLWithPath: location.toplevel, isDirectory: true).appendingPathComponent(change.path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return }
        if isDirectory.boolValue {
            urlOpener.revealInFinder(url)
        } else {
            urlOpener.openInTextEditor(url)
        }
    }

    /// Sessions whose terminal is on screen: the selected tab, or the shown side-by-side page.
    var sessionsOnScreen: Set<String> {
        guard mainScreen == .sessions, selectedHistoryID == nil, loginEnvironment != nil else { return [] }
        switch workspace.state.arrangement {
        case .tabs:
            return selectedToken.map { [$0] } ?? []
        case .sideBySide:
            let pages = splitPages
            return pages.isEmpty ? [] : Set(pages[splitPageIndex])
        case .overview:
            return []
        }
    }

    func changesVisible(_ token: String) -> Bool {
        sessionsOnScreen.contains(token)
    }

    func changesTarget(_ token: String) -> ChangesService.Target? {
        guard let session = controllers[token], case let .repo(location)? = session.gitLocation,
              let environment = loginEnvironment
        else { return nil }
        return ChangesService.Target(
            location: location, baseline: session.baseline, baselineFailed: session.baselineFailed,
            environment: environment, hasSignals: session.signalsHint == nil
        )
    }

    /// Tells the changes service whenever the sessions on screen change.
    func watchVisibility() {
        withObservationTracking {
            _ = sessionsOnScreen
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                changes.visibilityChanged(onScreen: sessionsOnScreen)
                watchVisibility()
            }
        }
    }

    /// Keeps snapshot folders of open sessions, of the archive and of snapshots in progress.
    func pruneSnapshots(removeCurrent: Bool = false) {
        let changes = changes!
        Task { [weak self] in
            await changes.prune(keep: { [weak self] in self?.snapshotIDsInUse }, removeCurrent: removeCurrent)
        }
    }

    var snapshotIDsInUse: Set<String> {
        Set(sessions.compactMap(\.baseline?.snapshotID)).union(archive.archive.snapshotIDsInUse)
    }

    static func hasGitEntry(above folder: String) -> Bool {
        var current = ProjectPath.standardize(folder)
        while true {
            if FileManager.default.fileExists(atPath: (current as NSString).appendingPathComponent(".git")) {
                return true
            }
            let parent = (current as NSString).deletingLastPathComponent
            if parent == current || parent.isEmpty { return false }
            current = parent
        }
    }

    // MARK: Same-folder conflicts

    /// Live sessions with signals that wrote in the same working root; token -> the others in start order.
    var conflicts: [String: [String]] {
        WriteConflicts.detect(sessions.filter { $0.signalsHint == nil }.map { session in
            ConflictInput(
                token: session.token,
                workingRoot: session.workingRoot,
                isLive: session.processRunning,
                hadWriteCall: session.tracker?.hadWriteCall ?? false
            )
        })
    }

    /// The conflicts of a session the user has not closed.
    func shownConflicts(of token: String) -> [String] {
        (conflicts[token] ?? []).filter { !dismissedConflicts.contains(ConflictPair(token, $0)) }
    }

    /// The sidebar row's warning mark: shown while the session's bar shows a conflict.
    func showsConflictMark(_ token: String) -> Bool {
        !shownConflicts(of: token).isEmpty
    }

    /// Hides the bar for every pair it shows now, until one of the two closes or moves.
    func dismissConflicts(of token: String) {
        for other in shownConflicts(of: token) {
            dismissedConflicts.insert(ConflictPair(token, other))
        }
    }

    /// What the bar of a session says: the other sessions' names and "project, branch".
    func conflictNotice(of token: String) -> ConflictNotice? {
        let others = shownConflicts(of: token).compactMap { controllers[$0] }
        guard !others.isEmpty, let session = controllers[token] else { return nil }
        var place = [projectLabel(of: summary(of: session), labels: projectLabels)]
        if let location = session.repoLocation {
            place.append(location.branch ?? L10n.string("conflict.detached"))
        }
        return ConflictNotice(names: others.map(displayName(of:)), place: place.joined(separator: ", "))
    }

    fileprivate func dropConflicts(of token: String) {
        dismissedConflicts = dismissedConflicts.filter { !$0.contains(token) }
    }

    fileprivate func noteConflicts() {
        let current = Set(conflicts.keys)
        if !current.isSubset(of: everConflicted) {
            everConflicted.formUnion(current)
        }
    }

    // MARK: Own worktree

    /// Whether "Move into own worktree" applies now: a git folder with a commit whose repo root is neither home
    /// nor `/`, an idle or ended process, no pending pause or move.
    func worktreeAvailability(of token: String) -> WorktreeAvailability {
        guard let session = controllers[token], !session.isClosed, let location = session.repoLocation,
              location.hasCommit,
              location.repoRoot != "/", location.repoRoot != ProjectPath.standardize(homeDirectory.path)
        else { return .unavailable }
        if session.pausePending || session.movingTo != nil || creatingWorktree.contains(token) {
            return .busy
        }
        guard session.processRunning else { return .available }
        if session.signalsHint != nil { return .busy }
        switch session.status {
        case .waiting: return .waiting
        case .running: return .busy
        case .done, .ended, .paused, .error, .limit: return .available
        }
    }

    func openMoveToWorktree(_ token: String) {
        raiseMainWindow()
        guard !isModalActive, worktreeAvailability(of: token) == .available, let session = controllers[token] else {
            return
        }
        worktreeMove = WorktreeMoveModel(app: self, token: token, name: WorktreePlanner.slug(displayName(of: session)))
        sheet = .worktree(token)
    }

    /// Path and branch the worktree would get for `name`.
    func planWorktree(_ token: String, name: String?) async -> Result<WorktreePlan, WorktreeMoveFailure> {
        guard let session = controllers[token], let location = session.repoLocation else {
            return .failure(.notAvailable)
        }
        let tool: GitTool
        switch await gitTool() {
        case let .success(found): tool = found
        case let .failure(failure): return .failure(failure)
        }
        let sessionName = displayName(of: session)
        let home = homeDirectory.path
        return await Task.detached(priority: .userInitiated) {
            WorktreePlanner.plan(
                sessionName: sessionName, requested: name, location: location, home: home,
                pathExists: { FileManager.default.fileExists(atPath: $0) },
                branchExists: { WorktreeCreator(git: tool).branchExists($0, location: location) }
            ).mapError(WorktreeMoveFailure.plan)
        }.value
    }

    /// Creates the worktree, then moves the session: an idle or ended one relaunches there at once, one that
    /// became busy meanwhile at the end of its turn. On failure the session is untouched.
    @discardableResult
    func moveToWorktree(_ token: String, name: String?) async -> Result<URL, WorktreeMoveFailure> {
        guard worktreeAvailability(of: token) == .available, let location = controllers[token]?.repoLocation else {
            return .failure(.notAvailable)
        }
        creatingWorktree.insert(token)
        defer { creatingWorktree.remove(token) }
        let plan: WorktreePlan
        switch await planWorktree(token, name: name) {
        case let .success(planned): plan = planned
        case let .failure(failure): return .failure(failure)
        }
        let tool: GitTool
        switch await gitTool() {
        case let .success(found): tool = found
        case let .failure(failure): return .failure(failure)
        }
        let created = await Task.detached(priority: .userInitiated) {
            WorktreeCreator(git: tool).create(plan: plan, location: location)
        }.value
        let folder: URL
        switch created {
        case let .success(path): folder = URL(fileURLWithPath: path, isDirectory: true)
        case let .failure(failure): return .failure(.create(failure))
        }
        guard let session = controllers[token], !session.isClosed else {
            return .failure(.sessionClosed(plan))
        }
        dropConflicts(of: token)
        moveNotices[token] = nil
        moves[token] = WorktreeMoveInfo(path: plan.path, branch: plan.branch, folder: ProjectPath.standardize(folder.path))
        if session.pausePending {
            session.cancelPause()
        }
        let turnRuns: Bool = switch session.status {
        case .running, .waiting: true
        case .done, .ended, .paused, .error, .limit: false
        }
        if session.processRunning, turnRuns {
            session.relaunchAfterTurn(folder: folder)
        } else {
            session.relaunch(folder: folder)
        }
        if sheet == .worktree(token) {
            sheet = nil
            worktreeMove = nil
        }
        settleMoves()
        return .success(folder)
    }

    /// Cancel of "Moving after this turn": the session stays, the worktree and its branch are kept.
    func cancelPendingMove(_ token: String) {
        controllers[token]?.cancelPendingMove()
        settleMoves()
    }

    func dismissMoveNotice(_ token: String) {
        moveNotices[token] = nil
    }

    /// A move is done once the session runs in its new folder; a move that waits for nothing any more was
    /// cancelled and leaves a note.
    fileprivate func settleMoves() {
        for (token, move) in moves {
            guard let session = controllers[token] else {
                moves[token] = nil
                continue
            }
            if ProjectPath.standardize(session.folder.path) == move.folder {
                moves[token] = nil
                dropConflicts(of: token)
            } else if session.movingTo == nil {
                moves[token] = nil
                moveNotices[token] = move
            }
        }
    }

    private func gitTool() async -> Result<GitTool, WorktreeMoveFailure> {
        guard let environment = loginEnvironment else { return .failure(.notAvailable) }
        switch await changes.git(environment: environment) {
        case let .ready(tool): return .success(tool)
        case .unavailable: return .failure(.gitUnavailable)
        case let .tooOld(version): return .failure(.gitTooOld(version))
        }
    }
}

struct ConflictNotice: Equatable {
    let names: [String]
    /// "project, branch" ("detached" without a branch); only the project outside git.
    let place: String

    /// Three or more sessions name all others.
    @MainActor
    var text: String {
        if names.count == 1 {
            return L10n.format("conflict.one", names[0], place)
        }
        let quoted = names.map { L10n.format("conflict.quoted", $0) }.joined(separator: ", ")
        return L10n.format("conflict.many", L10n.plural("conflict.others", names.count), place, quoted)
    }
}

/// Two session tokens in a fixed order.
struct ConflictPair: Hashable {
    let first: String
    let second: String

    init(_ one: String, _ other: String) {
        (first, second) = one < other ? (one, other) : (other, one)
    }

    func contains(_ token: String) -> Bool {
        first == token || second == token
    }
}

enum ChangesAvailability: Equatable {
    case locating
    case outsideGit
    case repo(GitLocation)
    /// A git folder whose changes cannot be computed: git refused it, is too old or missing, or the repo
    /// configures filters in `info/attributes`.
    case unavailable(GitLocateResult)
}

enum WorktreeAvailability: Equatable {
    case available
    /// Claude Code waits for an answer; the hint says to answer first.
    case waiting
    /// A turn runs, or a pause or move is pending.
    case busy
    /// No git folder with a commit, or the repo root is home or `/`.
    case unavailable
}

enum WorktreeMoveFailure: Error, Equatable {
    case notAvailable
    case gitUnavailable
    case gitTooOld(String)
    case plan(WorktreePlanError)
    case create(WorktreeCreateFailure)
    /// The session closed while the worktree was created; the worktree stays.
    case sessionClosed(WorktreePlan)
}

/// A worktree a session moves or moved into.
struct WorktreeMoveInfo: Equatable {
    let path: String
    let branch: String
    /// The folder the session continues in (standardized).
    let folder: String
}
