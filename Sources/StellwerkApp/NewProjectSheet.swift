import StellwerkCore
import SwiftUI

/// Cmd+O: folder browser, group and start options (docs/design/NeueSession.dc.html).
struct NewProjectSheet: View {
    let model: NewProjectModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            HStack(alignment: .top, spacing: 24) {
                FolderColumn(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                OptionsColumn(model: model)
                    .frame(width: 320)
            }
            .frame(maxHeight: .infinity)
            footer
        }
        .padding(28)
        .frame(width: 960, height: 720)
        .background(Theme.sidebar)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.string("newProject.title"))
                    .font(.system(size: 20, weight: .semibold))
                Text(L10n.string("newProject.subtitle"))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: model.cancel) {
                Image(systemName: "xmark")
            }
            .buttonStyle(IconButtonStyle())
            .disabled(model.isPickingFolder)
            .help(L10n.string("newProject.close"))
            .accessibilityLabel(L10n.string("newProject.close"))
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text(footerText)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(L10n.string("common.cancel"), action: model.cancel)
                .buttonStyle(DesignButtonStyle())
                .keyboardShortcut(.cancelAction)
                .disabled(model.isPickingFolder)
            Button(L10n.string("newProject.start")) { model.start() }
                .buttonStyle(DesignButtonStyle.primary)
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canStart)
        }
        .padding(.top, 16)
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    private var footerText: String {
        guard let selection = model.selection else { return L10n.string("newProject.noSelection") }
        return PathDisplay.abbreviate(selection, home: model.homePath) + " \u{2192} " + model.groupTitle
    }
}

/// "1 Project folder": breadcrumb, "Other folder...", the listing and the recent chips.
private struct FolderColumn: View {
    let model: NewProjectModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: L10n.string("newProject.folderSection"))
            breadcrumb
            listing
            recent
        }
    }

    private var breadcrumb: some View {
        let crumbs = model.breadcrumb
        return HStack(spacing: 0) {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(Array(crumbs.enumerated()), id: \.element.id) { index, crumb in
                        if index > 0 {
                            Text(verbatim: "\u{203A}")
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(Theme.separator)
                                .accessibilityHidden(true)
                        }
                        Button {
                            model.navigate(to: crumb.path)
                        } label: {
                            HStack(spacing: 6) {
                                if index == 0 {
                                    Image(systemName: crumb.title == "~" ? "house" : "externaldrive")
                                        .font(.system(size: 11))
                                        .accessibilityHidden(true)
                                }
                                Text(verbatim: crumb.title)
                            }
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(crumbColor(index: index, count: crumbs.count))
                            .padding(.horizontal, 8)
                            .frame(minHeight: 36)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollIndicators(.never)
            Button(L10n.string("newProject.otherFolder")) {
                Task { await model.chooseOtherFolder() }
            }
            .buttonStyle(.plain)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, 12)
            .disabled(model.isPickingFolder)
        }
        .padding(.horizontal, 4)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.background))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 1))
    }

    private func crumbColor(index: Int, count: Int) -> Color {
        if index == 0 { return Theme.accent }
        return index == count - 1 ? Theme.text : Theme.secondaryText
    }

    private var listing: some View {
        let openCounts = model.openCounts
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if let parent = model.parentFolder {
                    Button {
                        model.goToParent()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "chevron.left")
                                .frame(width: 16)
                                .accessibilityHidden(true)
                            Text(L10n.format("newProject.back", model.displayName(of: parent)))
                                .lineLimit(1)
                        }
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                switch model.listing {
                case .loading:
                    ListMessage(text: L10n.string("newProject.loading"), color: Theme.secondaryText)
                case .unreadable:
                    ListMessage(text: L10n.string("newProject.unreadable"), color: Theme.error)
                case let .loaded(entries):
                    if entries.isEmpty {
                        ListMessage(text: L10n.string("newProject.noSubfolders"), color: Theme.secondaryText)
                    }
                    ForEach(entries) { entry in
                        FolderRow(
                            model: model,
                            entry: entry,
                            openCount: openCounts[entry.path] ?? 0,
                            selected: entry.path == model.selection
                        )
                    }
                }
            }
            .padding(6)
        }
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.background))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 1))
    }

    @ViewBuilder
    private var recent: some View {
        let projects = model.recentProjects
        if !projects.isEmpty {
            HStack(spacing: 8) {
                Text(L10n.string("newProject.recent"))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                ForEach(projects) { project in
                    Button {
                        model.openRecent(project.path)
                    } label: {
                        Text(verbatim: project.label)
                            .font(.system(size: 12, design: .monospaced))
                            .lineLimit(1)
                    }
                    .buttonStyle(DesignButtonStyle())
                    .disabled(project.isMissing)
                    .help(PathDisplay.abbreviate(project.path, home: model.homePath))
                }
            }
        }
    }
}

private struct FolderRow: View {
    let model: NewProjectModel
    let entry: FolderEntry
    let openCount: Int
    let selected: Bool

