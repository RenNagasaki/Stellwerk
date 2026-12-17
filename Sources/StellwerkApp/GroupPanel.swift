import StellwerkCore
import SwiftUI

/// The selected session's bucket (group, Ungrouped or Independent) as the right panel and its rail see it.
struct GroupContext {
    let bucket: SessionBucket
    let title: String
    let counts: StatusCounts
    let liveTokens: [String]
    let canPauseAll: Bool
    let canResumeAll: Bool

    @MainActor
    init?(model: AppModel) {
        guard let selected = model.selectedToken else { return nil }
        let bucket = model.bucket(of: selected)
        let sessions = model.sessions(in: bucket)
        self.bucket = bucket
        if case let .group(id) = bucket, let group = model.workspace.state.group(id) {
            title = L10n.format("groupPanel.group", group.name)
        } else {
            title = model.title(of: bucket)
        }
        counts = StatusCounts(sessions.map(\.status))
        liveTokens = sessions.filter(\.processRunning).map(\.token)
        canPauseAll = !model.pausableTokens(in: bucket).isEmpty
        canResumeAll = !model.pausedTokens(in: bucket).isEmpty
    }

    var isGroup: Bool {
        if case .group = bucket { return true }
        return false
    }
}

/// Right panel: "Waiting for you" across all buckets, then status counts of the selected session's group, All
/// side by side, Pause all, Resume all, Stop group (Stop all for Ungrouped and Independent). With no session
/// selected only the waiting list shows.
struct GroupPanel: View {
    static let width: CGFloat = 260

    let model: AppModel

    var body: some View {
        let context = GroupContext(model: model)
        let rows = model.waitingRows
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                PanelTitle(text: L10n.plural("waiting.header", rows.count))
                Button(action: model.toggleRightSidebar) {
                    Image(systemName: "sidebar.right")
                }
                .buttonStyle(IconButtonStyle())
                .help(L10n.string("groupPanel.collapse"))
                .accessibilityLabel(L10n.string("groupPanel.collapse"))
            }
            WaitingListView(model: model, rows: rows)
            if let context {
                Rectangle().fill(Theme.border).frame(height: 1)
                PanelTitle(text: context.title)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(context.counts.nonEmpty, id: \.category) { item in
                        HStack(spacing: 8) {
                            StatusDot(category: item.category)
                            Text(StatusPresentation.count(item.count, of: item.category))
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(Theme.labelText)
                        }
                    }
                }
                Button {
                    model.showSideBySide(context.bucket)
                } label: {
                    Text(L10n.string("groupPanel.allSideBySide")).frame(maxWidth: .infinity)
                }
                .buttonStyle(DesignButtonStyle())
                Button {
                    model.pauseAll(context.bucket)
                } label: {
                    Text(L10n.string("menu.pauseAll")).frame(maxWidth: .infinity)
                }
                .buttonStyle(DesignButtonStyle())
                .disabled(!context.canPauseAll)
                Button {
                    model.resumeAll(context.bucket)
                } label: {
                    Text(L10n.string("menu.resumeAll")).frame(maxWidth: .infinity)
                }
                .buttonStyle(DesignButtonStyle())
                .disabled(!context.canResumeAll)
                Button {
                    model.requestStopAll(context.liveTokens)
                } label: {
                    Text(context.isGroup ? L10n.string("groupPanel.stopGroup") : L10n.string("groupPanel.stopAll"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(DesignButtonStyle.destructive)
                .disabled(context.liveTokens.isEmpty)
            }
            Spacer()
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 12)
        .frame(width: Self.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.sidebar)
    }
}

private struct PanelTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .tracking(0.5)
            .textCase(.uppercase)
            .foregroundStyle(Theme.labelText)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The waiting sessions, longest wait first. Open only shows the session; answering stays in the terminal.
private struct WaitingListView: View {
    let model: AppModel
    let rows: [WaitingRow]

    var body: some View {
        if rows.isEmpty {
            Text(L10n.string("waiting.none"))
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
        } else {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(rows) { row in
                        WaitingRowView(model: model, row: row, now: context.date)
                    }
                }
            }
        }
    }
}

private struct WaitingRowView: View {
    let model: AppModel
    let row: WaitingRow
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                StatusDot(category: .waiting)
                Text(row.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
            }
            Text(row.reason)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.labelText)
                .lineLimit(2)
            HStack(spacing: 8) {
                Text(L10n.format("waiting.since", StatusPresentation.duration(from: row.waitingSince, to: now)))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.waiting)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if row.isShown {
                    Text(L10n.string("waiting.shown"))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                } else {
                    Button(L10n.string("waiting.open")) {
                        model.reveal(row.token)
                    }
                    .buttonStyle(DesignButtonStyle())
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 1))
    }
}
