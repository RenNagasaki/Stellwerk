import AppKit
import StellwerkCore
import SwiftUI

/// The one launch action a session offers next to Stop: Pause while it runs (Don't Pause while a pause is
/// pending), Resume or Restart once it ended.
enum SessionLifecycle: Equatable {
    case pause(enabled: Bool)
    case dontPause
    case resume
    case restart

    @MainActor
    static func of(_ session: SessionController) -> SessionLifecycle? {
        if session.pausePending { return .dontPause }
        if session.processRunning { return .pause(enabled: session.canPause) }
        switch session.resumeAction {
        case .resume?: return .resume
        case .restart?: return .restart
        case nil: return nil
        }
    }

    var title: String {
        switch self {
        case .pause: L10n.string("session.pause")
        case .dontPause: L10n.string("session.dontPause")
        case .resume: L10n.string("session.resume")
        case .restart: L10n.string("session.restart")
        }
    }

    var systemImage: String {
        switch self {
        case .pause: "pause.fill"
        case .dontPause: "play.slash"
        case .resume: "play.fill"
        case .restart: "arrow.clockwise"
        }
    }

    var isEnabled: Bool {
        if case let .pause(enabled) = self { return enabled }
        return true
    }

    /// The help of a disabled Pause says why; the others repeat the title.
    var help: String {
        if case .pause(false) = self { return L10n.string("session.pauseNeedsSignals") }
        return title
    }

    @MainActor
    func perform(_ token: String, in model: AppModel) {
        switch self {
        case .pause: model.pause(token)
        case .dontPause: model.cancelPause(token)
        case .resume, .restart: model.resume(token)
        }
    }
}

/// The items of the session, group, Ungrouped and Independent menus in order, with their enabled state.
enum ContextMenuItem: Equatable {
    case rename
    /// Groups in order, then the session's own home bucket (Ungrouped, or Independent for independent sessions).
    case moveToGroup(choices: [SessionBucket], current: SessionBucket)
    case openBeside
    case viewChanges(enabled: Bool)
    case moveToWorktree(WorktreeAvailability)
    case stop(enabled: Bool)
    case close
    case colour(current: GroupColor)
    case customColour
    case moveUp(enabled: Bool)
    case moveDown(enabled: Bool)
    case allSideBySide
    case stopAll(enabled: Bool)
    case pauseAll(enabled: Bool)
    case resumeAll(enabled: Bool)
    case lifecycle(SessionLifecycle)
    case dissolve
    case divider

    @MainActor
    static func session(_ token: String, in model: AppModel) -> [ContextMenuItem] {
        let home: SessionBucket = model.session(token)?.isIndependent == true ? .independent : .ungrouped
        let lifecycle = model.session(token).flatMap(SessionLifecycle.of)
        return [
            .rename,
            .moveToGroup(
                choices: model.workspace.state.groups.map { .group($0.id) } + [home],
                current: model.bucket(of: token)
            ),
            .openBeside,
            .viewChanges(enabled: model.hasChangesView(token)),
            .moveToWorktree(model.worktreeAvailability(of: token)),
            .divider,
        ] + (lifecycle.map { [.lifecycle($0)] } ?? []) + [
            .stop(enabled: model.isLive(token)),
            .close,
        ]
    }

    /// Folder groups can be renamed and recoloured but not dissolved.
    @MainActor
    static func group(_ group: SessionGroup, in model: AppModel) -> [ContextMenuItem] {
        let groups = model.workspace.state.groups
        var items: [ContextMenuItem] = [
            .rename,
            .colour(current: group.color),
            .customColour,
            .moveUp(enabled: groups.first?.id != group.id),
            .moveDown(enabled: groups.last?.id != group.id),
            .divider,
            .allSideBySide,
        ] + bucketActions(.group(group.id), in: model)
        if !group.isFolderGroup {
            items += [.divider, .dissolve]
        }
        return items
    }

    /// The Ungrouped and Independent headers offer only these two items.
    @MainActor
    static func bucket(_ bucket: SessionBucket, in model: AppModel) -> [ContextMenuItem] {
        [.allSideBySide] + bucketActions(bucket, in: model)
    }

    @MainActor
    private static func bucketActions(_ bucket: SessionBucket, in model: AppModel) -> [ContextMenuItem] {
        [
            .pauseAll(enabled: !model.pausableTokens(in: bucket).isEmpty),
            .resumeAll(enabled: !model.pausedTokens(in: bucket).isEmpty),
            .stopAll(enabled: !model.liveTokens(in: bucket).isEmpty),
        ]
    }
}

/// Session menu of sidebar rows, rail buttons, tabs, pane headers and overview cards. In the menu bar it acts on
/// the selected session and leaves out View Changes, which has its own item there.
struct SessionContextMenu: View {
    let model: AppModel
    let token: String
    var inMenuBar = false

