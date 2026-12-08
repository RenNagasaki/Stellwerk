import StellwerkCore
import SwiftUI

/// What the overview shows: all sessions for the totals and the sections of the chosen grouping, with
/// "only waiting" keeping just waiting sessions and the sections that still have one.
struct OverviewContent {
    let summaries: [SessionSummary]
    let sections: [SidebarSection]

    @MainActor
    init(model: AppModel) {
        let state = model.workspace.state
        let summaries = model.summaries
        let onlyWaiting = model.overviewOnlyWaiting
        let shown = onlyWaiting ? summaries.filter { StatusCategory($0.status) == .waiting } : summaries
        self.summaries = summaries
        sections = SidebarSections.make(
            summaries: shown, groups: state.groups, membership: model.membership, sort: state.overviewGrouping
        ).filter { !onlyWaiting || !$0.sessions.isEmpty }
    }
}

/// Overview: totals, one column per section of the chosen grouping, cards that open their session in Tabs.
struct OverviewView: View {
    let model: AppModel

    var body: some View {
        let state = model.workspace.state
        let content = OverviewContent(model: model)
        let summaries = content.summaries
        let sections = content.sections
        VStack(spacing: 0) {
            MainBar(model: model, title: L10n.string("overview.title"), subtitle: totals(summaries))
            controls
            if summaries.isEmpty {
                PlaceholderView(text: L10n.string("overview.empty"))
            } else if sections.isEmpty {
                PlaceholderView(text: L10n.string("overview.noneWaiting"))
            } else {
                ScrollView {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 260), spacing: 16, alignment: .top)],
                            alignment: .leading,
                            spacing: 16
                        ) {
                            ForEach(sections) { section in
                                OverviewColumn(
                                    model: model,
                                    section: section,
                                    groupedByGroup: state.overviewGrouping == .groups,
                                    now: context.date
                                )
                            }
                        }
                        .padding(20)
                    }
                }
            }
        }
    }

    /// "13 open · 5 running · 3 waiting · ...", each count in its status colour.
    private func totals(_ summaries: [SessionSummary]) -> Text {
        let counts = StatusCounts(summaries: summaries)
        var text = Text(L10n.plural("sidebar.openCount", summaries.count))
        for item in counts.nonEmpty {
            text = text + Text(" \u{00B7} ")
                + Text(StatusPresentation.count(item.count, of: item.category))
                .foregroundStyle(StatusPresentation.color(item.category))
        }
        return text
    }

    private var controls: some View {
        @Bindable var model = model
        return HStack(spacing: 12) {
            SegmentedControl(
                options: SortMode.allCases,
                selection: model.workspace.state.overviewGrouping,
                label: Self.groupingLabel,
                onSelect: model.setOverviewGrouping,
                accessibilityLabel: L10n.string("overview.groupBy")
            )
            .frame(width: 260)
            Toggle(L10n.string("overview.onlyWaiting"), isOn: $model.overviewOnlyWaiting)
                .toggleStyle(.checkbox)
                .font(.system(size: 13))
            Spacer(minLength: 12)
            Button {
                model.addGroup()
            } label: {
                Label(L10n.string("sidebar.newGroup"), systemImage: "folder.badge.plus")
            }
            .buttonStyle(DesignButtonStyle())
            PlusMenuButton(model: model) {
                Label(L10n.string("overview.newSession"), systemImage: "plus")
            }
            .buttonStyle(DesignButtonStyle.primary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.border).frame(height: 1)
        }
    }

    static func groupingLabel(_ mode: SortMode) -> String {
        switch mode {
        case .groups: L10n.string("overview.byGroup")
        case .projects: L10n.string("overview.byProject")
        case .status: L10n.string("overview.byStatus")
        }
    }
}

/// One section as a column. Grouped by Group, group, Ungrouped and Independent columns stop their sessions and
/// take drops.
private struct OverviewColumn: View {
    let model: AppModel
    let section: SidebarSection
    let groupedByGroup: Bool
    let now: Date
    @State private var dropTargeted = false

