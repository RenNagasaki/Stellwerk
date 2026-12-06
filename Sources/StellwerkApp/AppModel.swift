import Foundation
import Observation
import StellwerkCore

/// App-wide state: bridge server, login environment, the sessions in start order, selection, group membership
/// and the persisted workspace. Bridge messages reach their session by launch token only.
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
    var searchQuery = ""
    /// Set by Cmd+K; the sidebar focuses its search field and clears the flag.
    var searchFocusRequested = false
    /// A sidebar row or group header has keyboard focus; a newly shown terminal then leaves the focus there.
    var sidebarHoldsFocus = false
    var overviewOnlyWaiting = false

    let workspace: WorkspaceModel
    let split: SplitModel

    @ObservationIgnored private var controllers: [String: SessionController] = [:]
    @ObservationIgnored private let files: SessionFiles
    @ObservationIgnored private let helperPath: String
    @ObservationIgnored private let folderPicker: FolderPicking
    @ObservationIgnored private let probeRunner: CommandRunning
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private let loadEnvironment: @Sendable () async -> [String: String]
    @ObservationIgnored private let probeSleep: ActivityProbeService.Sleep
    @ObservationIgnored private var probe: ActivityProbeService?
    @ObservationIgnored private var server: BridgeServer?
    @ObservationIgnored private var bridgeFailure: String?
    @ObservationIgnored private var messageTask: Task<Void, Never>?
    @ObservationIgnored private var started = false

    init(
        files: SessionFiles,
        helperPath: String,
        folderPicker: FolderPicking,
        workspaceStore: WorkspaceStore,
        probeRunner: CommandRunning,
        clock: @escaping @MainActor () -> Date,
        loadEnvironment: @escaping @Sendable () async -> [String: String] = { await LoginEnvironment.load() },
        probeSleep: @escaping ActivityProbeService.Sleep = ActivityProbeService.taskSleep
    ) {
        self.files = files
        self.helperPath = helperPath
        self.folderPicker = folderPicker
        self.probeRunner = probeRunner
        self.clock = clock
        self.loadEnvironment = loadEnvironment
        self.probeSleep = probeSleep
        let workspace = WorkspaceModel(store: workspaceStore)
        self.workspace = workspace
        split = SplitModel(workspace: workspace)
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
                    self?.controllers[message.token]?.receive(message)
                }
            }
        )
        self.probe = probe
        probe.start()
        Task {
            loginEnvironment = await loadEnvironment()
        }
    }

    func shutdown() {
        workspace.flush()
        probe?.stop()
        for session in sessions {
            session.shutdown()
        }
        messageTask?.cancel()
        server?.stop()
        files.removeOwnFiles()
    }

    // MARK: Sessions

    var canStartNewSession: Bool {
        loginEnvironment != nil && !isPickingFolder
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

    func chooseFolder() {
        guard canStartNewSession else { return }
        isPickingFolder = true
        Task {
            let folder = await folderPicker.pickFolder()
            isPickingFolder = false
            if let folder {
                startSession(in: folder)
            }
        }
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
        split.removeSession(token, membership: &membership, userNames: &userNames, shown: shown)
    }

    private func startSession(in folder: URL) {
        guard let environment = loginEnvironment else { return }
        let token = UUID().uuidString.lowercased()
        let group = WorkspaceSelection.groupForNewSession(selected: selectedToken, membership: membership)
        let session = SessionController(
            token: token,
            folder: folder,
            environment: environment,
            files: files,
            helperPath: helperPath,
            bridge: bridgeAvailability,
            clock: clock
        )
        let anchor = focusedPane
        controllers[token] = session
        sessions.append(session)
        if let group {
            membership[token] = group
        }
        // A new session must be on screen so its terminal gets a window and its PTY starts.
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
    }

    private func startBridge() {
        do {
            try files.prepareDirectory()
            files.removeStale()
            let server = try BridgeServer(socketPath: files.socketPath)
            self.server = server
            messageTask = Task { [weak self] in
                for await message in server.messages {
                    self?.controllers[message.token]?.receive(message)
                }
            }
        } catch {
            bridgeFailure = String(describing: error)
        }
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
        sessions.map(summary(of:))
    }

    func summary(of session: SessionController) -> SessionSummary {
        let tracker = session.tracker
        let snapshot = tracker?.latestSnapshot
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
            lastActivity: tracker?.lastActivity
        )
    }

    func displayName(of session: SessionController) -> String {
        SessionNaming.displayName(
            userName: userNames[session.token], claudeTitle: session.claudeTitle, folder: session.folder.path
        )
    }

    var projectLabels: [String: String] {
        ProjectLabels.make(sessions.map(\.folder.path))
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

    /// The group a session belongs to; nil for Ungrouped, also when its group no longer exists.
    func groupID(of token: String) -> GroupID? {
        workspace.state.group(membership[token])?.id
    }

    /// Sessions of a group (nil = Ungrouped) in start order.
    func sessions(inGroup group: GroupID?) -> [SessionController] {
        sessions.filter { groupID(of: $0.token) == group }
    }

    var accountLimits: StatusLineSnapshot? {
        AccountLimits.newest(sessions.compactMap { session in
            guard let snapshot = session.tracker?.latestSnapshot, let receivedAt = session.snapshotReceivedAt else {
                return nil
            }
            return (snapshot, receivedAt: receivedAt)
        })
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
        let name = nextGroupName()
        return workspace.update { $0.addGroup(named: name) }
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

    /// Members move to Ungrouped; saved and temporary layouts on the group show all open sessions instead.
    func dissolveGroup(_ id: GroupID) {
        var membership = self.membership
        guard workspace.update({ $0.dissolveGroup(id, membership: &membership) }) else { return }
        self.membership = membership
        split.groupDissolved(id)
    }

    /// `group` nil moves the session to Ungrouped.
    func moveSession(_ token: String, to group: GroupID?) {
        guard controllers[token] != nil else { return }
        workspace.state.moveSession(token, to: group, membership: &membership)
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

    /// "All side by side": a temporary layout with the group's sessions in one row.
    func showSideBySide(group: GroupID?) {
        let members = sessions(inGroup: group).map(\.token)
        split.showTemporary(source: group.map(LayoutSource.group) ?? .ungrouped, columns: members.count)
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

    func liveTokens(inGroup group: GroupID?) -> [String] {
        sessions(inGroup: group).filter(\.processRunning).map(\.token)
    }
}