    var body: some View {
        ForEach(Array(ContextMenuItem.session(token, in: model).enumerated()), id: \.offset) { _, item in
            switch item {
            case .rename:
                Button(L10n.string("menu.rename")) { model.requestRename(.session(token)) }
            case let .moveToGroup(choices, current):
                Picker(
                    L10n.string("menu.moveToGroup"),
                    selection: Binding(get: { current }, set: { model.moveSession(token, to: $0) })
                ) {
                    ForEach(choices, id: \.self) { choice in
                        Text(model.title(of: choice)).tag(choice)
                    }
                }
                .pickerStyle(.menu)
            case .openBeside:
                Button(L10n.string("menu.openBeside")) { model.openAsColumnBeside(token) }
            case let .viewChanges(enabled):
                if !inMenuBar {
                    Button(L10n.string("menu.viewChanges")) { model.openChanges(token) }
                        .disabled(!enabled)
                }
            case let .moveToWorktree(availability):
                Button {
                    model.openMoveToWorktree(token)
                } label: {
                    Text(L10n.string("menu.moveToWorktree"))
                    if availability == .waiting {
                        Text(L10n.string("worktree.answerFirst"))
                    }
                }
                .disabled(availability != .available)
            case let .lifecycle(action):
                Button(action.title) { action.perform(token, in: model) }
                    .disabled(!action.isEnabled)
            case let .stop(enabled):
                Button(L10n.string("menu.stop")) { model.requestStop(token) }
                    .disabled(!enabled)
            case .close:
                Button {
                    model.requestClose(token)
                } label: {
                    Text(L10n.string("menu.close"))
                    Text(L10n.string("menu.closeHint"))
                }
            case .divider:
                Divider()
            case .colour, .customColour, .moveUp, .moveDown, .allSideBySide, .stopAll, .pauseAll, .resumeAll, .dissolve:
                EmptyView()
            }
        }
    }
}

/// Group header menu in the sidebar.
struct GroupContextMenu: View {
    let model: AppModel
    let group: SessionGroup

    /// The palette, plus a custom current colour at the end so the picker always has it selected.
    static func colourChoices(current: GroupColor) -> [GroupColor] {
        let palette = PaletteColor.allCases.map(GroupColor.palette)
        return palette.contains(current) ? palette : palette + [current]
    }

    var body: some View {
        ForEach(Array(ContextMenuItem.group(group, in: model).enumerated()), id: \.offset) { _, item in
            switch item {
            case .rename:
                Button(L10n.string("menu.rename")) { model.requestRename(.group(group.id)) }
            case let .colour(current):
                Picker(
                    L10n.string("menu.colour"),
                    selection: Binding(get: { current }, set: {
                        model.raiseMainWindow()
                        model.setColor($0, of: group.id)
                    })
                ) {
                    ForEach(Self.colourChoices(current: current), id: \.self) { color in
                        Text(color.name).tag(color)
                    }
                }
                .pickerStyle(.menu)
            case .customColour:
                Button(L10n.string("menu.customColour")) { model.openColorPanel(for: group.id) }
            case let .moveUp(enabled):
                Button(L10n.string("menu.moveUp")) { model.moveGroupUp(group.id) }
                    .disabled(!enabled)
            case let .moveDown(enabled):
                Button(L10n.string("menu.moveDown")) { model.moveGroupDown(group.id) }
                    .disabled(!enabled)
            case .allSideBySide:
                Button(L10n.string("menu.allSideBySide")) { model.showSideBySide(.group(group.id)) }
            case .pauseAll, .resumeAll, .stopAll:
                BucketActionButton(model: model, bucket: .group(group.id), item: item)
            case .dissolve:
                Button(L10n.string("menu.dissolve")) { model.dissolveGroup(group.id) }
            case .divider:
                Divider()
            case .moveToGroup, .openBeside, .viewChanges, .moveToWorktree, .stop, .close, .lifecycle:
                EmptyView()
            }
        }
    }
}

/// Ungrouped and Independent header menu.
struct BucketContextMenu: View {
    let model: AppModel
    let bucket: SessionBucket

    var body: some View {
        ForEach(Array(ContextMenuItem.bucket(bucket, in: model).enumerated()), id: \.offset) { _, item in
            switch item {
            case .allSideBySide:
                Button(L10n.string("menu.allSideBySide")) { model.showSideBySide(bucket) }
            case .pauseAll, .resumeAll, .stopAll:
                BucketActionButton(model: model, bucket: bucket, item: item)
            default:
                EmptyView()
            }
        }
    }
}

/// Pause All, Resume All and Stop All of a group, Ungrouped or Independent menu.
private struct BucketActionButton: View {
    let model: AppModel
    let bucket: SessionBucket
    let item: ContextMenuItem

    var body: some View {
        switch item {
        case let .pauseAll(enabled):
            Button(L10n.string("menu.pauseAll")) { model.pauseAll(bucket) }
                .disabled(!enabled)
        case let .resumeAll(enabled):
            Button(L10n.string("menu.resumeAll")) { model.resumeAll(bucket) }
                .disabled(!enabled)
        case let .stopAll(enabled):
            Button(L10n.string("menu.stopAll")) { model.requestStopAll(model.liveTokens(in: bucket)) }
                .disabled(!enabled)
        default:
            EmptyView()
        }
    }
}

extension PaletteColor {
    var name: String {
        switch self {
        case .blue: L10n.string("colour.blue")
        case .amber: L10n.string("colour.amber")
        case .green: L10n.string("colour.green")
        case .red: L10n.string("colour.red")
        case .violet: L10n.string("colour.violet")
        case .grey: L10n.string("colour.grey")
        }
    }
}

extension GroupColor {
    var name: String {
        switch self {
        case let .palette(entry): entry.name
        case .custom: L10n.string("colour.custom")
        }
    }
}

extension KeyEquivalent {
    static let f2 = KeyEquivalent(Character(UnicodeScalar(UInt16(NSF2FunctionKey))!))
}
