import StellwerkCore
import SwiftUI

/// One page of panes: rows of `layout.columns` panes, each row filling the width. Narrower than the panes'
/// minimum, the page scrolls sideways. Flexible widths live here only and are not saved.
struct SplitGrid: View {
    static let minPaneWidth: CGFloat = 380
    static let dividerWidth: CGFloat = 1

    let model: AppModel
    let page: [String]
    let allTokens: [String]
    let layout: SavedLayout
    @State private var weights: [String: CGFloat] = [:]

    var body: some View {
        let rows = stride(from: 0, to: page.count, by: layout.columns).map {
            Array(page[$0..<min($0 + layout.columns, page.count)])
        }
        let widest = rows.map(\.count).max() ?? 1
        GeometryReader { geometry in
            let needed = CGFloat(widest) * Self.minPaneWidth + CGFloat(widest - 1) * Self.dividerWidth
            let width = max(geometry.size.width, needed)
            let rowHeight = (geometry.size.height - CGFloat(rows.count - 1) * Self.dividerWidth) / CGFloat(rows.count)
            ScrollView(.horizontal) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        if index > 0 {
                            Rectangle().fill(Theme.border).frame(height: Self.dividerWidth)
                        }
                        PaneRow(
                            model: model,
                            tokens: row,
                            allTokens: allTokens,
                            width: width,
                            equalWidths: layout.equalWidths,
                            weights: $weights
                        )
                        .frame(height: max(rowHeight, 0))
                    }
                }
                .frame(width: width, height: geometry.size.height)
            }
            .scrollIndicators(width > geometry.size.width ? .visible : .never)
        }
    }
}

private struct PaneRow: View {
    let model: AppModel
    let tokens: [String]
    let allTokens: [String]
    let width: CGFloat
    let equalWidths: Bool
    @Binding var weights: [String: CGFloat]
    @State private var dragStart: [CGFloat]?

    var body: some View {
        let widths = paneWidths
        HStack(spacing: 0) {
            ForEach(Array(tokens.enumerated()), id: \.element) { index, token in
                if index > 0 {
                    PaneDivider(draggable: !equalWidths) { translation in
                        resize(divider: index - 1, by: translation, from: widths)
                    } onEnd: {
                        dragStart = nil
                    }
                }
                SplitPane(
                    model: model,
                    token: token,
                    previous: allTokens.firstIndex(of: token).flatMap { $0 > 0 ? allTokens[$0 - 1] : nil },
                    width: widths[index]
                )
                .frame(width: widths[index])
            }
        }
    }

    private var available: CGFloat {
        width - CGFloat(max(tokens.count - 1, 0)) * SplitGrid.dividerWidth
    }

    private var paneWidths: [CGFloat] {
        let count = CGFloat(max(tokens.count, 1))
        guard !equalWidths else {
            return tokens.map { _ in available / count }
        }
        return Self.distribute(available, weights: tokens.map { weights[$0] ?? 1 }, minimum: SplitGrid.minPaneWidth)
    }

    /// Widths in proportion to the weights, none below `minimum` while the total allows it.
    private static func distribute(_ total: CGFloat, weights: [CGFloat], minimum: CGFloat) -> [CGFloat] {
        var fixed = Array(repeating: false, count: weights.count)
        var widths = weights
        for _ in weights.indices {
            let freeTotal = total - CGFloat(fixed.filter { $0 }.count) * minimum
            let freeWeight = zip(weights, fixed).filter { !$0.1 }.map(\.0).reduce(0, +)
            var changed = false
            for i in weights.indices where !fixed[i] {
                widths[i] = freeWeight > 0 ? freeTotal * weights[i] / freeWeight : minimum
                if widths[i] < minimum {
                    fixed[i] = true
                    changed = true
                }
            }
            for i in weights.indices where fixed[i] {
                widths[i] = minimum
            }
            if !changed { break }
        }
        return widths
    }

    private func resize(divider index: Int, by translation: CGFloat, from current: [CGFloat]) {
        let start = dragStart ?? current
        dragStart = start
        let minimum = SplitGrid.minPaneWidth
        let pair = start[index] + start[index + 1]
        let left = min(max(start[index] + translation, minimum), pair - minimum)
        guard left >= minimum else { return }
        var next = start
        next[index] = left
        next[index + 1] = pair - left
        for (token, width) in zip(tokens, next) {
            weights[token] = width
        }
    }
}

private struct PaneDivider: View {
    let draggable: Bool
    let onDrag: (CGFloat) -> Void
    let onEnd: () -> Void

    var body: some View {
        Rectangle()
            .fill(Theme.border)
            .frame(width: SplitGrid.dividerWidth)
            .overlay {
                if draggable {
                    Color.clear
                        .frame(width: 9)
                        .contentShape(Rectangle())
                        .pointerStyle(.columnResize)
                        .gesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                                .onChanged { onDrag($0.translation.width) }
                                .onEnded { _ in onEnd() }
                        )
                        .accessibilityHidden(true)
                }
            }
            .zIndex(1)
    }
}

/// One pane: header with name, status, project, tokens, cost, Stop and Close column; the terminal below.
/// Dropping a session on its left half inserts it before, on its right half after this pane.
private struct SplitPane: View {
    let model: AppModel
    let token: String
    let previous: String?
    let width: CGFloat
    @State private var dropTargeted = false

