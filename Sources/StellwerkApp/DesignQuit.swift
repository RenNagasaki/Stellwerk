import Foundation

/// Closing the main window quits the app; design windows never keep it alive and close before the model shuts
/// down. The confirmation is asked once for a close and the quit it starts.
@MainActor
final class DesignQuit {
    private let confirm: @MainActor () -> Bool
    private let terminate: @MainActor () -> Void
    private let presenter: DesignWindowPresenting
    private var confirmed = false

    init(
        confirm: @escaping @MainActor () -> Bool,
        terminate: @escaping @MainActor () -> Void,
        presenter: DesignWindowPresenting
    ) {
        self.confirm = confirm
        self.terminate = terminate
        self.presenter = presenter
    }

    /// The main window's `windowShouldClose`: a confirmed close quits; the window itself closes with the app.
    func mainWindowShouldClose() -> Bool {
        if shouldTerminate() {
            terminate()
        }
        return false
    }

    /// `applicationShouldTerminate`: closes the design windows once the user agreed.
    func shouldTerminate() -> Bool {
        if !confirmed {
            confirmed = confirm()
        }
        guard confirmed else { return false }
        presenter.closeAllNow()
        return true
    }
}
