import StellwerkCore
import SwiftUI

/// Tabs arrangement: session header, tab bar with the sessions of the selected session's group, terminal.
struct TabsView: View {
    let model: AppModel
    let session: SessionController

    var body: some View {
        VStack(spacing: 0) {
            TimelineView(.everyMinute) { context in
                SessionHeader(model: model, session: session, now: context.date)
            }
            if let hint = session.signalsHint {
                NoticeBar(text: hint.text)
            }
            TimelineView(.everyMinute) { context in
                LimitNoticeBar(model: model, token: session.token, now: context.date)
            }
            SessionNoticeBars(model: model, token: session.token)
            TabBar(model: model, bucket: model.bucket(of: session.token), selected: session.token)
            if case let .dormant(placeholder) = TerminalArea.of(session, in: model) {
                DormantPlaceholderView(model: model, token: session.token, placeholder: placeholder)
            } else if let terminalView = session.terminalView {
                let summary = model.summary(of: session)
                let background = model.terminalBackground(for: session.token)
                TerminalHost(
                    terminalView: terminalView,
                    background: background,
                    mayTakeFocus: !model.sidebarHoldsFocus,
                    focusRequest: model.terminalFocusRequest,
                    label: AccessibilityText.terminal(name: summary.name),
                    value: StatusPresentation(summary: summary, now: model.now, timeZone: model.zone).label,
                    isLive: { model.isLive(session.token) },
                    onActivate: { model.terminalActivated(session.token) }
                )
                    .id("\(session.token)-\(session.launchGeneration)")
                    .padding(.leading, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(hex: background))
            } else {
                Spacer()
            }
        }
    }
}

private struct SessionHeader: View {
    let model: AppModel
    let session: SessionController
    let now: Date

    var body: some View {
        let summary = model.summary(of: session)
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text(summary.name)
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                    if session.showsStatusBadge {
                        StatusBadge(presentation: StatusPresentation(summary: summary, now: now, timeZone: model.zone))
                            .layoutPriority(1)
                    }
                    if let activity = summary.lastActivity {
                        Text(StatusPresentation.activityText(activity))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(StatusPresentation.activityText(activity))
                    }
                }
                HStack(spacing: 0) {
                    Text(placeLine(summary))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let usage = usageLine(summary) {
                        Text(usage)
                            .lineLimit(1)
                            .fixedSize()
                            .optionalHelp(model.usageHelp(of: summary))
                    }
                }
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.secondaryText)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(placeLine(summary) + (usageLine(summary) ?? ""))
                .optionalAccessibilityHint(model.usageHelp(of: summary))
                if let problem = session.launchProblem {
                    Text(problem.text)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.error)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ChangesButton(model: model, token: session.token)
            DesignButton(model: model, token: session.token)

            if let action = SessionLifecycle.of(session) {
                Button {
                    action.perform(session.token, in: model)
                } label: {
                    Label(action.title, systemImage: action.systemImage)
                }
                .buttonStyle(DesignButtonStyle())
                .disabled(!action.isEnabled)
                .help(action.help)
            }

            Button {
                model.requestStop(session.token)
            } label: {
                Label(L10n.string("header.stop"), systemImage: "stop.fill")
            }
            .buttonStyle(DesignButtonStyle.destructive)
            .disabled(!session.processRunning)

            ArrangementPicker(model: model)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.border).frame(height: 1)
        }
    }

    /// "Group / project · since 42 min"
    private func placeLine(_ summary: SessionSummary) -> String {
        let group = model.title(of: model.bucket(of: summary.token))
        let project = model.projectLabel(of: summary, labels: model.projectLabels)
        return "\(group) / \(project) \u{00B7} "
            + L10n.format("header.since", StatusPresentation.duration(from: session.startedAt, to: now))
    }

    /// " · 184k tokens · ≈ $2.41"; nil when neither is shown.
    private func usageLine(_ summary: SessionSummary) -> String? {
        let usage = model.visibleUsage(of: summary)
        var parts: [String] = []
        if let tokens = usage.tokens {
            parts.append(L10n.plural("header.tokens", tokens, MetricsFormat.tokens(tokens, locale: .current)))
        }
        if let cost = usage.cost {
            parts.append(MetricsFormat.cost(cost, locale: .current))
        }
        return parts.isEmpty ? nil : parts.map { " \u{00B7} " + $0 }.joined()
    }
}

