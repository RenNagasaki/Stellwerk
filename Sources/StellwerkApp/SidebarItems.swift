import StellwerkCore
import SwiftUI

/// Keyboard focus inside the sidebar. F2 renames the focused row or group; Opt+Up/Down moves a focused group.
/// A focused terminal gets these keys itself, so they work only here.
enum SidebarFocus: Hashable {
    case session(String)
    case group(GroupID)
}

/// Section title with status counts. Group, Ungrouped and Independent headers take dropped sessions and have a
/// menu; group headers also take the keyboard focus.
struct SectionHeader: View {
    let model: AppModel
    let section: SidebarSection
    var focus: FocusState<SidebarFocus?>.Binding
    @State private var dropTargeted = false

    var body: some View {
        switch section.key {
        case let .group(id):
            if let group = model.workspace.state.group(id) {
                focusableHeader(group)
            }
        case .ungrouped:
            bucketHeader(.ungrouped)
        case .independent:
            // In Projects sort this section also holds grouped independent sessions, so it is no bucket there.
            if model.workspace.state.sortMode == .groups {
                bucketHeader(.independent)
            } else {
                header
            }
        case .project, .status:
            header
        }
    }

    /// A dropped project session refused by Independent stays where it is.
    private func bucketHeader(_ bucket: SessionBucket) -> some View {
        header
            .contextMenu { BucketContextMenu(model: model, bucket: bucket) }
            .sessionDropTarget(isTargeted: $dropTargeted) { token, _ in
                model.moveSession(token, to: bucket)
            }
            .dropHighlight(dropTargeted)
    }

    private func focusableHeader(_ group: SessionGroup) -> some View {
        let focused = focus.wrappedValue == .group(group.id)
        return header
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: 8).stroke(Theme.focusRing, lineWidth: 1)
                }
            }
            .focusable()
            .focused(focus, equals: .group(group.id))
            .focusEffectDisabled()
            .onTapGesture { focus.wrappedValue = .group(group.id) }
            .onKeyPress(keys: [.f2]) { _ in
                model.requestRename(.group(group.id))
                return .handled
            }
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                guard Self.isOptionOnly(press.modifiers) else { return .ignored }
                if press.key == .upArrow {
                    model.moveGroupUp(group.id)
                } else {
                    model.moveGroupDown(group.id)
                }
                return .handled
            }
            .contextMenu { GroupContextMenu(model: model, group: group) }
            .sessionDropTarget(isTargeted: $dropTargeted) { token, _ in
                model.moveSession(token, to: .group(group.id))
            }
            .dropHighlight(dropTargeted)
    }

    /// Arrow keys carry the numeric pad and function flags on the Mac; only the user's modifiers count.
    private static func isOptionOnly(_ modifiers: EventModifiers) -> Bool {
        modifiers.intersection([.option, .command, .control, .shift]) == .option
    }

    private var header: some View {
        HStack(spacing: 8) {
            SectionMarker(key: section.key, state: model.workspace.state)
            Text(section.key.title(in: model.workspace.state))
                .font(.system(size: 12, weight: .semibold))
                .tracking(0.5)
                .textCase(.uppercase)
                .foregroundStyle(Theme.labelText)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(attention, id: \.category) { item in
                Text(StatusPresentation.count(item.count, of: item.category))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(StatusPresentation.color(item.category))
                    .lineLimit(1)
            }
            Text(String(section.sessions.count))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 36)
        .contentShape(Rectangle())
        .help(section.counts.nonEmpty.map { StatusPresentation.count($0.count, of: $0.category) }.joined(separator: ", "))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(section.key.title(in: model.workspace.state))
        .accessibilityValue(AccessibilityText.section(sessions: section.sessions.count, counts: section.counts))
        .accessibilityAddTraits(.isHeader)
    }

    /// The counts that need attention; the rest is in the tooltip.
    private var attention: [(category: StatusCategory, count: Int)] {
        section.counts.nonEmpty.filter { [.waiting, .error, .limit].contains($0.category) }
    }

}