    var body: some View {
        let labels = model.projectLabels
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SectionMarker(key: section.key, state: model.workspace.state)
                VStack(alignment: .leading, spacing: 2) {
                    Text(section.key.title(in: model.workspace.state))
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                stopButton
            }
            .frame(minHeight: 40)
            ForEach(section.sessions) { summary in
                OverviewCard(
                    model: model,
                    summary: summary,
                    projectLabel: model.projectLabel(of: summary, labels: labels),
                    now: now
                )
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.sidebar))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
        .modifier(BucketDrop(model: model, bucket: groupedByGroup ? section.key.bucket : nil, isTargeted: $dropTargeted))
        .dropHighlight(dropTargeted, cornerRadius: 12)
    }

    /// "5 sessions · 3 projects"; independent sessions have no project.
    private var subtitle: String {
        let sessions = L10n.plural("overview.sessionCount", section.sessions.count)
        if section.key == .independent { return sessions }
        let projects = Set(section.sessions.map(\.projectPath)).count
        return sessions + " \u{00B7} " + L10n.plural("overview.projectCount", projects)
    }

    @ViewBuilder private var stopButton: some View {
        // Grouped by project the Independent column also holds grouped independent sessions: no bucket there.
        switch groupedByGroup ? section.key.bucket : nil {
        case let .group(id)?:
            stop(.group(id), title: L10n.string("groupPanel.stopGroup"))
        case let bucket?:
            stop(bucket, title: L10n.string("groupPanel.stopAll"))
        case nil:
            EmptyView()
        }
    }

    private func stop(_ bucket: SessionBucket, title: String) -> some View {
        let live = model.liveTokens(in: bucket)
        return Button(title) { model.requestStopAll(live) }
            .buttonStyle(DesignButtonStyle.destructive)
            .disabled(live.isEmpty)
    }
}

/// A refused drop (a project session on Independent) leaves the session where it is.
private struct BucketDrop: ViewModifier {
    let model: AppModel
    let bucket: SessionBucket?
    @Binding var isTargeted: Bool

    func body(content: Content) -> some View {
        if let bucket {
            content.sessionDropTarget(isTargeted: $isTargeted) { token, _ in
                model.moveSession(token, to: bucket)
            }
        } else {
            content
        }
    }
}

private struct OverviewCard: View {
    let model: AppModel
    let summary: SessionSummary
    let projectLabel: String
    let now: Date

    var body: some View {
        let category = StatusCategory(summary.status)
        let selected = model.selectedToken == summary.token
        Button {
            model.open(summary.token)
        } label: {
            card(category: category, selected: selected)
        }
        .buttonStyle(.plain)
        .contextMenu { SessionContextMenu(model: model, token: summary.token) }
        .sessionDraggable(summary.token, name: summary.name)
        .help(summary.lastActivity.map(StatusPresentation.activityText) ?? summary.name)
        .accessibilityLabel(AccessibilityText.sessionRow(
            summary,
            projectLabel: projectLabel,
            tokens: model.visibleUsage(of: summary).tokens,
            hasConflict: false
        ))
        .accessibilityValue(summary.lastActivity.map(StatusPresentation.activityText) ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func card(category: StatusCategory, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(summary.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(model.visibleUsage(of: summary).tokens.map { MetricsFormat.tokens($0, locale: .current) } ?? "")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.secondaryText)
            }
            HStack(spacing: 8) {
                Text(projectLabel)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(L10n.format(
                    "overview.statusFor",
                    StatusPresentation.shortLabel(summary),
                    StatusPresentation.duration(from: summary.statusSince, to: now)
                ))
                .fontWeight(.semibold)
                .foregroundStyle(StatusPresentation.color(category))
                .lineLimit(1)
            }
            .font(.system(size: 11, design: .monospaced))
            .padding(.top, 4)
            if let activity = summary.lastActivity {
                Text(StatusPresentation.activityText(activity))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.labelText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.background))
                    .padding(.top, 8)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? Theme.accent : Theme.border, lineWidth: 1))
        .contentShape(Rectangle())
    }
}
