import StellwerkCore
import SwiftUI

/// The main area while no session is open (docs/design/Leer.dc.html): main folder, new project, independent session.
struct StartScreen: View {
    let model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(L10n.string("empty.title"))
                    .font(.system(size: 28, weight: .semibold))
                Text(L10n.string("empty.intro"))
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.labelText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 620, alignment: .leading)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) { cards }
                    VStack(alignment: .leading, spacing: 16) { cards }
                }
                HStack(spacing: 24) {
                    Text(L10n.string("empty.shortcutProject"))
                    Text(L10n.string("empty.shortcutIndependent"))
                    Text(L10n.string("empty.shortcutSearch"))
                }
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 28)
            }
            .frame(maxWidth: 880, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.vertical, 48)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
    }

    @ViewBuilder
    private var cards: some View {
        let mainFolder = model.workspace.state.settings.mainFolder
        StartCard(
            step: L10n.string("empty.mainFolderStep"),
            title: L10n.string("empty.mainFolderTitle"),
            text: L10n.string("empty.mainFolderText"),
            folder: mainFolder.map { PathDisplay.abbreviate($0, home: ProjectPath.standardize(model.homeDirectory.path)) },
            buttonTitle: mainFolder == nil ? L10n.string("empty.mainFolderButton") : L10n.string("settings.change"),
            highlighted: false,
            enabled: !model.isModalActive
        ) {
            Task { await model.chooseMainFolder() }
        }
        StartCard(
            step: "2",
            title: L10n.string("empty.projectTitle"),
            text: L10n.string("empty.projectText"),
            folder: nil,
            buttonTitle: L10n.string("empty.projectButton"),
            highlighted: true,
            enabled: model.canOpenStartCommands,
            action: model.openNewProject
        )
        StartCard(
            step: L10n.string("empty.independentStep"),
            title: L10n.string("empty.independentTitle"),
            text: L10n.string("empty.independentText"),
            folder: nil,
            buttonTitle: L10n.string("empty.independentButton"),
            highlighted: false,
            enabled: model.canOpenStartCommands,
            action: model.openIndependent
        )
    }
}

private struct StartCard: View {
    let step: String
    let title: String
    let text: String
    let folder: String?
    let buttonTitle: String
    let highlighted: Bool
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: step)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.accent)
            Text(title)
                .font(.system(size: 15, weight: .semibold))
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondaryText)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxHeight: .infinity, alignment: .topLeading)
            if let folder {
                Text(verbatim: folder)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Button(action: action) {
                Text(buttonTitle)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(highlighted ? DesignButtonStyle.primary : DesignButtonStyle())
            .disabled(!enabled)
        }
        .padding(20)
        .frame(minWidth: 200, maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.sidebar))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(highlighted ? Theme.accent : Theme.border, lineWidth: 1))
    }
}
