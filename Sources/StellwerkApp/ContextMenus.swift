import AppKit
import StellwerkCore
import SwiftUI

/// The items of the session, group and Ungrouped menus in order, with their enabled state.
enum ContextMenuItem: Equatable {
    case rename
    /// Groups in order, then Ungrouped (nil); `current` is the session's group.
    case moveToGroup(choices: [GroupID?], current: GroupID?)
    case openBeside
    case stop(enabled: Bool)
    case close
    case colour(current: GroupColor)
    case moveUp(enabled: Bool)
    case moveDown(enabled: Bool)
    case allSideBySide
    case stopAll(enabled: Bool)
    case dissolve
    case divider

    @MainActor
    static func session(_ token: String, in model: AppModel) -> [ContextMenuItem] {
        [
            .rename,
            .moveToGroup(choices: model.workspace.state.groups.map(\.id) + [nil], current: model.groupID(of: token)),
            .openBeside,
            .divider,
            .stop(enabled: model.isLive(token)),
            .close,
        ]
    }

    @MainActor
    static func group(_ group: SessionGroup, in model: AppModel) -> [ContextMenuItem] {
        let groups = model.workspace.state.groups
        return [
            .rename,
            .colour(current: group.color),
            .moveUp(enabled: groups.first?.id != group.id),
            .moveDown(enabled: groups.last?.id != group.id),
            .divider,
            .allSideBySide,
            .stopAll(enabled: !model.liveTokens(inGroup: group.id).isEmpty),
            .divider,
            .dissolve,
        ]
    }

    /// The Ungrouped header offers only these two items.
    @MainActor
    static func ungrouped(in model: AppModel) -> [ContextMenuItem] {
        [.allSideBySide, .stopAll(enabled: !model.liveTokens(inGroup: nil).isEmpty)]
    }
}

/// Session menu of sidebar rows, rail buttons, tabs, pane headers and overview cards.
struct SessionContextMenu: View {
    let model: AppModel
    let token: String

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
                        Text(groupName(choice)).tag(choice)
                    }
                }
                .pickerStyle(.menu)
            case .openBeside:
                Button(L10n.string("menu.openBeside")) { model.openAsColumnBeside(token) }
            case let .stop(enabled):
                Button(L10n.string("menu.stop")) { model.requestStop(token) }
                    .disabled(!enabled)
            case .close:
                Button(L10n.string("menu.close")) { model.requestClose(token) }
            case .divider:
                Divider()
            case .colour, .moveUp, .moveDown, .allSideBySide, .stopAll, .dissolve:
                EmptyView()
            }
        }
    }

    private func groupName(_ id: GroupID?) -> String {
        model.workspace.state.group(id)?.name ?? L10n.string("section.ungrouped")
    }
}

/// Group header menu in the sidebar.
struct GroupContextMenu: View {
    let model: AppModel
    let group: SessionGroup

    var body: some View {
        ForEach(Array(ContextMenuItem.group(group, in: model).enumerated()), id: \.offset) { _, item in
            switch item {
            case .rename:
                Button(L10n.string("menu.rename")) { model.requestRename(.group(group.id)) }
            case let .colour(current):
                Picker(
                    L10n.string("menu.colour"),
                    selection: Binding(get: { current }, set: { model.setColor($0, of: group.id) })
                ) {
                    ForEach(GroupColor.allCases, id: \.self) { color in
                        Text(color.name).tag(color)
                    }
                }
                .pickerStyle(.menu)
            case let .moveUp(enabled):
                Button(L10n.string("menu.moveUp")) { model.moveGroupUp(group.id) }
                    .disabled(!enabled)
            case let .moveDown(enabled):
                Button(L10n.string("menu.moveDown")) { model.moveGroupDown(group.id) }
                    .disabled(!enabled)
            case .allSideBySide:
                Button(L10n.string("menu.allSideBySide")) { model.showSideBySide(group: group.id) }
            case let .stopAll(enabled):
                Button(L10n.string("menu.stopAll")) { model.requestStopAll(model.liveTokens(inGroup: group.id)) }
                    .disabled(!enabled)
            case .dissolve:
                Button(L10n.string("menu.dissolve")) { model.dissolveGroup(group.id) }
            case .divider:
                Divider()
            case .moveToGroup, .openBeside, .stop, .close:
                EmptyView()
            }
        }
    }
}

struct UngroupedContextMenu: View {
    let model: AppModel

    var body: some View {
        ForEach(Array(ContextMenuItem.ungrouped(in: model).enumerated()), id: \.offset) { _, item in
            switch item {
            case .allSideBySide:
                Button(L10n.string("menu.allSideBySide")) { model.showSideBySide(group: nil) }
            case let .stopAll(enabled):
                Button(L10n.string("menu.stopAll")) { model.requestStopAll(model.liveTokens(inGroup: nil)) }
                    .disabled(!enabled)
            default:
                EmptyView()
            }
        }
    }
}

extension GroupColor {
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

extension KeyEquivalent {
    static let f2 = KeyEquivalent(Character(UnicodeScalar(UInt16(NSF2FunctionKey))!))
}