    var body: some View {
        if let session = model.session(token) {
            let selected = model.selectedToken == token
            VStack(spacing: 0) {
                TimelineView(.everyMinute) { context in
                    VStack(spacing: 0) {
                        PaneHeader(model: model, session: session, now: context.date)
                        LimitNoticeBar(model: model, token: token, now: context.date)
                    }
                }
                SessionNoticeBars(model: model, token: token)
                if session.terminalView != nil || session.isDormant, let problem = session.launchProblem {
                    NoticeBar(text: problem.text)
                }
                if case let .dormant(placeholder) = TerminalArea.of(session, in: model) {
                    DormantPlaceholderView(model: model, token: token, placeholder: placeholder)
                } else if let terminalView = session.terminalView {
                    let summary = model.summary(of: session)
                    let background = model.terminalBackground(for: token)
                    TerminalHost(
                        terminalView: terminalView,
                        background: background,
                        isSelected: selected,
                        mayTakeFocus: !model.sidebarHoldsFocus,
                        focusRequest: model.terminalFocusRequest,
                        label: AccessibilityText.terminal(name: summary.name),
                        value: StatusPresentation(summary: summary, now: model.now, timeZone: model.zone).label,
                        isLive: { model.isLive(token) },
                        onActivate: { model.terminalActivated(token) }
                    )
                    .id("\(token)-\(session.launchGeneration)")
                    .padding(.leading, 6)
                    .padding(.trailing, 4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(hex: background))
                } else {
                    Text(session.launchProblem?.text ?? "")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.error)
                        .padding(14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .overlay {
                if selected {
                    Rectangle().strokeBorder(Theme.accent, lineWidth: 2).allowsHitTesting(false)
                }
            }
            .waitingPulseFrame(model.pulse, token: token, selected: selected)
            .sessionDropTarget(isTargeted: $dropTargeted) { dropped, location in
                guard dropped != token else { return false }
                model.insertColumn(dropped, after: location.x < width / 2 ? previous : token)
                return true
            }
            .dropHighlight(dropTargeted, cornerRadius: 0)
        }
    }
}

private struct PaneHeader: View {
    let model: AppModel
    let session: SessionController
    let now: Date

    var body: some View {
        let summary = model.summary(of: session)
        let presentation = StatusPresentation(summary: summary, now: now, timeZone: model.zone)
        let activityHelp = summary.lastActivity.map(StatusPresentation.activityText) ?? presentation.label
        HStack(spacing: 8) {
            StatusDot(style: presentation.dot, color: presentation.color)
            VStack(alignment: .leading, spacing: 1) {
                Text(summary.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(activityHelp)
                HStack(spacing: 0) {
                    (Text(presentation.label).foregroundStyle(presentation.color)
                        + Text(projectDetail(summary)).foregroundStyle(Theme.secondaryText))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(activityHelp)
                    if let usage = usageDetail(summary) {
                        Text(usage)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                            .fixedSize()
                            .optionalHelp(model.usageHelp(of: summary))
                    }
                }
                .font(.system(size: 11, design: .monospaced))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spokenDetail(summary, status: presentation.label))
                .optionalAccessibilityHint(model.usageHelp(of: summary))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ChangesButton(model: model, token: session.token, compact: true)
            DesignButton(model: model, token: session.token, compact: true)
            if let action = SessionLifecycle.of(session) {
                Button {
                    action.perform(session.token, in: model)
                } label: {
                    Image(systemName: action.systemImage).font(.system(size: 11))
                }
                .buttonStyle(IconButtonStyle())
                .disabled(!action.isEnabled)
                .help(action.help)
                .accessibilityLabel(action.title)
            }
            Button {
                model.requestStop(session.token)
            } label: {
                Image(systemName: "stop.fill").font(.system(size: 11))
            }
            .buttonStyle(IconButtonStyle())
            .disabled(!session.processRunning)
            .help(L10n.string("header.stop"))
            .accessibilityLabel(L10n.string("header.stop"))
            Button {
                model.closeColumn(session.token)
            } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(IconButtonStyle())
            .help(L10n.string("split.closeColumn"))
            .accessibilityLabel(L10n.string("split.closeColumn"))
        }
        .padding(.leading, 12)
        .padding(.trailing, 2)
        .padding(.vertical, 2)
        .background(Theme.sidebar)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.border).frame(height: 1)
        }
        .contentShape(Rectangle())
        .sessionDraggable(session.token, name: summary.name)
        .focusable()
        .onTapGesture { model.select(session.token) }
        .onKeyPress(keys: [.return, .space]) { _ in
            model.select(session.token)
            return .handled
        }
        .contextMenu { SessionContextMenu(model: model, token: session.token) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(summary.name)
        .accessibilityAddTraits(model.selectedToken == session.token ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.select(session.token) }
    }

    /// " · webshop-api"
    private func projectDetail(_ summary: SessionSummary) -> String {
        " \u{00B7} " + model.projectLabel(of: summary, labels: model.projectLabels)
    }

    /// " · 184k · ≈ $2.41"; nil when neither is shown.
    private func usageDetail(_ summary: SessionSummary) -> String? {
        var parts: [String] = []
        let usage = model.visibleUsage(of: summary)
        if let tokens = usage.tokens {
            parts.append(MetricsFormat.tokens(tokens, locale: .current))
        }
        if let cost = usage.cost {
            parts.append(MetricsFormat.cost(cost, locale: .current))
        }
        return parts.isEmpty ? nil : parts.map { " \u{00B7} " + $0 }.joined()
    }

    /// The detail line with the token count spoken as a count: "Running, api, 1.2k tokens, $2.41".
    private func spokenDetail(_ summary: SessionSummary, status: String) -> String {
        var parts = [status, model.projectLabel(of: summary, labels: model.projectLabels)]
        let usage = model.visibleUsage(of: summary)
        if let tokens = usage.tokens {
            parts.append(AccessibilityText.tokenCount(tokens))
        }
        if let cost = usage.cost {
            parts.append(MetricsFormat.cost(cost, locale: .current))
        }
        return parts.joined(separator: ", ")
    }
}
