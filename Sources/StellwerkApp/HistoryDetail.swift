import StellwerkCore
import SwiftUI

/// The main area while a sidebar history row is selected: what the ended session was, with Resume and Start new.
struct HistoryDetail: View {
    let model: AppModel
    let record: SessionRecord

    var body: some View {
        let actions = model.historyActions(of: record)
        VStack(spacing: 0) {
            MainBar(model: model, title: record.name, subtitle: Text(StatusPresentation.shortLabel(.ended)))
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 8) {
                        StatusDot(category: .ended)
                        Text(HistoryPresentation.endedAt(record, now: model.minuteTick, timeZone: model.zone))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(StatusPresentation.color(.ended))
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(fields, id: \.label) { field in
                            DetailField(label: field.label, value: field.value)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.sidebar))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 1))
                    buttons(actions)
                    if let block = actions.block {
                        Text(HistoryPresentation.blockText(block))
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.waiting)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if record.resumeSessionID == nil {
                        Text(L10n.string("historyDetail.notResumable"))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(24)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Theme.background)
    }

    private func buttons(_ actions: HistoryActions) -> some View {
        HStack(spacing: 8) {
            Button(L10n.string("history.resume")) {
                Task { await model.resumeFromHistory(record.id) }
            }
            .buttonStyle(DesignButtonStyle.primary)
            .disabled(!actions.canResume)
            Button(L10n.string("history.startNew")) { model.startNewFromHistory(record.id) }
                .buttonStyle(DesignButtonStyle())
                .disabled(!actions.canStartNew)
            Button(L10n.string("history.remove")) { model.removeFromHistory(record.id) }
                .buttonStyle(DesignButtonStyle(tint: Theme.labelText, fill: .clear, stroke: .clear))
        }
    }

    private var fields: [(label: String, value: String)] {
        let zone = model.zone
        return [
            (L10n.string("historyDetail.project"), HistoryPresentation.projectLabel(record, labels: model.sidebarProjectLabels)),
            (L10n.string("historyDetail.group"), HistoryPresentation.groupLabel(record, groups: model.workspace.state.groups)),
            (L10n.string("historyDetail.started"), HistoryPresentation.dateTime(record.startedAt, timeZone: zone)),
            (L10n.string("historyDetail.ended"), HistoryPresentation.dateTime(record.endedAt, timeZone: zone)),
            (L10n.string("historyDetail.outcome"), HistoryPresentation.outcomeLabel(record.outcome)),
            (L10n.string("historyDetail.lastActivity"), HistoryLastLine(record).text),
        ].map { (label: $0.0, value: $0.1) }
    }
}

private struct DetailField: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.labelText)
                .frame(width: 140, alignment: .leading)
            Text(value)
                .font(.system(size: 13))
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}
