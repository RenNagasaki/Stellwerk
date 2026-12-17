import AppKit
import StellwerkCore

/// The system colour panel bound to one group. A drag's changes are coalesced per run loop turn; a click into
/// another Stellwerk window, the panel closing or the group disappearing ends the binding.
@MainActor
final class GroupColorPanel: NSObject {
    private let colorOf: @MainActor (GroupID) -> GroupColor?
    private let apply: @MainActor (GroupColor, GroupID) -> Void
    private(set) var boundGroup: GroupID?
    private var pending: UInt32?
    private var flushScheduled = false
    private var isPanelTarget = false
    private var closeObserver: NSObjectProtocol?
    private var clickMonitor: Any?

    init(
        colorOf: @escaping @MainActor (GroupID) -> GroupColor?,
        apply: @escaping @MainActor (GroupColor, GroupID) -> Void
    ) {
        self.colorOf = colorOf
        self.apply = apply
    }

    func open(for id: GroupID) {
        guard let current = colorOf(id) else { return }
        bind(to: id)
        let panel = NSColorPanel.shared
        // Setting the colour may send the action; detached first so it cannot reach the previous group.
        panel.setTarget(nil)
        panel.setAction(nil)
        panel.showsAlpha = false
        panel.isContinuous = true
        panel.color = NSColor(hex: current.rgb)
        panel.setTarget(self)
        panel.setAction(#selector(panelColorChanged(_:)))
        isPanelTarget = true
        observeClose(of: panel)
        watchClicks()
        panel.orderFront(nil)
    }

    func bind(to id: GroupID) {
        boundGroup = id
        pending = nil
    }

    func unbind() {
        boundGroup = nil
        pending = nil
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
        if isPanelTarget {
            isPanelTarget = false
            NSColorPanel.shared.setTarget(nil)
            NSColorPanel.shared.setAction(nil)
            NSColorPanel.shared.close()
        }
    }

    /// A pending colour is applied before the panel goes, so the last drag step is not lost.
    func noteMouseDown(in window: NSWindow?, panel: NSWindow?) {
        guard boundGroup != nil, window == nil || window !== panel else { return }
        flush()
        unbind()
    }

    /// Keeps the colour as the pending one; colours without an sRGB form are ignored.
    func colorChanged(_ color: NSColor) {
        guard boundGroup != nil, let rgb = Self.rgb(of: color) else { return }
        pending = rgb
        guard !flushScheduled else { return }
        flushScheduled = true
        Task { @MainActor [weak self] in self?.flush() }
    }

    func flush() {
        flushScheduled = false
        guard let rgb = pending, let id = boundGroup else { return }
        pending = nil
        guard colorOf(id) != nil else {
            unbind()
            return
        }
        apply(GroupColor(rgb: rgb), id)
    }

    static func rgb(of color: NSColor) -> UInt32? {
        guard let srgb = color.usingColorSpace(.sRGB) else { return nil }
        let channels = [srgb.redComponent, srgb.greenComponent, srgb.blueComponent].map { component in
            UInt32((min(max(Double(component), 0), 1) * 255).rounded())
        }
        return (channels[0] << 16) | (channels[1] << 8) | channels[2]
    }

    @objc private func panelColorChanged(_ sender: NSColorPanel) {
        colorChanged(sender.color)
    }

    private func watchClicks() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.noteMouseDown(in: event.window, panel: NSColorPanel.shared) }
            return event
        }
    }

    private func observeClose(of panel: NSColorPanel) {
        guard closeObserver == nil else { return }
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.unbind() }
        }
    }
}
