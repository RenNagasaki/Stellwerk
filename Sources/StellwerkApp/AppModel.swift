import Foundation
import Observation
import StellwerkCore

/// App-wide state: bridge server, login environment, the sessions in start order, selection, group membership
/// and the persisted workspace. Bridge messages reach their session by launch token only, through `launchIndex`.
@MainActor
@Observable
final class AppModel {
    private(set) var loginEnvironment: [String: String]?
    private(set) var sessions: [SessionController] = []
    private(set) var isPickingFolder = false
    private(set) var selectedToken: String?
    private(set) var membership: Membership = [:]
    private(set) var userNames: [String: String] = [:]
    private(set) var renameTarget: RenameTarget?
    private(set) var confirmation: Confirmation?
    private(set) var sheet: Sheet?
    /// The new project sheet's state while it is open.
    private(set) var newProject: NewProjectModel?
    /// A start is creating its folder or launching; the start buttons are disabled meanwhile.
    private(set) var isStarting = false
    /// Why the last independent start failed, shown in its sheet.
    private(set) var independentError: String?
    var searchQuery = ""
    /// Set by Cmd+K; the sidebar focuses its search field and clears the flag.
    var searchFocusRequested = false
    /// A sidebar row or group header has keyboard focus; a newly shown terminal then leaves the focus there.
    var sidebarHoldsFocus = false
    var overviewOnlyWaiting = false

