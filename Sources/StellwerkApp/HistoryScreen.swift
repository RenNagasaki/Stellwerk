import StellwerkCore
import SwiftUI

/// The history screen (docs/design/Verlauf.dc.html): switch, filters, restore banner, day sections of closed
/// sessions with Resume or Start new.
struct HistoryScreen: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !model.restoreOffer.isEmpty {
                        RestoreBanner(model: model)
                            .padding(.top, 16)
                    }
                    content
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
                .frame(maxWidth: 1240)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Theme.background)
    }

    private var header: some View {
        HStack(spacing: 12) {
            MainScreenSwitch(model: model)
                .frame(width: 260)
            Spacer()
            ProjectFilterMenu(model: model)
            GroupFilterMenu(model: model)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .frame(minHeight: 60)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.border).frame(height: 1)
        }
    }

    @ViewBuilder
    private var content: some View {
        let sections = model.historySections
        if sections.isEmpty {
            PlaceholderView(text: model.history.isEmpty ? L10n.string("history.empty") : L10n.string("history.noMatch"))
        } else {
            let labels = model.historyProjectLabels
            let firstWeek = sections.first { if case .thisWeek = $0.kind { true } else { false } }?.kind
            ForEach(sections) { section in
                if let title = HistoryPresentation.title(
                    of: section, isFirstOfWeek: section.kind == firstWeek, timeZone: model.zone
                ) {
                    Text(title.uppercased())
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.labelText)
                        .padding(.top, 20)
                        .padding(.bottom, 6)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(section.records) { record in
                    HistoryRow(model: model, record: record, section: section, labels: labels)
                }
            }
        }
    }
}

/// "Open sessions | History".
struct MainScreenSwitch: View {
    let model: AppModel

    var body: some View {
        SegmentedControl(
            options: [AppModel.MainScreen.sessions, .history],
            selection: model.mainScreen,
            label: { screen in
                switch screen {
                case .sessions: L10n.string("history.switch.sessions")
                case .history: L10n.string("history.switch.history")
                }
            },
            onSelect: model.showMainScreen,
            accessibilityLabel: L10n.string("history.switch.label")
        )
    }
}

private struct ProjectFilterMenu: View {
    let model: AppModel

    var body: some View {
        let projects = model.historyProjects
        Menu {
            Button(L10n.string("history.filter.all")) { model.historyFilter.project = .all }
            ForEach(projects, id: \.path) { project in
                Button(project.label) { model.historyFilter.project = .project(project.path) }
            }
            Button(L10n.string("history.noProject")) { model.historyFilter.project = .noProject }
        } label: {
            Text(L10n.format("history.filter.project", current(projects)))
        }
        .menuStyle(.button)
        .fixedSize()
    }

    private func current(_ projects: [(path: String, label: String)]) -> String {
        switch model.historyFilter.project {
        case .all: L10n.string("history.filter.all")
        case let .project(path): projects.first { $0.path == path }?.label ?? URL(fileURLWithPath: path).lastPathComponent
        case .noProject: L10n.string("history.noProject")
        }
    }
}

private struct GroupFilterMenu: View {
    let model: AppModel

    var body: some View {
        let groups = model.workspace.state.groups
        Menu {
            Button(L10n.string("history.filter.all")) { model.historyFilter.group = .all }
            ForEach(groups) { group in
                Button(group.name) { model.historyFilter.group = .group(group.id) }
            }
            Button(L10n.string("history.noGroup")) { model.historyFilter.group = .noGroup }
            Button(L10n.string("section.independent")) { model.historyFilter.group = .independent }
        } label: {
            Text(L10n.format("history.filter.group", current(groups)))
        }
        .menuStyle(.button)
        .fixedSize()
    }

    private func current(_ groups: [SessionGroup]) -> String {
        switch model.historyFilter.group {
        case .all: L10n.string("history.filter.all")
        case let .group(id): groups.first { $0.id == id }?.name ?? L10n.string("history.noGroup")
        case .noGroup: L10n.string("history.noGroup")
        case .independent: L10n.string("section.independent")
        }
    }
}

/// "N sessions were open when Stellwerk last quit." with Restore all, Select... and Discard.
private struct RestoreBanner: View {
    let model: AppModel

