import Foundation
import Observation
import StellwerkCore

/// State of the new project sheet: the folder browser, the chosen folder, its group and the start options.
/// Lives while the sheet is open; `AppModel` owns it.
@MainActor
@Observable
final class NewProjectModel {
    enum Listing: Equatable {
        case loading
        case loaded([FolderEntry])
        case unreadable
    }

    enum GroupOption: Hashable {
        /// The folder group the chosen folder lies in; kept, it is recorded as `unset`.
        case detected(GroupID)
        case group(GroupID)
        case noGroup
        case newGroup
    }

    struct Crumb: Equatable, Identifiable {
        let title: String
        let path: String

        var id: String { path }
    }

    private(set) var currentFolder: String
    private(set) var listing: Listing = .loading
    private(set) var selection: String?
    /// nil follows the default for the selected folder; set once the user picks a group.
    private var chosenGroup: GroupOption?
    var newGroupName = ""
    var sessionName = ""
    var openAs: AppModel.OpenAs = .tab
    private(set) var isStarting = false

    @ObservationIgnored private unowned let app: AppModel
    @ObservationIgnored private var listingGeneration = 0
    /// Listings that came back, applied or dropped as stale.
    @ObservationIgnored private(set) var finishedListings = 0
    @ObservationIgnored let homePath: String

    init(app: AppModel) {
        self.app = app
        homePath = ProjectPath.standardize(app.homeDirectory.path)
        currentFolder = homePath
        navigate(to: startFolder)
    }

    /// The main folder, else the last used folder, else the home folder; a missing one is skipped.
    var startFolder: String {
        let state = app.workspace.state
        for candidate in [state.settings.mainFolder, state.lastFolder].compactMap({ $0 }) {
            let path = ProjectPath.standardize(candidate)
            if app.folderLister.exists(URL(fileURLWithPath: path, isDirectory: true)) {
                return path
            }
        }
        return homePath
    }

    // MARK: Browsing

    /// Shows `path`'s subfolders; a listing that arrives after the next navigation is dropped.
    func navigate(to path: String, selecting selected: String? = nil) {
        let folder = ProjectPath.standardize(path)
        currentFolder = folder
        select(selected.map(ProjectPath.standardize))
        listing = .loading
        listingGeneration += 1
        let generation = listingGeneration
        let lister = app.folderLister
        let home = URL(fileURLWithPath: homePath, isDirectory: true)
        Task {
            let result: Listing
            do {
                result = .loaded(try await lister.listFolder(URL(fileURLWithPath: folder, isDirectory: true), home: home))
            } catch {
                result = .unreadable
            }
            finishedListings += 1
            guard generation == listingGeneration else { return }
            listing = result
        }
    }

    func select(_ path: String?) {
        selection = path
    }

    /// Double click: a plain folder is entered, a repo is only selected.
    func activate(_ entry: FolderEntry) {
        switch entry.kind {
        case .folder: navigate(to: entry.path)
        case .repo: select(entry.path)
        }
    }

    var parentFolder: String? {
        app.folderLister.parent(of: URL(fileURLWithPath: currentFolder, isDirectory: true))?.path
    }

    func goToParent() {
        if let parentFolder {
            navigate(to: parentFolder)
        }
    }

    /// From `~` inside the home folder, else from `/`.
    var breadcrumb: [Crumb] {
        let components = currentFolder.split(separator: "/").map(String.init)
        let homeComponents = homePath.split(separator: "/").map(String.init)
        var crumbs: [Crumb]
        var rest: ArraySlice<String>
        if components.starts(with: homeComponents) {
            crumbs = [Crumb(title: "~", path: homePath)]
            rest = components.dropFirst(homeComponents.count)
        } else {
            crumbs = [Crumb(title: "/", path: "/")]
            rest = components[...]
        }
        var path = crumbs[0].path
        for component in rest {
            path = path == "/" ? "/" + component : path + "/" + component
            crumbs.append(Crumb(title: component, path: path))
        }
        return crumbs
    }

