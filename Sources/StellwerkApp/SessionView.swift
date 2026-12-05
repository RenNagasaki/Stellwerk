import StellwerkCore
import SwiftUI

struct SessionView: View {
    let session: SessionController
    let canStartNewSession: Bool
    let onNewSession: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            TimelineView(.everyMinute) { context in
                SessionHeader(
                    session: session,
                    now: context.date,
                    canStartNewSession: canStartNewSession,
                    onNewSession: onNewSession
                )
            }
            if let hint = session.signalsHint {
                NoticeBar(text: hint.text)
            }
            if let terminalView = session.terminalView {
                TerminalContainer(terminalView: terminalView)
                    .padding(.leading, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.background)
            } else {
                Spacer()
            }
        }
    }
}

private struct SessionHeader: View {
    let session: SessionController
    let now: Date
    let canStartNewSession: Bool
    let onNewSession: () -> Void

    var body: some View {
        let snapshot = session.tracker?.latestSnapshot
        let metrics = snapshot.map { HeaderMetrics(snapshot: $0, locale: .current, timeZone: .current, now: now) }

        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text(session.folderName)
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                    if session.launchProblem == nil, let status = session.tracker?.status {
                        StatusBadge(presentation: StatusPresentation(status: status, now: now))
                    }
                }
                Text(detailLine(metrics: metrics))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let problem = session.launchProblem {
                    Text(problem.text)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.error)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let snapshot, let metrics {
                VStack(alignment: .leading, spacing: 2) {
                    if let window = snapshot.fiveHour, let percent = metrics.fiveHourPercent {
                        LimitRow(
                            label: L10n.string("header.limit.session"),
                            usedPercentage: window.usedPercentage,
                            percentText: percent,
                            resetText: metrics.fiveHourReset
                        )
                    }
                    if let window = snapshot.sevenDay, let percent = metrics.sevenDayPercent {
                        LimitRow(
                            label: L10n.string("header.limit.week"),
                            usedPercentage: window.usedPercentage,
                            percentText: percent,
                            resetText: metrics.sevenDayReset
                        )
                    }
                }
            }

            if !session.processRunning {
                Button(L10n.string("menu.newSession"), action: onNewSession)
                    .buttonStyle(DesignButtonStyle())
                    .disabled(!canStartNewSession)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.border).frame(height: 1)
        }
    }

    private func detailLine(metrics: HeaderMetrics?) -> String {
        var parts = [(session.folder.path as NSString).abbreviatingWithTildeInPath]
        if let tokens = metrics?.tokens {
            parts.append(L10n.format("header.tokens", tokens))
        }
        if let cost = metrics?.cost {
            parts.append(cost)
        }
        return parts.joined(separator: " \u{00B7} ")
    }
}

private struct LimitRow: View {
    let label: String
    let usedPercentage: Double
    let percentText: String
    let resetText: String?

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Theme.labelText)
                .frame(width: 56, alignment: .leading)
            Capsule()
                .fill(Theme.background)
                .frame(width: 90, height: 6)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(usedPercentage >= 100 ? Theme.waiting : Theme.accent)
                        .frame(width: 90 * min(max(usedPercentage, 0), 100) / 100, height: 6)
                }
                .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
            Text(percentText)
                .font(.system(size: 11, design: .monospaced))
                .frame(width: 40, alignment: .trailing)
            Text(resetText ?? "")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 70, alignment: .trailing)
        }
        .frame(minHeight: 22)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.format("header.limit.accessibility", label, percentText, resetText ?? ""))
    }
}

private struct StatusBadge: View {
    let presentation: StatusPresentation

    var body: some View {
        HStack(spacing: 6) {
            StatusDot(style: presentation.dot, color: presentation.color)
            Text(presentation.label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(presentation.color)
                .lineLimit(1)
        }
        .help(presentation.detail ?? presentation.label)
    }
}

private struct StatusDot: View {
    let style: StatusPresentation.DotStyle
    let color: Color

    var body: some View {
        switch style {
        case .filled:
            Circle().fill(color).frame(width: 10, height: 10)
        case .halo:
            Circle().fill(color).frame(width: 10, height: 10)
                .background(Circle().fill(color.opacity(0.25)).frame(width: 16, height: 16))
        case .ring:
            Circle().strokeBorder(color, lineWidth: 2).frame(width: 10, height: 10)
        case .square:
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
        }
    }
}

private struct NoticeBar: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(Theme.waiting)
            Text(text)
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
        .background(Theme.warningBackground)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.warningBorder).frame(height: 1)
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

private extension SessionController.LaunchProblem {
    var text: String {
        switch self {
        case .claudeNotFound: L10n.string("header.claudeNotFound")
        case let .settingsNotWritten(detail): L10n.format("header.settingsFailed", detail)
        }
    }
}
