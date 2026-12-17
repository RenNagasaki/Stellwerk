import AppKit
import StellwerkCore

/// What a drag over a session terminal inserts: the shell-escaped paths of its file URLs, or nil when the terminal
/// refuses the drag (no file URL, nothing insertable, or the session's process does not run).
enum TerminalDrop {
    static func text(from pasteboard: NSPasteboard, isLive: Bool) -> String? {
        guard isLive else { return nil }
        let urls = pasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        return DroppedPaths.text(for: urls.map(\.path))
    }
}
