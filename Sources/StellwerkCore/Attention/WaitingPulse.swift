import Foundation

public enum WaitingPulseMode: String, CaseIterable, Codable, Sendable {
    case off
    /// One burst when the wait starts (or, with `pulseAgain`, when the session is deselected).
    case once
    /// A burst every `WaitingPulseSettings.interval` from that start.
    case repeating
}

public enum WaitingPulseInterval: Int, CaseIterable, Codable, Sendable {
    case five = 5
    case ten = 10
    case thirty = 30

    public var seconds: TimeInterval { TimeInterval(rawValue) }
}

/// What selecting a waiting session means for the rest of its wait.
public enum WaitingPulseAfterSelection: String, CaseIterable, Codable, Sendable {
    /// Seen: no pulsing until the session's next wait.
    case acknowledge
    /// Pulsing starts again with a burst when the still waiting session is deselected.
    case pulseAgain
}

/// How the tab and pane frame of a waiting session draw attention.
public struct WaitingPulseSettings: Equatable, Sendable {
    public var mode: WaitingPulseMode
    public var interval: WaitingPulseInterval
    public var afterSelection: WaitingPulseAfterSelection

    public init(
        mode: WaitingPulseMode = .repeating,
        interval: WaitingPulseInterval = .ten,
        afterSelection: WaitingPulseAfterSelection = .acknowledge
    ) {
        self.mode = mode
        self.interval = interval
        self.afterSelection = afterSelection
    }
}

extension WaitingPulseSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case mode, interval, afterSelection
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = WaitingPulseSettings()
        self.init(
            mode: c.decodeLenient(WaitingPulseMode.self, forKey: .mode, default: defaults.mode),
            interval: (try? c.decodeIfPresent(Int.self, forKey: .interval)).flatMap(WaitingPulseInterval.init(rawValue:))
                ?? defaults.interval,
            afterSelection: c.decodeLenient(
                WaitingPulseAfterSelection.self, forKey: .afterSelection, default: defaults.afterSelection
            )
        )
    }
}

/// One wait of a session (one `waitingSince`) and what the selection did during it.
public struct WaitingPulseEpisode: Equatable, Sendable {
    public let waitingSince: Date
    /// The session was selected at some point of this wait, its start included.
    public var wasSelected: Bool
    /// The last time the session stopped being selected during this wait.
    public var lastDeselection: Date?

    public init(waitingSince: Date, wasSelected: Bool = false, lastDeselection: Date? = nil) {
        self.waitingSince = waitingSince
        self.wasSelected = wasSelected
        self.lastDeselection = lastDeselection
    }
}

/// When the frame of a waiting session pulses. A burst is `pulses` on/off pulses of `halfStep` each; bursts start
/// at the anchor (the wait start, or the last deselection with `pulseAgain`) and, when repeating, every interval.
public enum WaitingPulse {
    public static let pulses = 3
    public static let halfStep: TimeInterval = 1.0 / 3.0
    public static var burstLength: TimeInterval { Double(pulses * 2) * halfStep }

    public struct State: Equatable, Sendable {
        /// The session still asks for attention: drives the static frame under Reduce Motion.
        public let attention: Bool
        /// The start of the burst running at the given time; nil between bursts.
        public let burstStart: Date?
        /// The frame is lit in the running burst.
        public let lit: Bool
        /// The next time the state changes on its own; nil when it never does.
        public let nextChange: Date?

        public static let none = State(attention: false, burstStart: nil, lit: false, nextChange: nil)
    }

    public static func state(
        settings: WaitingPulseSettings,
        episode: WaitingPulseEpisode,
        selected: Bool,
        now: Date
    ) -> State {
        guard settings.mode != .off, !selected, let anchor = anchor(settings: settings, episode: episode) else {
            return .none
        }
        guard now >= anchor else {
            return State(attention: true, burstStart: nil, lit: false, nextChange: anchor)
        }
        let elapsed = now.timeIntervalSince(anchor)
        let index: Int
        switch settings.mode {
        case .once: index = 0
        case .repeating: index = Int((elapsed / settings.interval.seconds).rounded(.down))
        case .off: return .none
        }
        let burstStart = anchor.addingTimeInterval(Double(index) * settings.interval.seconds)
        let intoBurst = now.timeIntervalSince(burstStart)
        if intoBurst < burstLength {
            let step = min(Int((intoBurst / halfStep).rounded(.down)), pulses * 2 - 1)
            return State(
                attention: true,
                burstStart: burstStart,
                lit: step.isMultiple(of: 2),
                nextChange: burstStart.addingTimeInterval(Double(step + 1) * halfStep)
            )
        }
        let next: Date? = switch settings.mode {
        case .repeating: anchor.addingTimeInterval(Double(index + 1) * settings.interval.seconds)
        case .once, .off: nil
        }
        return State(attention: true, burstStart: nil, lit: false, nextChange: next)
    }

    private static func anchor(settings: WaitingPulseSettings, episode: WaitingPulseEpisode) -> Date? {
        guard episode.wasSelected else { return episode.waitingSince }
        switch settings.afterSelection {
        case .acknowledge: return nil
        case .pulseAgain: return episode.lastDeselection
        }
    }
}
