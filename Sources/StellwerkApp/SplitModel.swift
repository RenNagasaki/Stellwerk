import Foundation
import Observation
import StellwerkCore

/// Side by side state: the "All open" grid used while no saved layout is active, the temporary layout of "All side
/// by side", added and closed columns, the sticky pane and the shown page; sessions.json keeps them for the next
/// start (`RunView`). Saved layouts and the active layout id live in the workspace.
@MainActor
@Observable
final class SplitModel {
    enum Choice: Hashable {
        case allOpen
        case temporary
        case saved(LayoutID)
    }

    private(set) var allOpenLayout = SavedLayout(name: "", source: .allOpen)
    private(set) var temporaryLayout: SavedLayout?
    private(set) var columns = SplitColumns()
    private(set) var stickyToken: String?
    private(set) var page = 0

    @ObservationIgnored private let workspace: WorkspaceModel

    init(workspace: WorkspaceModel) {
        self.workspace = workspace
    }

    var choice: Choice {
        if temporaryLayout != nil { return .temporary }
        return workspace.state.activeLayoutID.map(Choice.saved) ?? .allOpen
    }

    /// The layout whose rule and grid the panes follow.
    var layout: SavedLayout {
        temporaryLayout ?? workspace.state.activeLayout ?? allOpenLayout
    }

    func tokens(summaries: [SessionSummary], membership: Membership) -> [String] {
        SplitContent.resolve(
            layout: layout, summaries: summaries, membership: membership, groups: workspace.state.groups,
            columns: columns, sticky: stickyToken
        )
    }

    func anchorOrder(summaries: [SessionSummary], membership: Membership) -> [String] {
        SplitContent.resolve(
            layout: layout, summaries: summaries, membership: membership, groups: workspace.state.groups,
            columns: columns, sticky: stickyToken, keepClosed: true
        )
    }

    func pages(of tokens: [String]) -> [[String]] {
        SplitContent.pages(tokens, columns: layout.columns, rows: layout.rows)
    }

    // MARK: Layouts

    func pick(_ choice: Choice) {
        guard choice != self.choice else { return }
        switch choice {
        case .allOpen:
            temporaryLayout = nil
            workspace.update { $0.selectLayout(nil) }
        case let .saved(id):
            temporaryLayout = nil
            workspace.update { $0.selectLayout(id) }
        case .temporary:
            return
        }
        resetContent()
    }

    /// "All side by side": a layout that is not saved in the workspace.
    func showTemporary(source: LayoutSource, columns count: Int) {
        temporaryLayout = SavedLayout(name: "", source: source, columns: count, rows: 1, equalWidths: true)
        resetContent()
    }

    /// Column, row and width edits go to the shown layout; a saved one is saved at once.
    func editLayout(_ change: (inout SavedLayout) -> Void) {
        if var temporary = temporaryLayout {
            change(&temporary)
            temporaryLayout = temporary
        } else if var active = workspace.state.activeLayout {
            change(&active)
            workspace.update { $0.saveLayout(active) }
        } else {
            change(&allOpenLayout)
        }
    }

    /// Saves the shown grid under a new name and source and makes it the active layout.
    @discardableResult
    func save(name: String, source: LayoutSource) -> Bool {
        let current = layout
        let layout = SavedLayout(
            name: name, source: source, columns: current.columns, rows: current.rows, equalWidths: current.equalWidths
        )
        let saved = workspace.update { state in
            guard state.saveLayout(layout) else { return false }
            return state.selectLayout(layout.id)
        }
        if saved {
            temporaryLayout = nil
        }
        return saved
    }

    @discardableResult
    func renameActive(to name: String) -> Bool {
        guard let id = workspace.state.activeLayoutID else { return false }
        return workspace.update { $0.renameLayout(id, to: name) }
    }

    func deleteActive() {
        guard let id = workspace.state.activeLayoutID else { return }
        workspace.update { $0.deleteLayout(id) }
        resetContent()
    }

    /// The workspace turns saved layouts on the group into all open; the temporary one follows.
    func groupDissolved(_ id: GroupID) {
        if temporaryLayout?.source == .group(id) {
            temporaryLayout?.source = .allOpen
        }
    }

    // MARK: Content

    func insert(_ token: String, after anchor: String?) {
        columns.add(token, after: anchor)
    }

    func close(_ token: String) {
        columns.close(token)
        if stickyToken == token {
            stickyToken = nil
        }
    }

    /// The selected pane stays in a waiting only layout while it has focus; a selection outside the panes ends it.
    func focus(_ token: String?, shown tokens: [String]) {
        stickyToken = token.flatMap { tokens.contains($0) ? $0 : nil }
    }

    func show(page: Int) {
        self.page = max(page, 0)
    }

    func removeSession(
        _ token: String, membership: inout Membership, userNames: inout [String: String], shown: [String]
    ) {
        WorkspaceSelection.removeSession(
            token, membership: &membership, userNames: &userNames, columns: &columns, sticky: &stickyToken,
            shown: shown
        )
    }

    // MARK: Saved view

    /// The side-by-side part of the view state the next start restores.
    func view(selectedToken: String?) -> RunView {
        RunView(
            selectedToken: selectedToken, columns: columns, temporaryLayout: temporaryLayout,
            allOpenLayout: allOpenLayout, page: page, stickyToken: stickyToken
        )
    }

    /// Applies a saved view; tokens of rows that were not restored are dropped (`order` is the saved row order,
    /// so columns anchored on a dropped row keep their place).
    func restore(_ view: RunView, restored: Set<String>, order: [String]) {
        var columns = view.columns
        let mentioned = Set(columns.added.flatMap { [$0.token] + ($0.after.map { [$0] } ?? []) })
            .union(columns.closed)
        for token in mentioned.subtracting(restored).sorted() {
            columns.remove(token, shown: order)
        }
        self.columns = columns
        temporaryLayout = view.temporaryLayout
        if let allOpen = view.allOpenLayout {
            allOpenLayout = allOpen
        }
        page = max(view.page, 0)
        stickyToken = view.stickyToken.flatMap { restored.contains($0) ? $0 : nil }
    }

    private func resetContent() {
        columns = SplitColumns()
        stickyToken = nil
        page = 0
    }
}