    var body: some View {
        let enabled = model.canStartSession
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.plural("history.offer.title", model.restoreOffer.count))
                    .font(.system(size: 14, weight: .medium))
                Text(L10n.string("history.offer.detail"))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.labelText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(L10n.string("history.restoreAll")) {
                Task { await model.restoreAll() }
            }
            .buttonStyle(DesignButtonStyle.primary)
            .disabled(!enabled)
            Button(L10n.string("history.select")) { model.openRestoreSelection() }
                .buttonStyle(DesignButtonStyle())
                .disabled(!enabled)
            Button(L10n.string("history.discard")) { model.discardOffer() }
                .buttonStyle(DesignButtonStyle(tint: Theme.labelText, fill: .clear, stroke: .clear))
                .disabled(!enabled)
        }
        .padding(.vertical, 12)
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.infoBackground))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.infoBorder, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}

private struct HistoryRow: View {
    let model: AppModel
    let record: SessionRecord
    let section: HistorySection
    let labels: [String: String]

    var body: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 2) {
                Text(record.name)
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
                Text(HistoryLastLine(record).text)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            column(
                HistoryPresentation.projectLabel(record, labels: labels),
                HistoryPresentation.groupLabel(record, groups: model.workspace.state.groups)
            )
            column(
                HistoryPresentation.endTime(record, in: section, timeZone: model.zone),
                HistoryPresentation.duration(record)
            )
            Text(HistoryPresentation.outcomeLabel(record.outcome))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(StatusPresentation.color(HistoryPresentation.outcomeCategory(record.outcome)))
                .frame(width: 90, alignment: .leading)
            action
            Button {
                model.removeFromHistory(record.id)
            } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(IconButtonStyle())
            .help(L10n.string("history.remove"))
            .accessibilityLabel(L10n.string("history.remove"))
        }
        .padding(.vertical, 8)
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.sidebar))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 1))
        .padding(.bottom, 6)
        .contextMenu {
            Button(L10n.string("history.remove")) { model.removeFromHistory(record.id) }
        }
    }

    private func column(_ main: String, _ small: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(main)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.labelText)
                .lineLimit(1)
            Text(small)
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
        }
        .frame(width: 170, alignment: .leading)
    }

    @ViewBuilder
    private var action: some View {
        switch model.historyAction(of: record) {
        case .resume:
            Button(L10n.string("history.resume")) {
                Task { await model.resumeFromHistory(record.id) }
            }
            .buttonStyle(DesignButtonStyle())
            .disabled(!model.canStartSession)
        case .startNew:
            Button(L10n.string("history.startNew")) { model.startNewFromHistory(record.id) }
            .buttonStyle(DesignButtonStyle())
            .disabled(!model.canStartSession)
        case let .blocked(block):
            Text(HistoryPresentation.blockText(block))
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .frame(maxWidth: 200, alignment: .trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "Select...": one checkbox per offer record; the chosen ones start, the others move to the history.
struct RestoreSelectionSheet: View {
    let model: AppModel
    @State private var chosen: Set<String>

    init(model: AppModel) {
        self.model = model
        _chosen = State(initialValue: Set(model.restoreOffer.map(\.id)))
    }

    var body: some View {
        DialogBody(
            title: L10n.string("restore.title"),
            confirmTitle: L10n.string("restore.confirm"),
            canConfirm: model.canStartSession,
            onCancel: model.closeSheet,
            onConfirm: {
                let ids = chosen
                Task { await model.confirmRestoreSelection(ids) }
                return true
            }
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.restoreOffer) { record in
                        Toggle(isOn: binding(record.id)) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(record.name)
                                    .font(.system(size: 13, weight: .medium))
                                Text(note(record))
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 320)
            Text(L10n.string("restore.hint"))
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func note(_ record: SessionRecord) -> String {
        if let block = model.historyBlock(of: record) {
            return HistoryPresentation.blockText(block)
        }
        return HistoryLastLine(record).text
    }

    private func binding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { chosen.contains(id) },
            set: { isOn in
                if isOn { chosen.insert(id) } else { chosen.remove(id) }
            }
        )
    }
}
