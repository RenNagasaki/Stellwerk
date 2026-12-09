import SwiftUI

/// Left sidebar (or its rail), main area, right group panel (or its rail).
struct RootView: View {
    static let sidebarWidth: CGFloat = 300
    static let mainMinimumWidth: CGFloat = 420
    static let minimumWidth = sidebarWidth + mainMinimumWidth + GroupPanel.width + 2

    let model: AppModel

    var body: some View {
        let state = model.workspace.state
        HStack(spacing: 0) {
            if state.leftCollapsed {
                SessionRail(model: model)
            } else {
                SessionSidebar(model: model)
                    .frame(width: Self.sidebarWidth)
            }
            VerticalBorder()
            MainArea(model: model)
                .frame(minWidth: Self.mainMinimumWidth, maxWidth: .infinity, maxHeight: .infinity)
            VerticalBorder()
            if state.rightCollapsed {
                GroupRail(model: model)
            } else {
                GroupPanel(model: model)
            }
        }
        .frame(minHeight: 460)
        .background(Theme.background)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
        .modifier(ConfirmationAlert(model: model))
        .sheet(item: Binding(get: { model.renameTarget }, set: { if $0 == nil { model.cancelRename() } })) { target in
            RenameSheet(model: model, target: target)
                .allowsWindowActivationEvents(model.acceptsFirstClick)
        }
        .sheet(item: Binding(get: { model.sheet }, set: { if $0 == nil { model.closeSheet() } })) { sheet in
            sheetContent(sheet)
                .allowsWindowActivationEvents(model.acceptsFirstClick)
        }
        .allowsWindowActivationEvents(model.acceptsFirstClick)
    }

    @ViewBuilder
    private func sheetContent(_ sheet: AppModel.Sheet) -> some View {
        switch sheet {
        case .settings: SettingsSheet(model: model)
        case .newProject:
            if let newProject = model.newProject {
                NewProjectSheet(model: newProject)
            }
        case .independent: IndependentSheet(model: model)
        case .restoreSelection: RestoreSelectionSheet(model: model)
        case let .changes(token): ChangesSheet(model: model, token: token)
        case .worktree:
            if let move = model.worktreeMove {
                WorktreeSheet(app: model, model: move)
            }
        }
    }
}

private struct VerticalBorder: View {
    var body: some View {
        Rectangle().fill(Theme.border).frame(width: 1)
    }
}
