import AppKit
import SwiftTerm
import SwiftUI

/// SwiftTerm view that reports once when it first has a window and a non-empty size, so the PTY starts with the
/// real column and row count. Dropped files are pasted as shell-escaped paths, like Terminal.app does.
final class SessionTerminalView: LocalProcessTerminalView {
    static let detachedStartDelay: Duration = .seconds(1)
    static let detachedColumns = 120
    static let detachedRows = 32

    private let onReady: @MainActor () -> Void
    private var reportedReady = false
    private(set) var appliedBackground = Theme.Hex.background
    /// Read at every drag callback, so a session that ended without a redraw refuses the drop.
    var isLive: @MainActor () -> Bool = { false }
    var onDrop: (@MainActor () -> Void)?

    init(processDelegate: LocalProcessTerminalViewDelegate, onReady: @escaping @MainActor () -> Void) {
        self.onReady = onReady
        super.init(frame: .zero)
        self.processDelegate = processDelegate
        font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        nativeBackgroundColor = Theme.backgroundNS
        nativeForegroundColor = Theme.textNS
        caretColor = Theme.accentNS
        registerForDraggedTypes([.fileURL])
        // A session that is never shown (or shown too late) must still start; the next layout resizes it.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.detachedStartDelay)
            self?.startDetachedIfNeeded()
        }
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

    /// Setting SwiftTerm's background redraws the whole terminal, so an unchanged value is not set again.
    func applyBackground(_ rgb: UInt32) {
        guard rgb != appliedBackground else { return }
        appliedBackground = rgb
        nativeBackgroundColor = NSColor(hex: rgb)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        dragOperation(for: sender.draggingPasteboard)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        dragOperation(for: sender.draggingPasteboard)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        performDrop(from: sender.draggingPasteboard)
    }

    /// Pastes through SwiftTerm, which brackets and sanitizes the text, so it never reads as typed keys.
    func performDrop(from pasteboard: NSPasteboard) -> Bool {
        guard let text = TerminalDrop.text(from: pasteboard, isLive: isLive()) else { return false }
        pasteText(text)
        onDrop?()
        window?.makeFirstResponder(self)
        return true
    }

    private func dragOperation(for pasteboard: NSPasteboard) -> NSDragOperation {
        TerminalDrop.text(from: pasteboard, isLive: isLive()) == nil ? [] : .copy
    }

    private func reportReadyIfLaidOut() {
        guard !reportedReady, window != nil, bounds.width > 0, bounds.height > 0 else { return }
        reportedReady = true
        Task { @MainActor [onReady] in onReady() }
    }

    private func startDetachedIfNeeded() {
        guard !reportedReady, window == nil else { return }
        reportedReady = true
        resize(cols: Self.detachedColumns, rows: Self.detachedRows)
        onReady()
    }
}

/// One placement of a session's terminal. The terminal view lives in at most one host at a time: a host adopts it
/// on make and update, and gives it up on dismantle only while it is still its own subview.
/// The terminal takes the keyboard focus when placed or newly selected, unless `mayTakeFocus` is false (a sidebar
/// row keeps it). `onActivate` reports a click into the terminal. A change of `focusRequest` gives the selected
/// terminal the focus (Move Focus to Terminal). VoiceOver reads the host as `label` with the status as `value`.
/// `background` is the terminal's surface colour (the group tint). `isLive` says whether the session's process runs;
/// a file drop is refused otherwise and reports through `onActivate` like a click.
struct TerminalHost: NSViewRepresentable {
    let terminalView: SessionTerminalView
    var background = Theme.Hex.background
    var isSelected = true
    var mayTakeFocus = true
    var focusRequest = 0
    var label = ""
    var value = ""
    var isLive: @MainActor () -> Bool = { false }
    var onActivate: (@MainActor () -> Void)?

    func makeNSView(context: Context) -> TerminalHostView {
        let host = TerminalHostView()
        configure(host)
        host.attach(terminalView)
        return host
    }

    func updateNSView(_ host: TerminalHostView, context: Context) {
        configure(host)
        host.attach(terminalView)
    }

    private func configure(_ host: TerminalHostView) {
        terminalView.applyBackground(background)
        host.configure(
            isSelected: isSelected, mayTakeFocus: mayTakeFocus, focusRequest: focusRequest, isLive: isLive,
            onActivate: onActivate
        )
        host.setAccessibilityLabel(label)
        host.setAccessibilityValue(value)
    }

    static func dismantleNSView(_ host: TerminalHostView, coordinator: ()) {
        host.detach()
    }
}

final class TerminalHostView: NSView {
    private weak var terminalView: SessionTerminalView?
    private var isSelected = false
    private var mayTakeFocus = true
    private var onActivate: (@MainActor () -> Void)?
    private var isLive: @MainActor () -> Bool = { false }
    private var mouseMonitor: Any?
    private var focusRequest: Int?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    required init?(coder: NSCoder) {
        nil
    }

    func configure(
        isSelected: Bool,
        mayTakeFocus: Bool,
        focusRequest: Int,
        isLive: @escaping @MainActor () -> Bool,
        onActivate: (@MainActor () -> Void)?
    ) {
        let newlySelected = isSelected && !self.isSelected
        let requested = self.focusRequest.map { $0 != focusRequest } ?? false
        self.isSelected = isSelected
        self.mayTakeFocus = mayTakeFocus
        self.focusRequest = focusRequest
        self.onActivate = onActivate
        self.isLive = isLive
        wireDrop()
        if newlySelected {
            focusTerminal()
        }
        if requested {
            // After this update pass, so a sidebar focus cleared in the same pass cannot take it back.
            Task { @MainActor [weak self] in self?.focusTerminal() }
        }
    }

    func attach(_ view: SessionTerminalView) {
        terminalView = view
        wireDrop()
        guard view.superview !== self else { return }
        view.removeFromSuperview()
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        addSubview(view)
        focusTerminal()
    }

    func detach() {
        if let terminalView, terminalView.superview === self {
            terminalView.removeFromSuperview()
        }
        terminalView = nil
    }

    private func wireDrop() {
        guard let terminalView else { return }
        terminalView.isLive = isLive
        terminalView.onDrop = onActivate
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateMouseMonitor()
        focusTerminal()
    }

    private func focusTerminal() {
        guard isSelected, mayTakeFocus, let window, let terminalView, terminalView.superview === self else { return }
        window.makeFirstResponder(terminalView)
    }

    /// SwiftTerm handles its own mouse events, so a click into the terminal is seen through a passive monitor.
    private func updateMouseMonitor() {
        if window != nil, mouseMonitor == nil {
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                MainActor.assumeIsolated { self?.noteClick(event) }
                return event
            }
        } else if window == nil, let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
    }

    private func noteClick(_ event: NSEvent) {
        guard let onActivate, let window, event.window === window,
              let hit = window.contentView?.hitTest(event.locationInWindow), hit.isDescendant(of: self)
        else { return }
        onActivate()
    }
}
