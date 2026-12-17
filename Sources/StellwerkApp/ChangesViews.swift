import StellwerkCore
import SwiftUI

/// "Changes +41 -17" in a session header; hidden outside git.
struct ChangesButton: View {
    let model: AppModel
    let token: String
    var compact = false

    var body: some View {
        if model.hasChangesView(token) {
            let totals = model.changes.headerTotals(token)
            Button {
                model.openChanges(token)
            } label: {
                HStack(spacing: 6) {
                    if compact {
                        Image(systemName: "plusminus").font(.system(size: 11))
                    } else {
                        Text(L10n.string("changes.button"))
                    }
                    if let totals {
                        Text("+\(totals.added)").foregroundStyle(Theme.done)
                        Text("\u{2212}\(totals.deleted)").foregroundStyle(Theme.error)
                    }
                }
                .font(.system(size: compact ? 11 : 13, design: totals == nil ? .default : .monospaced))
            }
            .modifier(ChangesButtonStyle(compact: compact))
            .disabled(model.isModalActive)
            .help(L10n.string("menu.viewChanges"))
            .accessibilityLabel(L10n.string("menu.viewChanges"))
            .accessibilityValue(totals.map { AccessibilityText.changes(added: $0.added, deleted: $0.deleted) } ?? "")
        }
    }
}

private struct ChangesButtonStyle: ViewModifier {
    let compact: Bool

    func body(content: Content) -> some View {
        if compact {
            content.buttonStyle(.plain).foregroundStyle(Theme.secondaryText).padding(.horizontal, 6)
        } else {
            content.buttonStyle(DesignButtonStyle())
        }
    }
}

/// The warning and move bars under a session header: same-folder conflict, pending move, cancelled move.
struct SessionNoticeBars: View {
    let model: AppModel
    let token: String

    var body: some View {
        if let notice = model.conflictNotice(of: token) {
            let availability = model.worktreeAvailability(of: token)
            NoticeBar(text: notice.text) {
                Button(L10n.string("conflict.createWorktree")) { model.openMoveToWorktree(token) }
                    .buttonStyle(DesignButtonStyle())
                    .disabled(availability != .available || model.isModalActive)
                    .help(availability == .waiting ? L10n.string("worktree.answerFirst") : "")
                Button {
                    model.dismissConflicts(of: token)
                } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)
                .help(L10n.string("conflict.dismiss"))
                .accessibilityLabel(L10n.string("conflict.dismiss"))
            }
        }
        if let folder = model.session(token)?.pendingMoveFolder {
            NoticeBar(text: L10n.format("move.pending", PathDisplay.abbreviate(folder.path, home: model.homeDirectory.path))) {
                Button(L10n.string("move.cancel")) { model.cancelPendingMove(token) }
                    .buttonStyle(DesignButtonStyle())
            }
        }
        if let notice = model.moveNotices[token] {
            NoticeBar(text: L10n.format(
                "move.cancelled", PathDisplay.abbreviate(notice.path, home: model.homeDirectory.path), notice.branch
            )) {
                Button {
                    model.dismissMoveNotice(token)
                } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)
                .help(L10n.string("conflict.dismiss"))
                .accessibilityLabel(L10n.string("conflict.dismiss"))
            }
        }
    }
}

/// What the changes sheet shows for its session and base.
struct ChangesSheetContent: Equatable {
    enum Body: Equatable {
        case updating
        case problem(String)
        case files(DiffTotals)
    }

    let title: String
    let subtitle: String
    /// When the baseline was taken; the session's start for a baseline without a time.
    let since: Date?
    let otherSessionsWrote: Bool
    let body: Body
    let isUpdating: Bool

    @MainActor
    init(model: AppModel, token: String) {
        let session = model.session(token)
        let name = session.map(model.displayName(of:)) ?? ""
        let project = session.map { model.projectLabel(of: model.summary(of: $0), labels: model.projectLabels) } ?? ""
        title = "\(name) \u{00B7} \(project)"
        let root = session?.workingRoot ?? session?.folder.path ?? ""
        since = session.map { $0.baseline?.takenAt ?? $0.startedAt }
        let start = since.map { StatusPresentation.time($0, now: model.now, timeZone: model.zone) } ?? ""
        subtitle = L10n.format("changes.subtitle", PathDisplay.abbreviate(root, home: model.homeDirectory.path), start)
        otherSessionsWrote = model.everConflicted.contains(token)
        isUpdating = model.changes.isUpdating(token)
        let base = model.changes.sheet?.base ?? .sessionStart
        switch model.changesAvailability(of: token) {
        case let .unavailable(located):
            body = .problem(Self.text(located))
        case .locating, .outsideGit:
            body = .updating
        case .repo:
            switch model.changes.outcome(token, base: base) {
            case let .totals(totals)?: body = .files(totals)
            case let .problem(problem)?: body = .problem(problem.text)
            case nil: body = .updating
            }
        }
    }

