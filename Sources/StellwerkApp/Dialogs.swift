import StellwerkCore
import SwiftUI

/// Rename of a session or a group. A blank session name resets it to Claude's title or the folder; a blank group
/// name cannot be submitted.
struct RenameSheet: View {
    let model: AppModel
    let target: AppModel.RenameTarget
    @State private var name: String

    init(model: AppModel, target: AppModel.RenameTarget) {
        self.model = model
        self.target = target
        _name = State(initialValue: model.currentName(of: target))
    }

    var body: some View {
        DialogBody(
            title: isSession ? L10n.string("rename.sessionTitle") : L10n.string("rename.groupTitle"),
            confirmTitle: L10n.string("rename.confirm"),
            canConfirm: isSession || !trimmedName.isEmpty,
            onCancel: model.cancelRename,
            onConfirm: { model.rename(target, to: name) }
        ) {
            TextField(L10n.string("rename.field"), text: $name)
                .textFieldStyle(.roundedBorder)
            if isSession {
                Text(L10n.string("rename.sessionHint"))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private var isSession: Bool {
        if case .session = target { return true }
        return false
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Save the shown grid as a new layout (with its source), or rename the active saved layout.
struct LayoutSheet: View {
    enum Mode: Identifiable {
        case save
        case rename

        var id: Self { self }
    }

    let model: AppModel
    let mode: Mode
    let onClose: () -> Void
    @State private var name: String
    @State private var source: LayoutSource

    init(model: AppModel, mode: Mode, onClose: @escaping () -> Void) {
        self.model = model
        self.mode = mode
        self.onClose = onClose
        let layout = model.split.layout
        _name = State(initialValue: mode == .rename ? layout.name : "")
        _source = State(initialValue: layout.source)
    }

    var body: some View {
        DialogBody(
            title: mode == .save ? L10n.string("layout.saveTitle") : L10n.string("layout.renameTitle"),
            confirmTitle: mode == .save ? L10n.string("layout.saveConfirm") : L10n.string("rename.confirm"),
            canConfirm: !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            onCancel: onClose,
            onConfirm: submit
        ) {
            TextField(L10n.string("layout.nameField"), text: $name)
                .textFieldStyle(.roundedBorder)
            if mode == .save {
                Picker(L10n.string("layout.source"), selection: $source) {
                    Text(L10n.string("layout.allOpen")).tag(LayoutSource.allOpen)
                    ForEach(model.workspace.state.groups) { group in
                        Text(L10n.format("layout.groupSource", group.name)).tag(LayoutSource.group(group.id))
                    }
                    Text(L10n.string("section.ungrouped")).tag(LayoutSource.ungrouped)
                    Text(L10n.string("section.independent")).tag(LayoutSource.independent)
                    Text(L10n.string("layout.waitingOnly")).tag(LayoutSource.waitingOnly)
                }
            }
        }
    }

    private func submit() -> Bool {
        let done = switch mode {
        case .save: model.split.save(name: name, source: source)
        case .rename: model.split.renameActive(to: name)
        }
        if done {
            onClose()
        }
        return done
    }
}

/// Cmd+N: an optional name, then Start. The folder is created under the independent root.
struct IndependentSheet: View {
    let model: AppModel
    @State private var name = ""

    var body: some View {
        DialogBody(
            title: L10n.string("independent.title"),
            confirmTitle: L10n.string("independent.start"),
            canConfirm: model.canStartSession,
            onCancel: model.closeSheet,
            onConfirm: {
                Task { await model.startIndependent(name: name) }
                return true
            }
        ) {
            TextField(L10n.string("independent.nameField"), text: $name, prompt: Text(L10n.string("independent.namePrompt")))
                .textFieldStyle(.roundedBorder)
            Text(L10n.format("independent.hint", PathDisplay.abbreviate(rootPath, home: model.homeDirectory.path)))
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if let error = model.independentError {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var rootPath: String {
        model.workspace.state.settings.resolvedIndependentRoot(home: model.homeDirectory).path
    }
}

struct DialogBody<Content: View>: View {
    let title: String
    let confirmTitle: String
    let canConfirm: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
            content
                .onSubmit(confirm)
            HStack {
                Spacer()
                Button(L10n.string("common.cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(confirmTitle, action: confirm)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canConfirm)
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private func confirm() {
        guard canConfirm else { return }
        _ = onConfirm()
    }
}

/// The one alert for Stop, Close and Stop all, wherever they were asked for.
struct ConfirmationAlert: ViewModifier {
    let model: AppModel

    func body(content: Content) -> some View {
        content.alert(
            title,
            isPresented: Binding(
                get: { model.confirmation != nil },
                set: { if !$0 { model.dismissConfirmation() } }
            ),
            presenting: model.confirmation
        ) { confirmation in
            Button(confirmLabel(confirmation), role: .destructive) { model.confirm(confirmation) }
            Button(L10n.string("common.cancel"), role: .cancel) { model.dismissConfirmation() }
        } message: { confirmation in
            Text(message(confirmation))
        }
    }

    private var title: String {
        switch model.confirmation {
        case .stop: L10n.string("stop.title")
        case .close: L10n.string("close.title")
        case let .stopAll(tokens): L10n.plural("stopGroup.title", tokens.count)
        case nil: ""
        }
    }

    private func confirmLabel(_ confirmation: AppModel.Confirmation) -> String {
        switch confirmation {
        case .stop, .stopAll: L10n.string("stop.confirm")
        case .close: L10n.string("close.confirm")
        }
    }

    private func message(_ confirmation: AppModel.Confirmation) -> String {
        switch confirmation {
        case let .stop(token): L10n.format("stop.message", name(token))
        case let .close(token): L10n.format("close.message", name(token))
        case .stopAll: L10n.string("stopGroup.message")
        }
    }

    private func name(_ token: String) -> String {
        model.session(token).map(model.displayName(of:)) ?? ""
    }
}