    /// The name a folder goes by in "back to": `~` for the home folder.
    func displayName(of path: String) -> String {
        if path == homePath { return "~" }
        if path == "/" { return "/" }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    /// "Other folder...": the chosen folder becomes the current one and is selected.
    func chooseOtherFolder() async {
        guard let folder = await app.pickFolder(for: .project) else { return }
        let path = ProjectPath.standardize(folder.path)
        navigate(to: path, selecting: path)
    }

    /// The last three known projects.
    var recentProjects: [PlusMenuProject] {
        Array(app.plusMenuProjects.prefix(3))
    }

    /// A "Recent" chip: its parent folder is shown and the project selected.
    func openRecent(_ path: String) {
        let url = URL(fileURLWithPath: path, isDirectory: true)
        navigate(to: app.folderLister.parent(of: url)?.path ?? path, selecting: path)
    }

    /// Sessions open per standardized folder path.
    var openCounts: [String: Int] {
        app.openCountsByPath
    }

    // MARK: Group

    /// The folder group the selected folder lies in; only in folder group mode.
    var detectedGroup: SessionGroup? {
        guard let selection else { return nil }
        let state = app.workspace.state
        let id = ProjectGroups.resolve(path: selection, knownProjects: [], groups: state.groups, mode: state.settings.groupMode)
        return state.group(id)
    }

    /// Existing groups apart from the detected one, with their open session counts.
    var otherGroups: [(group: SessionGroup, openCount: Int)] {
        let detected = detectedGroup?.id
        return app.workspace.state.groups
            .filter { $0.id != detected }
            .map { ($0, app.sessions(in: .group($0.id)).count) }
    }

    /// The known project's group, else the detected group, else the selected session's group, else no group.
    var defaultGroup: GroupOption {
        let state = app.workspace.state
        let detected = detectedGroup?.id
        if let selection, let known = state.knownProject(at: selection) {
            switch known.group {
            case let .group(id) where state.group(id) != nil:
                return id == detected ? .detected(id) : .group(id)
            case .noGroup:
                return .noGroup
            default:
                break
            }
        }
        if let detected {
            return .detected(detected)
        }
        let selected = WorkspaceSelection.groupForNewSession(selected: app.selectedToken, membership: app.membership)
        if let group = state.group(selected) {
            return .group(group.id)
        }
        return .noGroup
    }

    /// The shown choice; a picked group that no longer fits (deleted, or no longer detected) falls back to the default.
    var groupOption: GroupOption {
        switch chosenGroup {
        case let .detected(id) where id == detectedGroup?.id: .detected(id)
        case let .group(id) where app.workspace.state.group(id) != nil && id != detectedGroup?.id: .group(id)
        case .noGroup: .noGroup
        case .newGroup: .newGroup
        default: defaultGroup
        }
    }

    func chooseGroup(_ option: GroupOption) {
        chosenGroup = option
    }

    /// The group name the footer shows.
    var groupTitle: String {
        switch groupOption {
        case let .detected(id), let .group(id): app.workspace.state.group(id)?.name ?? ""
        case .noGroup: L10n.string("newProject.noGroup")
        case .newGroup: trimmedNewGroupName.isEmpty ? L10n.string("newProject.newGroup") : trimmedNewGroupName
        }
    }

    private var trimmedNewGroupName: String {
        newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Start

    /// A folder panel is open on top of the sheet.
    var isPickingFolder: Bool {
        app.isPickingFolder
    }

    func cancel() {
        app.closeSheet()
    }

    var canStart: Bool {
        selection != nil && !isStarting && app.canStartSession
            && (groupOption != .newGroup || !trimmedNewGroupName.isEmpty)
    }

    /// Records the project with the shown group choice and starts the session; runs once per sheet.
    @discardableResult
    func start() -> String? {
        guard canStart, let path = selection else { return nil }
        isStarting = true
        let choice: ProjectGroupChoice
        switch groupOption {
        case .detected:
            choice = .unset
        case let .group(id):
            choice = .group(id)
        case .noGroup:
            choice = .noGroup
        case .newGroup:
            guard let id = app.addGroup(named: trimmedNewGroupName) else {
                isStarting = false
                return nil
            }
            choice = .group(id)
        }
        let token = app.startProject(
            at: URL(fileURLWithPath: path, isDirectory: true), choice: choice, userName: sessionName, openAs: openAs
        )
        guard token != nil else {
            isStarting = false
            return nil
        }
        app.closeSheet()
        return token
    }
}
