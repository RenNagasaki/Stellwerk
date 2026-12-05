import StellwerkCore
import SwiftUI

/// Label, colour and dot shape of a session status, after the status markers of the design canvas.
struct StatusPresentation {
    enum DotStyle {
        case filled
        case halo
        case ring
        case square
    }

    let label: String
    let detail: String?
    let color: Color
    let dot: DotStyle

    init(status: SessionStatus, now: Date) {
        switch status {
        case .running:
            self.init(L10n.string("status.running"), color: Theme.accent, dot: .filled)
        case let .waiting(reason):
            self.init(Self.waitingLabel(reason), color: Theme.waiting, dot: .halo)
        case .done:
            self.init(L10n.string("status.done"), color: Theme.done, dot: .ring)
        case .paused:
            self.init(L10n.string("status.paused"), color: Theme.secondaryText, dot: .ring)
        case let .error(failure):
            self.init(Self.errorLabel(failure), detail: Self.errorDetail(failure), color: Theme.error, dot: .square)
        case let .limit(resetsAt):
            let label = resetsAt.map {
                L10n.format(
                    "status.limit.until",
                    HeaderMetrics.resetTime($0, now: now, locale: .current, timeZone: .current)
                )
            }
            self.init(label ?? L10n.string("status.limit"), color: Theme.waiting, dot: .filled)
        }
    }

    private init(_ label: String, detail: String? = nil, color: Color, dot: DotStyle) {
        self.label = label
        self.detail = detail
        self.color = color
        self.dot = dot
    }

    private static func waitingLabel(_ reason: WaitReason) -> String {
        switch reason {
        case let .permission(tool?): L10n.format("status.waiting.permissionTool", tool)
        case .permission(nil): L10n.string("status.waiting.permission")
        case .question: L10n.string("status.waiting.question")
        case .elicitation: L10n.string("status.waiting.elicitation")
        }
    }

    private static func errorLabel(_ failure: SessionFailure) -> String {
        switch failure {
        case let .stopFailure(reason, _):
            switch reason {
            case .authenticationFailed: L10n.string("status.error.authentication")
            case .billingError: L10n.string("status.error.billing")
            case .serverError: L10n.string("status.error.server")
            case .rateLimit: L10n.string("status.limit")
            case let .other(raw): L10n.format("status.error.other", raw)
            }
        case let .exited(code): L10n.format("status.error.exited", Int(code))
        case let .signaled(signal?): L10n.format("status.error.signal", Int(signal))
        case .signaled(nil): L10n.string("status.error.signaled")
        }
    }

    private static func errorDetail(_ failure: SessionFailure) -> String? {
        if case let .stopFailure(_, details) = failure {
            return details
        }
        return nil
    }
}
