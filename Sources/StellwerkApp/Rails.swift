import StellwerkCore
import SwiftUI

/// The collapsed left sidebar: expand, New session, one status button per session in sidebar order, limits.
struct SessionRail: View {
    static let width: CGFloat = 56

    let model: AppModel

    var body: some View {
        VStack(spacing: 4) {
            Button(action: model.toggleLeftSidebar) {
                Image(systemName: "sidebar.left")
            }
            .buttonStyle(IconButtonStyle())
            .help(L10n.string("sidebar.expand"))
            .accessibilityLabel(L10n.string("sidebar.expand"))

            Button(action: model.chooseFolder) {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.background)
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.accent))
            }
            .buttonStyle(.plain)
            .disabled(!model.canStartNewSession)
            .help(L10n.string("menu.newSession"))
            .accessibilityLabel(L10n.string("menu.newSession"))

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(model.sections.filter { !$0.sessions.isEmpty }) { section in
                        RailSeparator()
                        ForEach(section.sessions) { summary in
                            RailSessionButton(
                                model: model,
                                summary: summary,
                                selected: summary.token == model.selectedToken
                            )
                        }
                    }
                }
            }
            .scrollIndicators(.never)

            if let limits = model.accountLimits {
                CompactLimitIndicator(snapshot: limits)
            }
        }
        .padding(.vertical, 12)
        .frame(width: Self.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.sidebar)
    }
}

private struct RailSessionButton: View {
    let model: AppModel
    let summary: SessionSummary
    let selected: Bool

    var body: some View {
        let category = StatusCategory(summary.status)
        let label = L10n.format("rail.session", summary.name, StatusPresentation.shortLabel(category))
        Button {
            model.select(summary.token)
        } label: {
            StatusDot(category: category)
        }
        .buttonStyle(IconButtonStyle(selected: selected))
        .contextMenu { SessionContextMenu(model: model, token: summary.token) }
        .sessionDraggable(summary.token, name: summary.name)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// The collapsed right panel: expand and the status counts of the selected session's group.
struct GroupRail: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 4) {
            Button(action: model.toggleRightSidebar) {
                Image(systemName: "sidebar.right")
            }
            .buttonStyle(IconButtonStyle())
            .help(L10n.string("groupPanel.expand"))
            .accessibilityLabel(L10n.string("groupPanel.expand"))

            if let context = GroupContext(model: model) {
                RailSeparator()
                ForEach(context.counts.nonEmpty, id: \.category) { item in
                    let text = StatusPresentation.count(item.count, of: item.category)
                    Text(String(item.count))
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .foregroundStyle(StatusPresentation.color(item.category))
                        .frame(width: 40, height: 40)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
                        .help(text)
                        .accessibilityLabel(text)
                }
            }
        }
        .padding(.vertical, 12)
        .frame(width: SessionRail.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.sidebar)
    }
}
