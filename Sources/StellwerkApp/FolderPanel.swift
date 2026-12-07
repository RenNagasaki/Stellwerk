import AppKit

/// What a folder panel is opened for; it only changes the panel's message.
enum FolderPickPurpose: Equatable {
    case project
    case mainFolder
    case independentRoot
}

@MainActor
protocol FolderPicking {
    /// The chosen folder, nil when the user cancels.
    func pickFolder(for purpose: FolderPickPurpose) async -> URL?
}

/// Open panel for one folder, shown as a sheet on the main window when it is visible.
@MainActor
struct FolderPanel: FolderPicking {
    let windowIdentifier: NSUserInterfaceItemIdentifier

    func pickFolder(for purpose: FolderPickPurpose) async -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = L10n.string("panel.choose")
        panel.message = switch purpose {
        case .project: L10n.string("panel.projectMessage")
        case .mainFolder: L10n.string("panel.mainFolderMessage")
        case .independentRoot: L10n.string("panel.independentRootMessage")
        }

        // From the settings or new project sheet the panel goes on top of that sheet.
        let response: NSApplication.ModalResponse
        if let window = NSApp.windows.first(where: { $0.identifier == windowIdentifier && $0.isVisible }) {
            response = await panel.beginSheetModal(for: window.attachedSheet ?? window)
        } else {
            response = panel.runModal()
        }
        return response == .OK ? panel.url : nil
    }
}
