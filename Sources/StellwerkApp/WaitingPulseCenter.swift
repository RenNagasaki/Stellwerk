import Foundation
import Observation
import StellwerkCore
import SwiftUI

/// Drives the frame pulse of waiting sessions (`WaitingPulse`): keeps each session's current wait and what the
/// selection did in it, and steps the lit phase of every running burst with one loop on the injected sleep.
/// Nothing is persisted; after a restart no session waits.
@MainActor
@Observable
final class WaitingPulseCenter {
    struct Dependencies {
        let clock: @MainActor () -> Date
        let sleep: ActivityProbeService.Sleep
        let settings: @MainActor () -> WaitingPulseSettings
        /// The start of the current wait of every waiting session, by session token.
        let waiting: @MainActor () -> [String: Date]
        let selected: @MainActor () -> String?
    }

    private(set) var lit: Set<String> = []
    private(set) var attention: Set<String> = []
    /// Bursts started in the session's current wait.
    private(set) var burstCounts: [String: Int] = [:]

    @ObservationIgnored private let dependencies: Dependencies
    @ObservationIgnored private var episodes: [String: WaitingPulseEpisode] = [:]
    @ObservationIgnored private var lastBurstStart: [String: Date] = [:]
    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var isShutDown = false
    /// The clock time of the last applied state, so a test knows the loop caught up with its clock.
    @ObservationIgnored private(set) var evaluatedAt: Date?

    init(_ dependencies: Dependencies) {
        self.dependencies = dependencies
    }

    var isLooping: Bool { loopTask != nil }

    func isLit(_ token: String) -> Bool { lit.contains(token) }

    func showsFrame(_ token: String) -> Bool { attention.contains(token) }

    func burstCount(_ token: String) -> Int { burstCounts[token, default: 0] }

    func selectionChanged(from old: String?, to new: String?) {
        guard old != new else { return }
        let now = dependencies.clock()
        if let old, episodes[old] != nil {
            episodes[old]?.lastDeselection = now
        }
        if let new, episodes[new] != nil {
            episodes[new]?.wasSelected = true
        }
        refresh()
    }

    /// Status, launch or settings changed: takes in new waits, drops ended ones and plans again.
    func refresh() {
        guard !isShutDown else { return }
        let waiting = dependencies.waiting()
        let selected = dependencies.selected()
        for token in episodes.keys where waiting[token] == nil {
            forget(token)
        }
        for (token, since) in waiting where episodes[token]?.waitingSince != since {
            forget(token)
            episodes[token] = WaitingPulseEpisode(waitingSince: since, wasSelected: selected == token)
        }
        reschedule()
    }

    /// A new launch of the session: its old wait is over.
    func relaunched(_ token: String) {
        forget(token)
        refresh()
    }

    func closed(_ token: String) {
        forget(token)
        reschedule()
    }

    func shutdown() {
        isShutDown = true
        loopTask?.cancel()
        loopTask = nil
    }

    private func forget(_ token: String) {
        episodes[token] = nil
        lastBurstStart[token] = nil
        burstCounts[token] = nil
        lit.remove(token)
        attention.remove(token)
    }

    private func reschedule() {
        loopTask?.cancel()
        loopTask = nil
        guard !isShutDown, let first = evaluate() else { return }
        let sleep = dependencies.sleep
        loopTask = Task { [weak self] in
            var next = first
            while !Task.isCancelled {
                guard let self else { return }
                let wait = max(0, next.timeIntervalSince(self.dependencies.clock()))
                await sleep(.milliseconds(Int((wait * 1000).rounded(.up))))
                guard !Task.isCancelled, let after = self.evaluate() else { break }
                next = after
            }
            if !Task.isCancelled { self?.loopTask = nil }
        }
    }

    /// Applies the state at the current time and returns when it changes next.
    private func evaluate() -> Date? {
        let now = dependencies.clock()
        evaluatedAt = now
        let settings = dependencies.settings()
        let selected = dependencies.selected()
        var nextChange: Date?
        for (token, episode) in episodes {
            let state = WaitingPulse.state(settings: settings, episode: episode, selected: selected == token, now: now)
            update(&lit, token, state.lit)
            update(&attention, token, state.attention)
            if let start = state.burstStart, lastBurstStart[token] != start {
                lastBurstStart[token] = start
                burstCounts[token, default: 0] += 1
            }
            if let change = state.nextChange {
                nextChange = min(nextChange ?? change, change)
            }
        }
        return nextChange
    }

    private func update(_ set: inout Set<String>, _ token: String, _ member: Bool) {
        if member, !set.contains(token) {
            set.insert(token)
        } else if !member, set.contains(token) {
            set.remove(token)
        }
    }
}

extension View {
    /// The waiting colour frame of a tab or pane: pulses with the center's bursts, static under Reduce Motion.
    /// The selected session's own accent frame stays; this one is never drawn for it.
    func waitingPulseFrame(_ center: WaitingPulseCenter, token: String, selected: Bool) -> some View {
        modifier(WaitingPulseFrame(center: center, token: token, selected: selected))
    }
}

private struct WaitingPulseFrame: ViewModifier {
    let center: WaitingPulseCenter
    let token: String
    let selected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let lit = center.isLit(token)
        let shown = !selected && (reduceMotion ? center.showsFrame(token) : lit)
        content.overlay {
            Rectangle()
                .strokeBorder(Theme.waiting, lineWidth: 2)
                .opacity(shown ? 1 : 0)
                .motionAnimation(.easeInOut(duration: WaitingPulse.halfStep), value: lit)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
