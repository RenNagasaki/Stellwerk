import StellwerkCore
import SwiftUI

@main
struct StellwerkApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                SettingsMenuItem(model: appDelegate.model)
            }
            CommandGroup(replacing: .newItem) {
                NewSessionMenuItems(model: appDelegate.model)
            }
            CommandGroup(replacing: .sidebar) {
                SidebarMenuItems(model: appDelegate.model)
            }
            CommandGroup(before: .toolbar) {
                ArrangementMenuItems(model: appDelegate.model)
            }
            CommandMenu(L10n.string("menu.sessions")) {
                SessionMenuItems(model: appDelegate.model)
            }
            CommandMenu(L10n.string("menu.group")) {
                GroupMenuItems(model: appDelegate.model)
            }
        }
    }
}

private struct SettingsMenuItem: View {
    let model: AppModel

    var body: some View {
        Button(L10n.string("menu.settings"), action: model.openSettings)
            .keyboardShortcut(",")
            .disabled(model.isModalActive)
    }
}

private struct NewSessionMenuItems: View {
    let model: AppModel

    var body: some View {
        Button(L10n.string("menu.newProject"), action: model.openNewProject)
            .keyboardShortcut("o")
            .disabled(!model.canOpenStartCommands)
        Button(L10n.string("menu.newIndependent"), action: model.openIndependent)
            .keyboardShortcut("n")
            .disabled(!model.canOpenStartCommands)
    }
}

private struct SidebarMenuItems: View {
    let model: AppModel

    var body: some View {
        let state = model.workspace.state
        Button(
            state.leftCollapsed ? L10n.string("menu.showSessionSidebar") : L10n.string("menu.hideSessionSidebar"),
            action: model.toggleLeftSidebar
        )
        .keyboardShortcut("b")
        Button(
            state.rightCollapsed ? L10n.string("menu.showGroupPanel") : L10n.string("menu.hideGroupPanel"),
            action: model.toggleRightSidebar
        )
        .keyboardShortcut("b", modifiers: [.command, .option])
    }
}

private struct ArrangementMenuItems: View {
    let model: AppModel

    var body: some View {
        Button(ArrangementPicker.label(.tabs)) { model.setArrangement(.tabs) }
            .keyboardShortcut("1")
        Button(ArrangementPicker.label(.sideBySide)) { model.setArrangement(.sideBySide) }
            .keyboardShortcut("2")
        Button(ArrangementPicker.label(.overview)) { model.setArrangement(.overview) }
            .keyboardShortcut("0")
        Button(L10n.string("split.previousPage"), action: model.showPreviousPage)
            .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            .disabled(!model.canShowPreviousPage)
        Button(L10n.string("split.nextPage"), action: model.showNextPage)
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            .disabled(!model.canShowNextPage)
        Divider()
    }
}

/// Ctrl+Tab and Ctrl+Shift+Tab switch sessions through AppDelegate's key monitor, not through these items.
private struct SessionMenuItems: View {
    let model: AppModel

    var body: some View {
        Button(L10n.string("menu.search"), action: model.focusSearch)
            .keyboardShortcut("k")
        Button(L10n.string("menu.focusSessionList"), action: model.focusSessionList)
            .keyboardShortcut("l")
            .disabled(model.isModalActive)
        Button(L10n.string("menu.focusTerminal"), action: model.focusTerminal)
            .keyboardShortcut(.return)
            .disabled(!model.canFocusTerminal)
        Divider()
        Button(L10n.string("menu.nextSession"), action: model.selectNext)
            .keyboardShortcut("]", modifiers: [.command, .shift])
            .disabled(!model.canSwitchSessions)
        Button(L10n.string("menu.previousSession"), action: model.selectPrevious)
            .keyboardShortcut("[", modifiers: [.command, .shift])
            .disabled(!model.canSwitchSessions)
        Divider()
        Button(L10n.string("menu.viewChanges"), action: model.viewSelectedChanges)
            .keyboardShortcut("d")
            .disabled(!model.canViewSelectedChanges)
        DesignMenuItems(model: model)
        Divider()
        Button(L10n.string("history.resume")) {
            Task { await model.resumeSelectedHistory() }
        }
        .disabled(!model.canResumeSelectedHistory)
        Button(L10n.string("history.startNew"), action: model.startNewSelectedHistory)
            .disabled(!model.canStartNewSelectedHistory)
        Button(L10n.string("history.remove"), action: model.removeSelectedHistory)
            .disabled(!model.canRemoveSelectedHistory)
        if let token = model.selectedToken, model.mainScreen == .sessions {
            Divider()
            SessionContextMenu(model: model, token: token, inMenuBar: true)
                .disabled(model.isModalActive)
        }
    }
}

/// The group header menu for keyboard use: the focused group header, else the selected session's group,
/// Ungrouped or Independent.
private struct GroupMenuItems: View {
    let model: AppModel

    var body: some View {
        switch model.menuBucket {
        case let .group(id)?:
            if let group = model.workspace.state.group(id) {
                GroupContextMenu(model: model, group: group)
                    .disabled(model.isModalActive)
            }
        case let bucket?:
            BucketContextMenu(model: model, bucket: bucket)
                .disabled(model.isModalActive)
        case nil:
            Button(L10n.string("menu.noGroupTarget")) {}
                .disabled(true)
        }
    }
}
