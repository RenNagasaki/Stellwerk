import AppKit
import SwiftTerm
import SwiftUI

/// SwiftTerm view that reports once when it first has a window and a non-empty size, so the PTY starts with the
/// real column and row count.
final class SessionTerminalView: LocalProcessTerminalView {
    private let onReady: @MainActor () -> Void
    private var reportedReady = false

    init(processDelegate: LocalProcessTerminalViewDelegate, onReady: @escaping @MainActor () -> Void) {
        self.onReady = onReady
        super.init(frame: .zero)
        self.processDelegate = processDelegate
        font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        nativeBackgroundColor = Theme.backgroundNS
        nativeForegroundColor = Theme.textNS
        caretColor = Theme.accentNS
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        reportReadyIfLaidOut()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        reportReadyIfLaidOut()
    }

    private func reportReadyIfLaidOut() {
        guard !reportedReady, window != nil, bounds.width > 0, bounds.height > 0 else { return }
        reportedReady = true
        Task { @MainActor [onReady] in onReady() }
    }
}

struct TerminalContainer: NSViewRepresentable {
    let terminalView: SessionTerminalView

    func makeNSView(context: Context) -> SessionTerminalView {
        terminalView
    }

    func updateNSView(_ nsView: SessionTerminalView, context: Context) {}
}
