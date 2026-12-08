import Observation
import StellwerkCore
import SwiftUI

/// The "Move into own worktree" sheet: the name, the plan it gives, Create and its outcome.
@MainActor
@Observable
final class WorktreeMoveModel {
    let token: String
    var name: String {
        didSet { replan() }
    }
    private(set) var plan: Result<WorktreePlan, WorktreeMoveFailure>?
    private(set) var isCreating = false
    private(set) var failure: WorktreeMoveFailure?

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var planTask: Task<Void, Never>?

    init(app: AppModel, token: String, name: String) {
        self.app = app
        self.token = token
        self.name = name
        replan()
    }

    var canCreate: Bool {
        guard !isCreating, case .success? = plan else { return false }
        return app?.worktreeAvailability(of: token) == .available
    }

    func create() async {
        guard canCreate, let app else { return }
        isCreating = true
        failure = nil
        let result = await app.moveToWorktree(token, name: name)
        isCreating = false
        if case let .failure(failure) = result {
            self.failure = failure
            replan()
        }
    }

    private func replan() {
        planTask?.cancel()
        let name = name
        let token = token
        planTask = Task { [weak self] in
            guard let app = self?.app else { return }
            let result = await app.planWorktree(token, name: name)
            guard !Task.isCancelled else { return }
            self?.plan = result
        }
    }
}

struct WorktreeSheet: View {
    let app: AppModel
    @Bindable var model: WorktreeMoveModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.string("worktree.title"))
                .font(.system(size: 15, weight: .semibold))
            TextField(L10n.string("worktree.name"), text: $model.name)
                .textFieldStyle(.roundedBorder)
                .disabled(model.isCreating)
            planDetails
            if let folder = app.session(model.token)?.repoLocation?.toplevel {
                note(L10n.format("worktree.uncommitted", PathDisplay.abbreviate(folder, home: app.homeDirectory.path)))
            }
            note(L10n.string("worktree.ignored"))
            if let failure = model.failure {
                Text(failure.text)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.error)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if model.isCreating {
                    ProgressView().controlSize(.small)
                    Text(L10n.string("worktree.creating"))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                Button(L10n.string("common.cancel"), action: app.closeSheet)
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.isCreating)
                Button(L10n.string("worktree.create")) {
                    Task { await model.create() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canCreate)
            }
        }
        .padding(20)
        .frame(width: 520)
        .interactiveDismissDisabled(model.isCreating)
    }

    @ViewBuilder
    private var planDetails: some View {
        switch model.plan {
        case let .success(plan)?:
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text(L10n.string("worktree.path")).foregroundStyle(Theme.secondaryText)
                    Text(PathDisplay.abbreviate(plan.path, home: app.homeDirectory.path))
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                }
                GridRow {
                    Text(L10n.string("worktree.branch")).foregroundStyle(Theme.secondaryText)
                    Text(plan.branch)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
            .font(.system(size: 12))
        case let .failure(failure)?:
            Text(failure.text)
                .font(.system(size: 12))
                .foregroundStyle(Theme.error)
                .fixedSize(horizontal: false, vertical: true)
        case nil:
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel(L10n.string("worktree.checking"))
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension WorktreeMoveFailure {
    @MainActor
    var text: String {
        switch self {
        case .notAvailable:
            return L10n.string("worktree.error.notAvailable")
        case .gitUnavailable:
            return L10n.string("changes.problem.gitMissing")
        case let .gitTooOld(version):
            return L10n.format("changes.problem.tooOld", version)
        case let .plan(error):
            switch error {
            case .stellwerkBranchExists: return L10n.string("worktree.error.stellwerkBranch")
            case .repoRootIsHomeOrRoot: return L10n.string("worktree.error.homeOrRoot")
            case .noCommit: return L10n.string("worktree.error.noCommit")
            case .noFreeName: return L10n.string("worktree.error.noFreeName")
            }
        case let .create(failure):
            var lines = [failure.message.map { L10n.format("worktree.failed", $0) } ?? L10n.string("worktree.failedNoMessage")]
            if let branch = failure.branchLeftBehind {
                lines.append(L10n.format("worktree.leftBranch", branch))
            }
            if let folder = failure.folderLeftBehind {
                lines.append(L10n.format("worktree.leftFolder", folder))
            }
            return lines.joined(separator: "\n")
        case let .sessionClosed(plan):
            return L10n.format("worktree.sessionClosed", plan.path, plan.branch)
        }
    }
}