extension SectionKey {
    /// Title of a sidebar section or overview column.
    @MainActor
    func title(in state: WorkspaceState) -> String {
        switch self {
        case let .group(id): state.group(id)?.name ?? ""
        case .ungrouped: L10n.string("section.ungrouped")
        case .independent: L10n.string("section.independent")
        case let .project(_, label): label
        case let .status(category): StatusPresentation.shortLabel(category)
        }
    }

    /// The bucket a group, Ungrouped or Independent section stands for; nil for project and status sections.
    var bucket: SessionBucket? {
        switch self {
        case let .group(id): .group(id)
        case .ungrouped: .ungrouped
        case .independent: .independent
        case .project, .status: nil
        }
    }
}

/// Group colour, Ungrouped ring, folder or status dot in front of a section title.
/// Hidden from VoiceOver: the section title next to it names the group, bucket, project or status.
struct SectionMarker: View {
    let key: SectionKey
    let state: WorkspaceState

    var body: some View {
        marker.accessibilityHidden(true)
    }

    @ViewBuilder private var marker: some View {
        switch key {
        case let .group(id):
            Circle()
                .fill(state.group(id)?.color.color ?? Theme.secondaryText)
                .frame(width: 8, height: 8)
        case .ungrouped, .independent:
            Circle().strokeBorder(Theme.secondaryText, lineWidth: 1).frame(width: 8, height: 8)
        case .project:
            Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(Theme.secondaryText)
        case let .status(category):
            StatusDot(category: category)
        }
    }
}

/// A session in the sidebar. A click selects it and keeps the keyboard focus in the sidebar, so F2 renames it;
/// a double click also brings its terminal on screen (`AppModel.reveal`).
struct SessionRow: View {
    let model: AppModel
    let summary: SessionSummary
    let projectLabel: String
    let selected: Bool
    var focus: FocusState<SidebarFocus?>.Binding

    var body: some View {
        let category = StatusCategory(summary.status)
        let color = StatusPresentation.color(category)
        HStack(spacing: 10) {
            StatusDot(category: category)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(summary.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if model.showsConflictMark(summary.token) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.waiting)
                            .help(L10n.string("conflict.mark"))
                    }
                }
                Text(projectLabel)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 1) {
                Text(StatusPresentation.shortLabel(summary))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(color)
                    .lineLimit(1)
                Text(model.visibleUsage(of: summary).tokens.map { MetricsFormat.tokens($0, locale: .current) } ?? " ")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(.leading, 22)
        .padding(.trailing, 12)
        .padding(.vertical, 4)
        .frame(minHeight: 44)
        .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Theme.selectedRow : Color.clear))
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 8).stroke(Theme.accent, lineWidth: 1)
            } else if focus.wrappedValue == .session(summary.token) {
                RoundedRectangle(cornerRadius: 8).stroke(Theme.focusRing, lineWidth: 1)
            }
        }
        .contentShape(Rectangle())
        .focusable()
        .focused(focus, equals: .session(summary.token))
        .focusEffectDisabled()
        .onTapGesture(perform: activate)
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.reveal(summary.token) })
        .onKeyPress(keys: [.return, .space]) { _ in
            activate()
            return .handled
        }
        .onKeyPress(keys: [.f2]) { _ in
            model.requestRename(.session(summary.token))
            return .handled
        }
        .contextMenu { SessionContextMenu(model: model, token: summary.token) }
        .sessionDraggable(summary.token, name: summary.name)
        .help(tooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AccessibilityText.sessionRow(
            summary,
            projectLabel: projectLabel,
            tokens: model.visibleUsage(of: summary).tokens,
            hasConflict: model.showsConflictMark(summary.token)
        ))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { activate() }
    }

    private func activate() {
        model.sidebarHoldsFocus = true
        focus.wrappedValue = .session(summary.token)
        model.select(summary.token)
    }

    private var tooltip: String {
        let status = StatusPresentation(summary: summary, now: model.now, timeZone: model.zone)
        var lines = [summary.name, status.label]
        if let activity = summary.lastActivity {
            lines.append(StatusPresentation.activityText(activity))
        }
        return lines.joined(separator: "\n")
    }
}
