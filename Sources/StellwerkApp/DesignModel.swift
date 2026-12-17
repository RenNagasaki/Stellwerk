import Foundation
import StellwerkCore

/// Whether a session's design can be shown, and if not, why.
enum DesignAvailability: Equatable {
    case available(DesignLinkLocation)
    case locating
    case refused
    case gitTooOld
    case gitUnavailable

    /// The link folder of a located session folder; no new git call.
    static func of(folder: String, located: GitLocateResult?, gitEntryAbove: () -> Bool) -> DesignAvailability {
        guard let located else { return .locating }
        let isUnavailable = if case .gitUnavailable = located { true } else { false }
        if let location = DesignLink.location(
            folder: folder, located: located, gitEntryAbove: isUnavailable && gitEntryAbove()
        ) {
            return .available(location)
        }
        switch located {
        case .refused: return .refused
        case .gitTooOld: return .gitTooOld
        default: return .gitUnavailable
        }
    }

    var location: DesignLinkLocation? {
        if case let .available(location) = self { return location }
        return nil
    }

    /// Why the Design button is disabled; nil while it can show the design.
    var reason: String? {
        switch self {
        case .available: nil
        case .locating: L10n.string("design.unavailable.locating")
        case .refused: L10n.string("design.unavailable.refused")
        case .gitTooOld: L10n.string("design.unavailable.gitTooOld")
        case .gitUnavailable: L10n.string("design.unavailable.gitUnavailable")
        }
    }
}

enum DesignDataRemoval: Equatable {
    case removed
    case failed
}

extension AppModel {
    func designAvailability(of token: String) -> DesignAvailability {
        guard let session = session(token) else { return .locating }
        let folder = session.folder.path
        return DesignAvailability.of(folder: folder, located: session.gitLocation) {
            Self.hasGitEntry(above: folder)
        }
    }

    func canShowDesign(_ token: String) -> Bool {
        !isModalActive && !isRemovingDesignData && designAvailability(of: token).location != nil
    }

    /// Cmd+Shift+D: the selected session, while no sheet is open and no removal runs.
    var canShowSelectedDesign: Bool {
        guard let selectedToken, mainScreen == .sessions else { return false }
        return canShowDesign(selectedToken)
    }

    func showSelectedDesign() {
        guard canShowSelectedDesign, let selectedToken else { return }
        openDesign(selectedToken)
    }

    func openDesign(_ token: String) {
        guard canShowDesign(token), let location = designAvailability(of: token).location else { return }
        let folderName = (location.root as NSString).lastPathComponent
        designPresenter.show(
            location,
            title: L10n.format("design.windowTitle", folderName),
            opening: workspace.state.settings.designOpening
        )
    }

    /// A design window or tab is key; the main window's session switching is off meanwhile.
    var isDesignKey: Bool {
        designPresenter.keyLocation != nil
    }

    /// Next and Previous Session (Cmd+Shift+] and [); a key design leaves the keys to AppKit's tab switching.
    var canSwitchSessions: Bool {
        !sessions.isEmpty && !isDesignKey
    }

    func reloadDesign() {
        designPresenter.reloadKey()
    }

    func openDesignInBrowser() {
        designPresenter.openKeyInBrowser()
    }

    /// Closes every design window, waits for the web views to be released, then removes the data store.
    func removeDesignData() async {
        guard !isRemovingDesignData else { return }
        isRemovingDesignData = true
        designDataRemoval = nil
        let released = await designPresenter.closeAll()
        let removed = released ? await designDataRemover.remove() : false
        designDataRemoval = removed ? .removed : .failed
        isRemovingDesignData = false
    }

    func raiseMainWindow() {
        designPresenter.raiseMainWindow()
    }
}