private struct TabBar: View {
    let model: AppModel
    let bucket: SessionBucket
    let selected: String
    @State private var endTargeted = false
    /// Lets the drop area behind the last tab fill the rest of the bar.
    @State private var barWidth: CGFloat = 0

    var body: some View {
        let selectedBackground = Color(hex: model.terminalBackground(for: selected))
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(model.sessions(in: bucket), id: \.token) { session in
                    TabItem(
                        model: model,
                        session: session,
                        isSelected: session.token == selected,
                        selectedBackground: selectedBackground
                    )
                }
                Color.clear
                    .frame(minWidth: 40, maxWidth: .infinity, minHeight: 40)
                    .contentShape(Rectangle())
                    .sessionDropTarget(isTargeted: $endTargeted) { token, _ in
                        model.dropTabAtEnd(token, of: bucket)
                    }
                    .dropHighlight(endTargeted, cornerRadius: 0)
                    .accessibilityHidden(true)
            }
            .frame(minWidth: barWidth, alignment: .leading)
        }
        // A horizontal ScrollView also grows vertically and would split the height with the terminal.
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
        .scrollIndicators(.never)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.sidebar)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.border).frame(height: 1)
        }
        .accessibilityLabel(L10n.string("tabs.label"))
    }
}

/// A tab is a drag source and a drop target: a session dropped on it takes its place in the bar.
private struct TabItem: View {
    let model: AppModel
    let session: SessionController
    let isSelected: Bool
    let selectedBackground: Color
    @State private var dropTargeted = false

    var body: some View {
        let name = model.displayName(of: session)
        Button {
            model.select(session.token)
        } label: {
            HStack(spacing: 8) {
                StatusDot(category: StatusCategory(session.status))
                Text(name)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? Theme.text : Theme.secondaryText)
                    .lineLimit(1)
                    .frame(maxWidth: 220)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 40)
            .background(isSelected ? selectedBackground : Color.clear)
            .overlay(alignment: .bottom) {
                Rectangle().fill(isSelected ? Theme.accent : Color.clear).frame(height: 2)
            }
            .waitingPulseFrame(model.pulse, token: session.token, selected: isSelected)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { SessionContextMenu(model: model, token: session.token) }
        .sessionDraggable(session.token, name: name)
        .sessionDropTarget(isTargeted: $dropTargeted) { token, _ in
            guard token != session.token else { return false }
            return model.dropTab(token, onto: session.token)
        }
        .dropHighlight(dropTargeted, cornerRadius: 0)
        .accessibilityLabel(name)
        .accessibilityValue(StatusPresentation.shortLabel(model.summary(of: session)))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: L10n.string("tabs.moveLeft")) { model.moveTab(session.token, by: -1) }
        .accessibilityAction(named: L10n.string("tabs.moveRight")) { model.moveTab(session.token, by: 1) }
    }
}

struct ArrangementPicker: View {
    let model: AppModel

    var body: some View {
        SegmentedControl(
            options: Arrangement.allCases,
            selection: model.workspace.state.arrangement,
            label: Self.label,
            onSelect: model.setArrangement,
            accessibilityLabel: L10n.string("arrangement.label")
        )
        .frame(width: 320)
    }

    static func label(_ arrangement: Arrangement) -> String {
        switch arrangement {
        case .tabs: L10n.string("arrangement.tabs")
        case .sideBySide: L10n.string("arrangement.sideBySide")
        case .overview: L10n.string("arrangement.overview")
        }
    }
}

private extension SessionController.SignalsHint {
    var text: String {
        switch self {
        case .blockedBySettings: L10n.string("header.noSignals")
        case let .bridgeUnavailable(detail): L10n.format("header.bridgeUnavailable", detail)
        }
    }
}

extension SessionController.LaunchProblem {
    var text: String {
        switch self {
        case .claudeNotFound: L10n.string("header.claudeNotFound")
        case let .settingsNotWritten(detail): L10n.format("header.settingsFailed", detail)
        }
    }
}
