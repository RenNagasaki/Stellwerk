import StellwerkCore
import SwiftUI

/// What the terminal area of a session shows.
enum TerminalArea: Equatable {
    case terminal
    /// A restored row without a launch yet; never the launch problem area.
    case dormant(DormantPlaceholder)
    case launchProblem(String)
    case empty

    @MainActor
    static func of(_ session: SessionController, in model: AppModel) -> TerminalArea {
        if session.isDormant, let placeholder = DormantPlaceholder.of(session, in: model) {
            return .dormant(placeholder)
        }
        if session.terminalView != nil {
            return .terminal
        }
        return session.launchProblem.map { .launchProblem($0.text) } ?? .empty
    }
}

extension SessionController {
    /// The header badge needs a launch or a dormant row; a failed first launch shows its problem instead.
    var showsStatusBadge: Bool {
        terminalView != nil || isDormant
    }
}

/// The text and the one action in place of a dormant row's terminal.
struct DormantPlaceholder: Equatable {
    enum Action: Equatable {
        case resume
        case restart
        case continueNow

        var title: String {
            switch self {
            case .resume: L10n.string("session.resume")
            case .restart: L10n.string("session.restart")
            case .continueNow: L10n.string("limit.continueNow")
            }
        }

        var systemImage: String {
            switch self {
            case .resume, .continueNow: "play.fill"
            case .restart: "arrow.clockwise"
            }
        }
    }

    let message: String
    let hint: String?
    let action: Action?
    /// Names the pid when the last check found the row's Claude session running outside Stellwerk.
    let runningElsewhere: String?

    @MainActor
    static func of(_ session: SessionController, in model: AppModel) -> DormantPlaceholder? {
        guard let status = session.tracker?.dormant else { return nil }
        let message = switch status {
        case .paused: L10n.string("dormant.paused")
        case .limit: L10n.string("dormant.limit")
        case .ended: L10n.string("dormant.ended")
        }
        let action: Action? = if model.canContinueNow(session.token) {
            .continueNow
        } else {
            switch session.resumeAction {
            case .resume?: .resume
            case .restart?: .restart
            case nil: nil
            }
        }
        let hint: String? = switch action {
        case .resume?: L10n.string("dormant.resumeHint")
        case .restart?: L10n.string("dormant.restartHint")
        case .continueNow?: L10n.string("dormant.continueHint")
        case nil: nil
        }
        return DormantPlaceholder(
            message: message,
            hint: hint,
            action: action,
            runningElsewhere: model.runningElsewhere[session.token].map {
                L10n.format("history.runningElsewhere", Int($0))
            }
        )
    }

    @MainActor
    func perform(_ token: String, in model: AppModel) {
        switch action {
        case .resume?, .restart?: model.resume(token)
        case .continueNow?: model.continueNow(token)
        case nil: break
        }
    }
}

struct DormantPlaceholderView: View {
    let model: AppModel
    let token: String
    let placeholder: DormantPlaceholder

    var body: some View {
        VStack(spacing: 10) {
            Text(placeholder.message)
                .font(.system(size: 14, weight: .medium))
            if let hint = placeholder.hint {
                Text(hint)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondaryText)
            }
            if let note = placeholder.runningElsewhere {
                Text(note)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.waiting)
            }
            if let action = placeholder.action {
                Button {
                    placeholder.perform(token, in: model)
                } label: {
                    Label(action.title, systemImage: action.systemImage)
                }
                .buttonStyle(DesignButtonStyle())
                .padding(.top, 4)
            }
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