    private static func text(_ located: GitLocateResult) -> String {
        switch located {
        case let .refused(message): L10n.format("changes.problem.refused", message)
        case let .gitTooOld(version): L10n.format("changes.problem.tooOld", version)
        case .gitUnavailable: L10n.string("changes.problem.gitMissing")
        case .filtersInInfoAttributes: L10n.string("changes.problem.filters")
        case .repo, .notRepository: ""
        }
    }
}

extension ChangesProblem {
    @MainActor
    var text: String {
        switch self {
        case .noSnapshot: L10n.string("changes.problem.noSnapshot")
        case .snapshotTooLarge: L10n.string("changes.problem.tooLarge")
        case .baselineMissing: L10n.string("changes.problem.baselineMissing")
        case .filtersInInfoAttributes: L10n.string("changes.problem.filters")
        case .gitDidNotFinish: L10n.string("changes.problem.timeout")
        case let .gitFailed(message): L10n.format("changes.problem.gitFailed", message)
        }
    }
}

/// The changes of one session's working tree (design Aenderungen.dc.html); read-only.
struct ChangesSheet: View {
    let model: AppModel
    let token: String

    var body: some View {
        let content = ChangesSheetContent(model: model, token: token)
        VStack(alignment: .leading, spacing: 12) {
            header(content)
            SegmentedControl(
                options: ChangesBase.allCases,
                selection: model.changes.sheet?.base ?? .sessionStart,
                label: Self.label,
                onSelect: model.changes.selectBase,
                accessibilityLabel: L10n.string("changes.base.label")
            )
            .frame(width: 360)
            switch content.body {
            case .updating:
                PlaceholderView(text: L10n.string("changes.updating"))
            case let .problem(text):
                Text(text)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.error)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            case let .files(totals):
                if totals.files.isEmpty {
                    PlaceholderView(text: L10n.string("changes.noChanges"))
                } else {
                    files(totals)
                }
            }
            footer(content)
        }
        .padding(20)
        .frame(width: 860, height: 640)
        .background(Theme.sidebar)
    }

    static func label(_ base: ChangesBase) -> String {
        switch base {
        case .sessionStart: L10n.string("changes.base.sessionStart")
        case .lastCommit: L10n.string("changes.base.lastCommit")
        }
    }

    private func header(_ content: ChangesSheetContent) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.string("changes.title"))
                    .font(.system(size: 17, weight: .semibold))
                Text(content.title)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                Text(content.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
                if content.otherSessionsWrote {
                    Label(L10n.string("changes.otherSessions"), systemImage: "exclamationmark.triangle")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.waiting)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if case let .files(totals) = content.body {
                HStack(spacing: 6) {
                    Text(L10n.plural("changes.files", totals.files.count))
                    Text("+\(totals.added)").foregroundStyle(Theme.done)
                    Text("\u{2212}\(totals.deleted)").foregroundStyle(Theme.error)
                }
                .font(.system(size: 13, design: .monospaced))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.plural("changes.files", totals.files.count))
                .accessibilityValue(AccessibilityText.changes(added: totals.added, deleted: totals.deleted))
            }
        }
    }

    private func files(_ totals: DiffTotals) -> some View {
        let selected = model.changes.selectedFile(in: totals)
        return VStack(spacing: 8) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(totals.files, id: \.self) { file in
                        FileRow(file: file, selected: file == selected) { model.changes.selectFile(file.path) }
                    }
                }
            }
            .frame(maxHeight: 170)
            Divider()
            DiffView(sheet: model.changes.sheet, file: selected)
        }
    }

    private func footer(_ content: ChangesSheetContent) -> some View {
        let selected: FileChange? = if case let .files(totals) = content.body { model.changes.selectedFile(in: totals) } else { nil }
        return HStack(spacing: 10) {
            if content.isUpdating {
                ProgressView().controlSize(.small)
                Text(L10n.string("changes.updating"))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            Button(L10n.string("changes.openInEditor")) {
                if let selected { model.openInEditor(selected, of: token) }
            }
            .buttonStyle(DesignButtonStyle())
            .disabled(selected == nil || selected?.change == .deleted)
            Button(L10n.string("newProject.close"), action: model.closeSheet)
                .buttonStyle(DesignButtonStyle())
                .keyboardShortcut(.cancelAction)
        }
    }
}