    let workspace: WorkspaceModel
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
    @ObservationIgnored private let urlOpener: URLOpening
    /// Set once at the end of `init`; its closures need `self`.
    @ObservationIgnored private(set) var attention: AttentionCenter!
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
        loadEnvironment: @escaping @Sendable () async -> [String: String] = { await LoginEnvironment.load() },
        probeSleep: @escaping ActivityProbeService.Sleep = ActivityProbeService.taskSleep,
        attentionSleep: @escaping ActivityProbeService.Sleep = ActivityProbeService.taskSleep,
        pauseSleep: @escaping ActivityProbeService.Sleep = ActivityProbeService.taskSleep,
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
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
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
        Task {
            loginEnvironment = await loadEnvironment()
        }
        rescanFolderGroups()
    }

    /// Closes every session before the socket and settings files are removed, so no relaunch starts.
    func shutdown() {
        workspace.flush()
        probe?.stop()
        attention.shutdown()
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
        loginEnvironment != nil && !isModalActive
    }

    /// The start buttons in the plus menu and the sheets.
    var canStartSession: Bool {
        loginEnvironment != nil && !isStarting && !isPickingFolder
    }

    var liveCount: Int {
        sessions.filter(\.processRunning).count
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
    }

    func selectNext() {
        if let token = WorkspaceSelection.next(from: selectedToken, in: visibleOrder) {
            select(token)
        }
    }

    func selectPrevious() {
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

    /// Stops a live session and removes it; the next session in sidebar order is selected, else the previous.
    func close(_ token: String) {
        guard let session = controllers[token] else { return }
        let shown = split.anchorOrder(summaries: summaries, membership: membership)
        if selectedToken == token {
            selectedToken = WorkspaceSelection.afterClose(selected: token, order: visibleOrder)
        }
        session.shutdown()
        controllers[token] = nil
        sessions.removeAll { $0.token == token }
        launchIndex = launchIndex.filter { $0.value != token }
        split.removeSession(token, membership: &membership, userNames: &userNames, shown: shown)
        attention.closed(token)
    }

    enum OpenAs {
        case tab
        case columnBeside
    }

    /// Launches `claude` in `folder` in `group` as given. A new session must be on screen so its terminal gets a
    /// window and its PTY starts.
    @discardableResult
    func startSession(
        in folder: URL,
        group: GroupID?,
        userName: String? = nil,
        isIndependent: Bool = false,
        openAs: OpenAs = .tab
    ) -> String? {
        guard let environment = loginEnvironment else { return nil }
        let token = UUID().uuidString.lowercased()
        let session = SessionController(
            token: token,
            folder: folder,
            isIndependent: isIndependent,
            environment: environment,
            files: files,
            helperPath: helperPath,
            bridge: { [weak self] in self?.bridgeAvailability ?? .unavailable("") },
            clock: clock,
            pauseSleep: pauseSleep,
            onEvent: { [weak self] event in self?.handle(event) }
        )
        let anchor = focusedPane
        controllers[token] = session
        launchIndex[token] = token
        sessions.append(session)
        if let group, workspace.state.group(group) != nil {
            membership[token] = group
        }
        if let name = userName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            userNames[token] = name
        }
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
    }

    private func handle(_ event: SessionEvent) {
        if case let .launched(sessionToken, launchToken, previous) = event {
            launchIndex[previous] = nil
            launchIndex[launchToken] = sessionToken
        }
        attention.handle(event)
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
            tokens: snapshot?.totalTokens,
            cost: snapshot?.totalCostUSD,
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

    var sections: [SidebarSection] {
        SidebarSections.make(
            summaries: summaries,
            groups: workspace.state.groups,
            membership: membership,
            sort: workspace.state.sortMode,
            query: searchQuery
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

    /// Sessions of a bucket in start order.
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
        guard controllers[token] != nil else { return }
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
        controllers[token]?.pause()
    }

    func cancelPause(_ token: String) {
        controllers[token]?.cancelPause()
    }

    /// Resume or Restart of one ended session, which is then shown.
    func resume(_ token: String) {
        guard let session = controllers[token], session.resumeAction != nil else { return }
        session.relaunch()
        reveal(token)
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
        for token in pausableTokens(in: bucket) {
            controllers[token]?.pause()
        }
    }

    /// Changes neither selection nor arrangement.
    func resumeAll(_ bucket: SessionBucket) {
        for token in pausedTokens(in: bucket) {
            controllers[token]?.relaunch()
        }
    }

    /// The limit cut the session's turn short and its process still runs.
    func canContinueNow(_ token: String) -> Bool {
        guard let session = controllers[token], session.processRunning, case .limit = session.status else { return false }
        return session.tracker?.limitInterruptedTurn ?? false
    }

    /// Relaunches an interrupted limit session with the continue prompt and shows it.
    func continueNow(_ token: String) {
        guard canContinueNow(token) else { return }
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
        controllers[token]?.relaunch(prompt: continuePrompt)
    }

    private func limitSession(_ session: SessionController, account: StatusLineSnapshot?) -> AttentionCenter.LimitSession {
        AttentionCenter.LimitSession(
            token: session.token,
            status: session.status,
            processRunning: session.processRunning,
            interrupted: session.tracker?.limitInterruptedTurn ?? false,
            pausePending: session.pausePending,
            reset: LimitTiming.reset(for: session.status, account: account, now: clock())
        )
    }

    private func limitSessions() -> [AttentionCenter.LimitSession] {
        let account = accountLimits
        return sessions.map { limitSession($0, account: account) }
    }

    // MARK: Workspace

    func setArrangement(_ arrangement: Arrangement) {
        workspace.update { $0.arrangement = arrangement }
    }

    func setSortMode(_ mode: SortMode) {
        workspace.update { $0.sortMode = mode }
    }

    func toggleLeftSidebar() {
        workspace.update { $0.leftCollapsed.toggle() }
    }

    func toggleRightSidebar() {
        workspace.update { $0.rightCollapsed.toggle() }
    }

    func focusSearch() {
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

    func moveGroupUp(_ id: GroupID) {
        workspace.update { $0.moveGroupUp(id) }
    }

    func moveGroupDown(_ id: GroupID) {
        workspace.update { $0.moveGroupDown(id) }
    }

    /// Members move to Ungrouped or back to Independent; saved and temporary layouts on the group show all open
    /// sessions instead. Folder groups are not dissolved.
    func dissolveGroup(_ id: GroupID) {
        var membership = self.membership
        guard workspace.update({ $0.dissolveGroup(id, membership: &membership) }) else { return }
        self.membership = membership
        split.groupDissolved(id)
    }

    /// Ungrouped and Independent both put the session back where its launch decided; a project session cannot
    /// move to Independent.
    @discardableResult
    func moveSession(_ token: String, to bucket: SessionBucket) -> Bool {
        guard let session = controllers[token] else { return false }
        return workspace.state.moveSession(
            token, isIndependent: session.isIndependent, to: bucket, membership: &membership
        )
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
        guard canShowNextPage else { return }
        split.show(page: splitPageIndex + 1)
    }

    func showPreviousPage() {
        guard canShowPreviousPage else { return }
        split.show(page: splitPageIndex - 1)
    }

    /// "Open as column beside": right after the focused pane, then shown and selected.
    func openAsColumnBeside(_ token: String) {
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
        guard isLive(token) else { return }
        confirmation = .stop(token)
    }

    /// Close of a live session asks first, then stops and removes it; an ended session is removed at once.
    func requestClose(_ token: String) {
        if isLive(token) {
            confirmation = .close(token)
        } else {
            close(token)
        }
    }

    /// "Stop group" and "Stop all": one action with one confirmation for the live sessions of the list.
    func requestStopAll(_ tokens: [String]) {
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

        var id: Self { self }
    }

    func openNewProject() {
        guard canOpenStartCommands else { return }
        newProject = NewProjectModel(app: self)
        sheet = .newProject
    }

    func openIndependent() {
        guard canOpenStartCommands else { return }
        independentError = nil
        sheet = .independent
    }

    func openSettings() {
        guard !isModalActive else { return }
        sheet = .settings
    }

    /// A folder panel on top of the sheet keeps it open.
    func closeSheet() {
        guard !isPickingFolder else { return }
        sheet = nil
        newProject = nil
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

    /// Applies the settings sheet's draft. Detection without a main folder falls back to manual; manual mode turns
    /// every folder group manual; in detection mode every save scans again and applies that result.
    func saveSettings(_ draft: AppSettings) {
        var settings = draft
        settings.mainFolder = settings.mainFolder.map(ProjectPath.standardize)
        settings.independentRoot = settings.independentRoot.map(ProjectPath.standardize)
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
