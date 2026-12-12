import StellwerkCore
import SwiftUI

/// Left sidebar: open count, account limits, New session, search, sort, sections of session rows, New group,
/// History.
struct SessionSidebar: View {
    let model: AppModel
    @FocusState private var searchFocused: Bool
    @FocusState private var focus: SidebarFocus?

    var body: some View {
        let sections = model.sections
        let labels = model.sidebarProjectLabels
        let searching = !model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        VStack(alignment: .leading, spacing: 0) {
            header
            if let limits = model.accountLimits {
                LimitsCard(snapshot: limits)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
            }
            searchRow
            SegmentedControl(
                options: SortMode.allCases,
                selection: model.workspace.state.sortMode,
                label: Self.sortLabel,
                onSelect: model.setSortMode,
                accessibilityLabel: L10n.string("sort.label")
            )
            .padding(.horizontal, 8)
            .padding(.bottom, 8)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if model.sessions.isEmpty && model.sidebarHistory.isEmpty {
                            SidebarHint(text: L10n.string("sidebar.empty"), systemImage: "apple.terminal")
                        } else if searching && sections.allSatisfy({ $0.rowCount == 0 }) {
                            SidebarHint(text: L10n.string("sidebar.noMatch"))
                        }
                        // One flat ForEach: a lazy stack keeps a row that moves into another nested ForEach
                        // (a status change in Status sort) on its old content.
                        ForEach(SidebarListItem.items(sections)) { item in
                            switch item {
                            case let .header(section):
                                SectionHeader(model: model, section: section, focus: $focus)
                            case let .session(summary):
                                SessionRow(
                                    model: model,
                                    summary: summary,
                                    projectLabel: model.projectLabel(of: summary, labels: labels),
                                    selected: summary.token == model.selectedToken,
                                    focus: $focus
                                )
                            case let .history(record):
                                HistorySessionRow(
                                    model: model,
                                    record: record,
                                    projectLabel: HistoryPresentation.projectLabel(record, labels: labels),
                                    selected: record.id == model.selectedHistoryID,
                                    focus: $focus
                                )
                            }
                        }
                    }
                }
                .scrollIndicators(.automatic)
                .onAppear { takeSessionListFocusRequest(proxy) }
                .onChange(of: model.sessionListFocusRequested) { takeSessionListFocusRequest(proxy) }
            }

            Button {
                model.addGroup()
            } label: {
                Label(L10n.string("sidebar.newGroup"), systemImage: "folder.badge.plus")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                    .padding(.leading, 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 8)

            Button {
                model.showMainScreen(.history)
            } label: {
                Label(L10n.string("sidebar.history"), systemImage: "clock.arrow.circlepath")
                    .font(.system(size: 13))
                    .foregroundStyle(model.mainScreen == .history ? Theme.text : Theme.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                    .padding(.leading, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(model.mainScreen == .history ? Theme.selectedRow : Color.clear)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(model.mainScreen == .history ? .isSelected : [])
        }
        .padding(.horizontal, 8)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .background(Theme.sidebar)
        .onAppear(perform: takeSearchFocusRequest)
        .onChange(of: model.searchFocusRequested) { takeSearchFocusRequest() }
        .onChange(of: focus) {
            model.sidebarHoldsFocus = focus != nil
            if case let .group(id)? = focus {
                model.focusedGroup = id
            } else {
                model.focusedGroup = nil
            }
        }
        .onChange(of: model.terminalFocusRequest) {
            focus = nil
            searchFocused = false
        }
        .onDisappear {
            model.sidebarHoldsFocus = false
            model.focusedGroup = nil
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(L10n.string("sidebar.title"))
                .font(.system(size: 16, weight: .semibold))
            Spacer()
            Text(L10n.plural("sidebar.openCount", model.sessions.count))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.secondaryText)
            Button(action: model.toggleLeftSidebar) {
                Image(systemName: "sidebar.left")
            }
            .buttonStyle(IconButtonStyle())
            .help(L10n.string("sidebar.collapse"))
            .accessibilityLabel(L10n.string("sidebar.collapse"))
        }
        .padding(.leading, 8)
        .padding(.bottom, 8)
    }

    private var searchRow: some View {
        @Bindable var model = model
        return HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.secondaryText)
                    .accessibilityHidden(true)
                TextField(
                    L10n.string("sidebar.searchLabel"),
                    text: $model.searchQuery,
                    prompt: Text(L10n.string("sidebar.searchPrompt"))
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($searchFocused)
                .onExitCommand { model.searchQuery = "" }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 36)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.background))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.inputBorder, lineWidth: 1))

            PlusMenuButton(model: model) {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .semibold))
            }
            .buttonStyle(DesignButtonStyle.primary)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 12)
    }

    /// Focuses the selected row, else the first open row, else the first history row; a lazy row is scrolled
    /// into view first so it exists.
    private func takeSessionListFocusRequest(_ proxy: ScrollViewProxy) {
        guard model.sessionListFocusRequested else { return }
        model.sessionListFocusRequested = false
        guard let target = Self.focusTarget(in: model.sections, selectedToken: model.selectedToken,
                                            selectedHistoryID: model.selectedHistoryID) else {
            searchFocused = true
            return
        }
        switch target {
        case let .session(token): proxy.scrollTo(SidebarListItem.ID.session(token))
        case let .history(id): proxy.scrollTo(SidebarListItem.ID.history(id))
        case .group: break
        }
        model.sidebarHoldsFocus = true
        Task { @MainActor in focus = target }
    }

    /// Where Move Focus to Session List lands; nil when the sidebar shows no row.
    static func focusTarget(in sections: [SidebarSection], selectedToken: String?, selectedHistoryID: String?) -> SidebarFocus? {
        let tokens = sections.flatMap(\.sessions).map(\.token)
        let records = sections.flatMap(\.history).map(\.id)
        if let selectedToken, tokens.contains(selectedToken) { return .session(selectedToken) }
        if let selectedHistoryID, records.contains(selectedHistoryID) { return .history(selectedHistoryID) }
        if let first = tokens.first { return .session(first) }
        return records.first.map(SidebarFocus.history)
    }

    private func takeSearchFocusRequest() {
        guard model.searchFocusRequested else { return }
        model.searchFocusRequested = false
        searchFocused = true
    }

    static func sortLabel(_ mode: SortMode) -> String {
        switch mode {
        case .groups: L10n.string("sort.groups")
        case .projects: L10n.string("sort.projects")
        case .status: L10n.string("sort.status")
        }
    }
}

private struct SidebarHint: View {
    let text: String
    var systemImage: String?

    var body: some View {
        VStack(spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(Theme.separator)
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 220)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 24)
    }
}
