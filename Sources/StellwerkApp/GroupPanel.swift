import StellwerkCore
import SwiftUI

/// The selected session's group (or Ungrouped) as the right panel and its rail see it.
struct GroupContext {
    let groupID: GroupID?
    let title: String
    let counts: StatusCounts
    let liveTokens: [String]

    @MainActor
    init?(model: AppModel) {
        guard let selected = model.selectedToken else { return nil }
        let groupID = model.groupID(of: selected)
        let sessions = model.sessions(inGroup: groupID)
        self.groupID = groupID
        if let group = model.workspace.state.group(groupID) {
            title = L10n.format("groupPanel.group", group.name)
        } else {
            title = L10n.string("section.ungrouped")
        }
        counts = StatusCounts(sessions.map(\.status))
        liveTokens = sessions.filter(\.processRunning).map(\.token)
    }
}

/// Right panel: status counts of the selected session's group, All side by side, Stop group (Stop all for
/// Ungrouped). With no session selected only the collapse button shows.
struct GroupPanel: View {
    static let width: CGFloat = 260

    let model: AppModel

    var body: some View {
        let context = GroupContext(model: model)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(context?.title ?? "")
                    .font(.system(size: 12, weight: .semibold))
                    .tracking(0.5)
                    .textCase(.uppercase)
                    .foregroundStyle(Theme.labelText)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: model.toggleRightSidebar) {
                    Image(systemName: "sidebar.right")
                }
                .buttonStyle(IconButtonStyle())
                .help(L10n.string("groupPanel.collapse"))
                .accessibilityLabel(L10n.string("groupPanel.collapse"))
            }
            if let context {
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
                    model.showSideBySide(group: context.groupID)
                } label: {
                    Text(L10n.string("groupPanel.allSideBySide")).frame(maxWidth: .infinity)
                }
                .buttonStyle(DesignButtonStyle())
                Button {
                    model.requestStopAll(context.liveTokens)
                } label: {
                    Text(context.groupID == nil ? L10n.string("groupPanel.stopAll") : L10n.string("groupPanel.stopGroup"))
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
