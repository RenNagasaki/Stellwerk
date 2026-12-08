import StellwerkCore
import SwiftUI

/// The account-wide 5-hour and weekly windows of one status line snapshot, formatted for display.
struct LimitWindows {
    struct Window: Identifiable {
        let id: String
        let label: String
        let usedPercentage: Double
        let percentText: String
        let resetText: String

        var description: String {
            L10n.format("limits.accessibility", label, percentText, resetText)
        }

        /// The spoken value of the meter: "42% used, resets 2:05 PM".
        var accessibilityValue: String {
            L10n.format("limits.value", percentText, resetText)
        }
    }

    let windows: [Window]

    init(snapshot: StatusLineSnapshot, now: Date, locale: Locale = .current, timeZone: TimeZone = .current) {
        self.init(fiveHour: snapshot.fiveHour, sevenDay: snapshot.sevenDay, now: now, locale: locale, timeZone: timeZone)
    }

    init(
        fiveHour: RateLimitWindow?,
        sevenDay: RateLimitWindow?,
        now: Date,
        locale: Locale = .current,
        timeZone: TimeZone = .current
    ) {
        func window(_ id: String, _ label: String, _ limit: RateLimitWindow?) -> Window? {
            limit.map {
                Window(
                    id: id,
                    label: label,
                    usedPercentage: $0.usedPercentage,
                    percentText: MetricsFormat.percent($0.usedPercentage, locale: locale),
                    resetText: MetricsFormat.resetTime($0.resetsAt, now: now, locale: locale, timeZone: timeZone)
                )
            }
        }
        windows = [
            window("fiveHour", L10n.string("limits.session"), fiveHour),
            window("sevenDay", L10n.string("limits.week"), sevenDay),
        ].compactMap { $0 }
    }

    static func fillColor(_ usedPercentage: Double) -> Color {
        usedPercentage >= 100 ? Theme.waiting : Theme.accent
    }

    static func fraction(_ usedPercentage: Double) -> Double {
        min(max(usedPercentage, 0), 100) / 100
    }
}

/// Limit card at the top of the sidebar.
struct LimitsCard: View {
    let snapshot: StatusLineSnapshot

    var body: some View {
        TimelineView(.everyMinute) { context in
            let limits = LimitWindows(snapshot: snapshot, now: context.date)
            VStack(spacing: 2) {
                ForEach(limits.windows) { window in
                    LimitRow(window: window)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 1))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.string("limits.title"))
        }
    }
}

private struct LimitRow: View {
    let window: LimitWindows.Window

    var body: some View {
        HStack(spacing: 8) {
            Text(window.label)
                .font(.system(size: 12))
                .foregroundStyle(Theme.labelText)
                .frame(width: 56, alignment: .leading)
            GeometryReader { proxy in
                Capsule()
                    .fill(Theme.background)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(LimitWindows.fillColor(window.usedPercentage))
                            .frame(width: proxy.size.width * LimitWindows.fraction(window.usedPercentage))
                    }
            }
            .frame(height: 6)
            Text(window.percentText)
                .font(.system(size: 11, design: .monospaced))
                .frame(width: 40, alignment: .trailing)
            Text(window.resetText)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 64, alignment: .trailing)
        }
        .frame(minHeight: 22)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(window.label)
        .accessibilityValue(window.accessibilityValue)
    }
}

/// Two small bars for the collapsed sidebar; the tooltip carries percent and reset.
struct CompactLimitIndicator: View {
    let snapshot: StatusLineSnapshot

    var body: some View {
        TimelineView(.everyMinute) { context in
            let limits = LimitWindows(snapshot: snapshot, now: context.date)
            let description = limits.windows.map(\.description).joined(separator: "\n")
            VStack(spacing: 4) {
                ForEach(limits.windows) { window in
                    Capsule()
                        .fill(Theme.background)
                        .frame(width: 28, height: 5)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(LimitWindows.fillColor(window.usedPercentage))
                                .frame(width: 28 * LimitWindows.fraction(window.usedPercentage), height: 5)
                        }
                        .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                }
            }
            .frame(width: 40, height: 28)
            .contentShape(Rectangle())
            .help(description)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(description)
        }
    }
}

/// The notice bar of a session in `limit`: when it resumes or resets, Continue Now for an interrupted turn and
/// the per-session switch of the automatic resume.
struct LimitNoticeBar: View {
    let model: AppModel
    let token: String
    let now: Date

    var body: some View {
        if let notice = model.limitNotice(of: token) {
            NoticeBar(text: text(notice)) {
                if notice.canContinueNow {
                    Button(L10n.string("limit.continueNow")) { model.continueNow(token) }
                        .buttonStyle(DesignButtonStyle())
                }
                switch notice.autoResume {
                case .on?:
                    Button(L10n.string("limit.dontResume")) { model.setAutoResume(token, enabled: false) }
                        .buttonStyle(DesignButtonStyle())
                case .optedOut?:
                    Button(L10n.string("limit.resumeAutomatically")) { model.setAutoResume(token, enabled: true) }
                        .buttonStyle(DesignButtonStyle())
                case nil:
                    EmptyView()
                }
            }
        }
    }

    private func text(_ notice: LimitNotice) -> String {
        if let resumeAt = notice.resumeAt {
            return L10n.format("limit.notice.resumes", StatusPresentation.time(resumeAt, now: now, timeZone: model.zone))
        }
        if let reset = notice.reset {
            return L10n.format("limit.notice.resets", StatusPresentation.time(reset, now: now, timeZone: model.zone))
        }
        return L10n.string("limit.notice")
    }
}
