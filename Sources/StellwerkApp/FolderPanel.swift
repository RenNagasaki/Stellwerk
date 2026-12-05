import AppKit

@MainActor
protocol FolderPicking {
    /// The chosen folder, nil when the user cancels.
    func pickFolder() async -> URL?
}

/// Open panel for one folder, shown as a sheet on the main window when it is visible.
@MainActor
struct FolderPanel: FolderPicking {
    let windowIdentifier: NSUserInterfaceItemIdentifier

    func pickFolder() async -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = L10n.string("panel.prompt")
        panel.message = L10n.string("panel.message")

        let response: NSApplication.ModalResponse
        if let window = NSApp.windows.first(where: { $0.identifier == windowIdentifier && $0.isVisible }) {
            response = await panel.beginSheetModal(for: window)
        } else {
            response = panel.runModal()
        }
        return response == .OK ? panel.url : nil
    }
}