    var body: some View {
        HStack(spacing: 0) {
            Button {
                model.select(entry.path)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "folder")
                        .foregroundStyle(selected ? Theme.accent : Theme.secondaryText)
                        .frame(width: 16)
                        .accessibilityHidden(true)
                    Text(verbatim: entry.name)
                        .font(.system(size: 13, weight: selected ? .medium : .regular))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Spacer(minLength: 12)
                    Text(detail)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(selected ? Theme.labelText : Theme.secondaryText)
                        .lineLimit(1)
                }
                .padding(.leading, 12)
                .padding(.trailing, isFolder ? 4 : 12)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture(count: 2).onEnded { model.activate(entry) })
            if isFolder {
                Button {
                    model.activate(entry)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 32, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.string("newProject.enter"))
                .accessibilityLabel(L10n.string("newProject.enter"))
            }
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Theme.selectedRow : Color.clear))
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 8).stroke(Theme.accent, lineWidth: 1)
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var isFolder: Bool {
        if case .folder = entry.kind { return true }
        return false
    }

    /// "git · feature/x · 3 sessions open", "folder · 4 repos" or "folder".
    private var detail: String {
        var parts: [String]
        switch entry.kind {
        case let .repo(branch, detachedCommit):
            parts = ["git"]
            if let name = branch ?? detachedCommit {
                parts.append(name)
            }
            if openCount > 0 {
                parts.append(L10n.plural("newProject.sessionsOpen", openCount))
            }
        case let .folder(repoCount):
            parts = [L10n.string("newProject.folder")]
            if let repoCount {
                parts.append(L10n.plural("settings.repoCount", repoCount))
            }
        }
        return parts.joined(separator: " \u{00B7} ")
    }
}

/// "2 Group" and "3 Optional".
private struct OptionsColumn: View {
    @Bindable var model: NewProjectModel

    var body: some View {
        let option = model.groupOption
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: L10n.string("newProject.groupSection"))
                if let detected = model.detectedGroup {
                    GroupOptionRow(
                        title: detected.name,
                        tag: L10n.string("newProject.detected"),
                        selected: option == .detected(detected.id),
                        accentTag: true
                    ) { model.chooseGroup(.detected(detected.id)) }
                }
                ForEach(model.otherGroups, id: \.group.id) { entry in
                    GroupOptionRow(
                        title: entry.group.name,
                        tag: entry.openCount > 0 ? "\(entry.openCount)" : nil,
                        selected: option == .group(entry.group.id)
                    ) { model.chooseGroup(.group(entry.group.id)) }
                }
                GroupOptionRow(title: L10n.string("newProject.noGroup"), tag: nil, selected: option == .noGroup) {
                    model.chooseGroup(.noGroup)
                }
                if option == .newGroup {
                    GroupOptionRow(title: L10n.string("newProject.createGroup"), tag: nil, selected: true) {}
                    TextField(
                        L10n.string("newProject.newGroupName"),
                        text: $model.newGroupName,
                        prompt: Text(L10n.string("newProject.newGroup"))
                    )
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.start() }
                } else {
                    Button {
                        model.chooseGroup(.newGroup)
                    } label: {
                        Label(L10n.string("newProject.createGroup"), systemImage: "plus")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.secondaryText)
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(Theme.border, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                SectionLabel(text: L10n.string("newProject.optionalSection"))
                    .padding(.top, 14)
                Text(L10n.string("newProject.sessionName"))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                TextField(
                    L10n.string("newProject.sessionName"),
                    text: $model.sessionName,
                    prompt: Text(L10n.string("newProject.sessionNamePrompt"))
                )
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .onSubmit { model.start() }
                Text(L10n.string("newProject.openAs"))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                SegmentedControl(
                    options: [AppModel.OpenAs.tab, .columnBeside],
                    selection: model.openAs,
                    label: Self.openAsLabel,
                    onSelect: { model.openAs = $0 },
                    accessibilityLabel: L10n.string("newProject.openAs")
                )
            }
        }
        .scrollIndicators(.automatic)
    }

    static func openAsLabel(_ openAs: AppModel.OpenAs) -> String {
        switch openAs {
        case .tab: L10n.string("newProject.openTab")
        case .columnBeside: L10n.string("newProject.openColumn")
        }
    }
}

private struct GroupOptionRow: View {
    let title: String
    let tag: String?
    let selected: Bool
    var accentTag = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Circle()
                    .strokeBorder(selected ? Theme.accent : Theme.secondaryText, lineWidth: selected ? 5 : 2)
                    .frame(width: 16, height: 16)
                Text(title)
                    .font(.system(size: 13, weight: selected ? .medium : .regular))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let tag {
                    Text(tag)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(accentTag ? Theme.accent : Theme.secondaryText)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Theme.selectedRow : Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Theme.accent : Theme.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .tracking(0.5)
            .textCase(.uppercase)
            .foregroundStyle(Theme.labelText)
    }
}

private struct ListMessage: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(color)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
