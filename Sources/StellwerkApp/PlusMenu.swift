import StellwerkCore
import SwiftUI

/// A "+" that opens the plus menu; shared by the sidebar header, the rail and the overview.
struct PlusMenuButton<Label: View>: View {
    let model: AppModel
    @ViewBuilder let label: Label
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            label
        }
        .disabled(!model.canOpenStartCommands)
        .help(L10n.string("plusMenu.help"))
        .accessibilityLabel(L10n.string("plusMenu.help"))
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            PlusMenu(model: model) { isPresented = false }
                .allowsWindowActivationEvents(model.acceptsFirstClick)
        }
    }
}

/// New project, independent session, then the known projects, most recently used first.
struct PlusMenu: View {
    static let visibleProjectRows = 9
    private static let projectRowHeight: CGFloat = 44

    let model: AppModel
    let dismiss: () -> Void

    var body: some View {
        let projects = model.plusMenuProjects
        VStack(alignment: .leading, spacing: 0) {
            PlusMenuAction(
                systemImage: "folder.badge.plus",
                title: L10n.string("plusMenu.newProject"),
                subtitle: L10n.string("plusMenu.newProjectHint"),
                shortcut: "\u{2318}O"
            ) {
                dismiss()
                model.openNewProject()
            }
            PlusMenuAction(
                systemImage: "bubble.left",
                title: L10n.string("plusMenu.independent"),
                subtitle: L10n.string("plusMenu.independentHint"),
                shortcut: "\u{2318}N"
            ) {
                dismiss()
                model.openIndependent()
            }
            if !projects.isEmpty {
                Rectangle().fill(Theme.border).frame(height: 1).padding(.vertical, 6)
                HStack(spacing: 6) {
                    Text(L10n.string("plusMenu.projects"))
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(0.5)
                        .textCase(.uppercase)
                        .foregroundStyle(Theme.labelText)
                    Text(L10n.string("plusMenu.projectsOrder"))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(projects) { project in
                            PlusMenuProjectRow(model: model, project: project, dismiss: dismiss)
                                .frame(minHeight: Self.projectRowHeight)
                        }
                    }
                }
                .frame(height: CGFloat(min(projects.count, Self.visibleProjectRows)) * Self.projectRowHeight)
            }
        }
        .padding(6)
        .frame(width: 360)
        .background(Theme.sidebar)
    }
}

private struct PlusMenuAction: View {
    let systemImage: String
    let title: String
    let subtitle: String
    let shortcut: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.surface))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(Theme.secondaryText).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(shortcut)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.secondaryText)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlusMenuRowStyle())
    }
}

private struct PlusMenuProjectRow: View {
    let model: AppModel
    let project: PlusMenuProject
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            row
            if project.isMissing {
                Button {
                    model.removeKnownProject(path: project.path)
                } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(IconButtonStyle())
                .help(L10n.string("plusMenu.remove"))
                .accessibilityLabel(L10n.string("plusMenu.remove"))
            }
        }
    }

    private var row: some View {
        Button {
            guard !project.isMissing else { return }
            dismiss()
            model.startKnownProject(path: project.path)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "folder")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.label)
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundStyle(project.isMissing ? Theme.secondaryText : Theme.text)
                        .lineLimit(1)
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlusMenuRowStyle())
        // A missing project stays enabled so its "Remove from list" context menu still opens.
        .disabled(!model.canStartSession)
        .help(PathDisplay.abbreviate(project.path, home: model.homeDirectory.path))
        .contextMenu {
            Button(L10n.string("plusMenu.remove")) { model.removeKnownProject(path: project.path) }
        }
    }

    /// "Shop-Relaunch · 3 open", "no group", "folder missing"
    private var detail: String {
        if project.isMissing {
            return L10n.string("plusMenu.folderMissing")
        }
        var parts = [project.groupName ?? L10n.string("plusMenu.noGroup")]
        if project.openCount > 0 {
            parts.append(L10n.plural("plusMenu.openCount", project.openCount))
        }
        return parts.joined(separator: " \u{00B7} ")
    }
}

private struct PlusMenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PlusMenuRowBody(configuration: configuration)
    }
}

private struct PlusMenuRowBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        configuration.label
            .opacity(isEnabled ? 1 : 0.5)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(configuration.isPressed || (hovering && isEnabled) ? Theme.selectedRow : Color.clear)
            )
            .onHover { hovering = $0 }
    }
}