private struct FileRow: View {
    let file: FileChange
    let selected: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                Text(file.oldPath.map { "\($0) \u{2192} \(file.path)" } ?? file.path)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(tags, id: \.self) { tag in
                    Text(tag).foregroundStyle(Theme.secondaryText)
                }
                if !file.isBinary {
                    if file.added > 0 { Text("+\(file.added)").foregroundStyle(Theme.done) }
                    if file.deleted > 0 { Text("\u{2212}\(file.deleted)").foregroundStyle(Theme.error) }
                }
            }
            .font(.system(size: 12, design: .monospaced))
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Theme.selectedRow : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(([file.oldPath.map { "\($0) \u{2192} \(file.path)" } ?? file.path] + tags).joined(separator: ", "))
        .accessibilityValue(file.isBinary ? "" : AccessibilityText.changes(added: file.added, deleted: file.deleted))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var tags: [String] {
        var tags: [String] = []
        switch file.change {
        case .added: tags.append(L10n.string("changes.file.new"))
        case .deleted: tags.append(L10n.string("changes.file.deleted"))
        case .renamed: tags.append(L10n.string("changes.file.renamed"))
        case .modified: break
        }
        if file.isBinary {
            tags.append(L10n.string("changes.file.binary"))
        }
        return tags
    }
}

private struct DiffView: View {
    let sheet: ChangesSheetState?
    let file: FileChange?
    @State private var contentFrame = CGRect.null
    @State private var areaFrame = CGRect.zero

    var body: some View {
        if let problem = sheet?.fileProblem {
            Text(problem.text)
                .font(.system(size: 13))
                .foregroundStyle(Theme.error)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if let diff = sheet?.fileDiff {
            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 6) {
                    if diff.hunks.isEmpty {
                        Text(file?.isBinary == true ? L10n.string("changes.binaryNoDiff") : L10n.string("changes.noChanges"))
                            .foregroundStyle(Theme.secondaryText)
                    } else {
                        Text(Self.text(of: diff))
                            .fixedSize()
                    }
                    if diff.truncated {
                        Text(L10n.string("changes.truncated"))
                            .foregroundStyle(Theme.waiting)
                    }
                }
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                // A document view narrower than the scroll area is centered by AppKit.
                .frame(minWidth: areaFrame.width, minHeight: areaFrame.height, alignment: .topLeading)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { contentFrame = $0 }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { areaFrame = $0 }
            .preference(key: DiffContentFrame.self, value: contentFrame.offsetBy(dx: -areaFrame.minX, dy: -areaFrame.minY))
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.background))
        } else {
            PlaceholderView(text: L10n.string("changes.updating"))
        }
    }

    /// One text for the whole diff, so its width is the widest line and selection spans lines.
    private static func text(of diff: FileDiff) -> AttributedString {
        var lines: [AttributedString] = []
        for hunk in diff.hunks {
            lines.append(colored(hunk.header, Theme.accent))
            for line in hunk.lines {
                let (marker, color): (String, Color) = switch line.kind {
                case .added: ("+", Theme.done)
                case .deleted: ("-", Theme.error)
                case .context: (" ", Theme.text)
                case .noNewline: ("\\", Theme.secondaryText)
                }
                lines.append(colored(marker + line.text, color))
            }
        }
        return lines.enumerated().reduce(into: AttributedString()) { result, entry in
            if entry.offset > 0 { result.append(AttributedString("\n")) }
            result.append(entry.element)
        }
    }

    private static func colored(_ text: String, _ color: Color) -> AttributedString {
        var part = AttributedString(text)
        part.foregroundColor = color
        return part
    }
}

/// Frame of the diff content inside its scroll area; app tests read it.
struct DiffContentFrame: PreferenceKey {
    static let defaultValue = CGRect.null

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if !next.isNull { value = next }
    }
}
