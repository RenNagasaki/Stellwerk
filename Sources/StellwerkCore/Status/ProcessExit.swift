import Foundation

public enum ProcessExit: Equatable, Sendable {
    case exited(Int32)
    /// The signal number is nil when the exit was reported by SwiftTerm, which does not pass it on.
    case signaled(Int32?)

    /// SwiftTerm's `LocalProcess` reaps the child itself and reports nil when a signal ended it.
    public init(swiftTermExitCode: Int32?) {
        if let code = swiftTermExitCode {
            self = .exited(code)
        } else {
            self = .signaled(nil)
        }
    }
}
