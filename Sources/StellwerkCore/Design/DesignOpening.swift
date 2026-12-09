import Foundation

/// How a design view opens: its own window, or a tab in the main window's tab group.
public enum DesignOpening: String, CaseIterable, Codable, Sendable {
    case window
    case tab
}
