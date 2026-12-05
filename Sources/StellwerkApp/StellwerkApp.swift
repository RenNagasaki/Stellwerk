import SwiftUI

@main
struct StellwerkApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {}
            CommandGroup(replacing: .newItem) {
                NewSessionMenuItem(model: appDelegate.model)
            }
        }
    }
}

private struct NewSessionMenuItem: View {
    let model: AppModel

    var body: some View {
        Button(L10n.string("menu.newSession")) {
            model.chooseFolder()
        }
        .keyboardShortcut("n")
        .disabled(!model.canStartNewSession)
    }
}
