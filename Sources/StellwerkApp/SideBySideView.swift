import StellwerkCore
import SwiftUI

/// Side by side: header with the shown groups, layout controls, and one page of panes of the active layout.
struct SideBySideView: View {
    let model: AppModel
    @State private var layoutSheet: LayoutSheet.Mode?
    @State private var confirmingDelete = false
    @State private var areaTargeted = false

    var body: some View {
        let tokens = model.splitTokens
        let layout = model.split.layout
        let pages = SplitContent.pages(tokens, columns: layout.columns, rows: layout.rows)
        let pageIndex = model.splitPageIndex
        VStack(spacing: 0) {
            MainBar(model: model, title: L10n.plural("split.title", tokens.count), subtitle: Text(subtitle(tokens)))
            SplitControls(
                model: model,
                layout: layout,
                pageCount: pages.count,
                pageIndex: pageIndex,
                onSave: { layoutSheet = .save },
                onRename: { layoutSheet = .rename },
                onDelete: { confirmingDelete = true }
            )
            if pages.isEmpty {
                PlaceholderView(text: L10n.string("split.empty"))
                    .sessionDropTarget(isTargeted: $areaTargeted) { token, _ in
                        model.insertColumn(token, after: tokens.last)
                        return true
                    }
                    .dropHighlight(areaTargeted, cornerRadius: 0)
            } else {
                SplitGrid(model: model, page: pages[pageIndex], allTokens: tokens, layout: layout)
            }
        }
        .sheet(item: $layoutSheet) { mode in
            LayoutSheet(model: model, mode: mode) { layoutSheet = nil }
                .allowsWindowActivationEvents(model.acceptsFirstClick)
        }
        .alert(L10n.format("layout.deleteTitle", layout.name), isPresented: $confirmingDelete) {
            Button(L10n.string("layout.deleteConfirm"), role: .destructive) { model.split.deleteActive() }
            Button(L10n.string("common.cancel"), role: .cancel) {}
        } message: {
            Text(L10n.string("layout.deleteMessage"))
        }
    }

    /// "Independent · Shop · Tooling · Ungrouped · Drag sessions here from the sidebar"
    private func subtitle(_ tokens: [String]) -> String {
        let shown = Set(tokens.map(model.bucket(of:)))
        let order: [SessionBucket] = [.independent] + model.workspace.state.groups.map { .group($0.id) } + [.ungrouped]
        var parts = order.filter(shown.contains).map(model.title(of:))
        parts.append(L10n.string("split.dragHint"))
        return parts.joined(separator: " \u{00B7} ")
    }
}

/// Page control, column and row steppers, layout menu and the equal widths switch.
private struct SplitControls: View {
    let model: AppModel
    let layout: SavedLayout
    let pageCount: Int
    let pageIndex: Int
    let onSave: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                if pageCount > 1 {
                    pageControl
                }
                CountStepper(
                    label: L10n.string("split.columns"),
                    value: layout.columns,
                    decrementLabel: L10n.string("split.fewerColumns"),
                    incrementLabel: L10n.string("split.moreColumns"),
                    canDecrement: layout.columns > 1,
                    canIncrement: layout.columns < SavedLayout.maxColumns,
                    onChange: { value in model.split.editLayout { $0.columns = value } }
                )
                CountStepper(
                    label: L10n.string("split.rows"),
                    value: layout.rows,
                    decrementLabel: L10n.string("split.fewerRows"),
                    incrementLabel: L10n.string("split.moreRows"),
                    canDecrement: layout.rows > 1,
                    canIncrement: layout.rows < SavedLayout.maxRows
                        && layout.columns * (layout.rows + 1) <= SavedLayout.maxPanesPerPage,
                    onChange: { value in model.split.editLayout { $0.rows = value } }
                )
                layoutMenu
                Toggle(
                    L10n.string("split.equalWidths"),
                    isOn: Binding(
                        get: { layout.equalWidths },
                        set: { value in model.split.editLayout { $0.equalWidths = value } }
                    )
                )
                .toggleStyle(.checkbox)
                .font(.system(size: 13))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.never)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.border).frame(height: 1)
        }
    }

    private var pageControl: some View {
        HStack(spacing: 4) {
            Button(action: model.showPreviousPage) {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(IconButtonStyle())
            .disabled(pageIndex == 0)
            .help(L10n.string("split.previousPage"))
            .accessibilityLabel(L10n.string("split.previousPage"))
            Text(L10n.format("split.page", pageIndex + 1, pageCount))
                .font(.system(size: 13, design: .monospaced))
                .frame(minWidth: 44)
            Button(action: model.showNextPage) {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(IconButtonStyle())
            .disabled(pageIndex + 1 >= pageCount)
            .help(L10n.string("split.nextPage"))
            .accessibilityLabel(L10n.string("split.nextPage"))
        }
        .padding(.horizontal, 4)
        .background(RoundedRectangle(cornerRadius: 9).fill(Theme.sidebar))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.border, lineWidth: 1))
    }

    private var layoutMenu: some View {
        let choice = model.split.choice
        let isSaved = if case .saved = choice { true } else { false }
        return Menu {
            Picker(
                L10n.string("split.layout"),
                selection: Binding(get: { model.split.choice }, set: { model.split.pick($0) })
            ) {
                Text(L10n.string("layout.allOpen")).tag(SplitModel.Choice.allOpen)
                if model.split.temporaryLayout != nil {
                    Text(L10n.string("layout.temporary")).tag(SplitModel.Choice.temporary)
                }
                ForEach(model.workspace.state.layouts) { saved in
                    Text(saved.name).tag(SplitModel.Choice.saved(saved.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button(L10n.string("layout.save"), action: onSave)
            Button(L10n.string("layout.rename"), action: onRename)
                .disabled(!isSaved)
            Button(L10n.string("layout.delete"), action: onDelete)
                .disabled(!isSaved)
        } label: {
            Text(L10n.format("split.layoutLabel", layoutName(choice)))
        }
        .fixedSize()
    }

    private func layoutName(_ choice: SplitModel.Choice) -> String {
        switch choice {
        case .allOpen: L10n.string("layout.allOpen")
        case .temporary: L10n.string("layout.temporary")
        case .saved: layout.name
        }
    }
}

private struct CountStepper: View {
    let label: String
    let value: Int
    let decrementLabel: String
    let incrementLabel: String
    let canDecrement: Bool
    let canIncrement: Bool
    let onChange: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondaryText)
                .padding(.leading, 8)
            Button {
                onChange(value - 1)
            } label: {
                Image(systemName: "minus")
            }
            .buttonStyle(IconButtonStyle())
            .disabled(!canDecrement)
            .help(decrementLabel)
            .accessibilityLabel(decrementLabel)
            Text(String(value))
                .font(.system(size: 14, weight: .medium, design: .monospaced))
                .frame(minWidth: 22)
            Button {
                onChange(value + 1)
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(IconButtonStyle())
            .disabled(!canIncrement)
            .help(incrementLabel)
            .accessibilityLabel(incrementLabel)
        }
        .background(RoundedRectangle(cornerRadius: 9).fill(Theme.sidebar))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.border, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}
