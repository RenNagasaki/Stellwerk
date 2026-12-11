import Foundation

/// Why a launch's process ended, as far as Stellwerk asked for it.
public enum EndCause: Equatable, Sendable {
    case stop
    case pause
    case relaunch
    /// Not requested by Stellwerk: the user ended Claude Code, or it exited or crashed on its own.
    case process
}
