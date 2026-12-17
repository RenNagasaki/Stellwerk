import Foundation
import Observation
import StellwerkCore

/// Takes in every session event and closed session and decides what needs the user or happens on its own:
/// notifications, the Dock badge, clicks on notifications and the automatic resume after a usage limit. Keeps
/// the per-session opt-outs (saved with the open rows) and the reset each automatic resume was made for.
@MainActor
@Observable
final class AttentionCenter {
    /// One session as the limit planner sees it, before the center adds its own per-session state.
    struct LimitSession: Equatable {
        let token: String
        let status: SessionStatus
        let processRunning: Bool
        let interrupted: Bool
        let pausePending: Bool
        let reset: Date?
        /// A restored row without a launch yet.
        var dormant = false
    }

    /// What the center reads from and does to the app.
    struct Dependencies {
        let clock: @MainActor () -> Date
        let sleep: Sleep
        let timeZone: TimeZone
        let notifier: Notifying
        let badge: DockBadging
        let activity: AppActivity
        let settings: @MainActor () -> NotificationSettings
        let summaries: @MainActor () -> [SessionSummary]
        let limitSessions: @MainActor () -> [LimitSession]
        /// Relaunches a session with the continue prompt without changing selection or arrangement.
        let resume: @MainActor (String) -> Void
        /// Selects a session and makes it visible.
        let reveal: @MainActor (String) -> Void
    }

    /// What the shared limit notification says; a change of either replaces it.
    struct LimitNotificationState: Equatable {
        let count: Int
        /// The earliest automatic resume among the sessions in `limit`.
        let resumeAt: Date?
    }

    typealias Sleep = ActivityProbeService.Sleep

    /// A Mac that slept past a reset resumes within this time after waking.
    static let tickInterval: Duration = .seconds(30)

    private(set) var optedOut: Set<String> = []
    private(set) var lastAutoResumeReset: [String: Date] = [:]
    private(set) var authorization: NotificationAuthorization = .notDetermined

    @ObservationIgnored private let dependencies: Dependencies
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var responseTask: Task<Void, Never>?
    @ObservationIgnored private var deliveredIDs: Set<String> = []
    /// The limit notification as last delivered; nil when none is shown.
    @ObservationIgnored private(set) var deliveredLimit: LimitNotificationState?

    init(_ dependencies: Dependencies) {
        self.dependencies = dependencies
    }

    var isTicking: Bool { tickTask != nil }

    /// Listens for notification clicks and asks for permission when a notification kind is on.
    func start() {
        let responses = dependencies.notifier.responses
        responseTask = Task { [weak self] in
            for await response in responses {
                self?.handle(response)
            }
        }
        refreshAuthorization(request: Self.anyKindOn(dependencies.settings()))
        updateBadge(dependencies.summaries())
    }

    /// Removes every notification this run delivered; their sessions end with the app.
    func shutdown() {
        stop()
        responseTask?.cancel()
        responseTask = nil
        if !deliveredIDs.isEmpty {
            dependencies.notifier.remove(ids: deliveredIDs.sorted())
            deliveredIDs = []
        }
        deliveredLimit = nil
        dependencies.badge.setCount(0)
    }

    func handle(_ event: SessionEvent) {
        switch event {
        case let .statusChanged(change): statusChanged(change)
        case .launched: refresh(allowNewLimit: false)
        case .recordChanged, .toolFinished, .turnEnded, .changesPrepared, .conversationCleared, .clearRecordReentered:
            break
        }
    }

    /// Events of a session that is already closed only update the badge and the limit notification.
    func statusChanged(_ change: SessionStatusChange) {
        evaluate()
        let summaries = dependencies.summaries()
        var allowNewLimit = false
        if let summary = summaries.first(where: { $0.token == change.token }) {
            let commands = NotificationPolicy.evaluate(
                change: change, settings: dependencies.settings(), appActive: dependencies.activity.isActive
            )
            for command in commands {
                switch command {
                case let .removeWaiting(token):
                    remove([AttentionNotification.waitingID(token)])
                case let .deliver(kind, _):
                    deliver(notification(kind, summary: summary, change: change))
                case .refreshLimit:
                    allowNewLimit = true
                }
            }
        }
        refreshLimit(summaries, allowNew: allowNewLimit)
        updateBadge(summaries)
    }

    /// The restore created its rows: their saved opt-outs apply again, and badge and limit timers follow them.
    func restored(optedOut tokens: Set<String>) {
        optedOut.formUnion(tokens)
        refresh(allowNewLimit: false)
    }

    func closed(_ token: String) {
        optedOut.remove(token)
        lastAutoResumeReset[token] = nil
        remove(AttentionNotification.sessionIDs(token))
        refresh(allowNewLimit: false)
    }

    /// The settings were saved: automatic resume may have changed, and a kind turned on asks for permission.
    func settingsChanged(from previous: NotificationSettings) {
        let current = dependencies.settings()
        if Self.turnsKindOn(from: previous, to: current) {
            refreshAuthorization(request: true)
        }
        refresh(allowNewLimit: false)
    }

    func setAutoResume(_ token: String, enabled: Bool) {
        if enabled {
            optedOut.remove(token)
        } else {
            optedOut.insert(token)
        }
        refresh(allowNewLimit: false)
    }

    /// A click on a notification or its action. A click for a closed session only activates the app.
    func handle(_ response: NotificationResponse) {
        switch response {
        case let .open(token):
            dependencies.activity.activate()
            if dependencies.summaries().contains(where: { $0.token == token }) {
                dependencies.reveal(token)
            }
        case .openLimit:
            dependencies.activity.activate()
            let oldest = dependencies.summaries().filter { $0.status.isLimit }.min { $0.statusSince < $1.statusSince }
            if let oldest {
                dependencies.reveal(oldest.token)
            }
        case .dontResumeLimit:
            for summary in dependencies.summaries() where summary.status.isLimit {
                optedOut.insert(summary.token)
            }
            refresh(allowNewLimit: false)
        }
    }

    /// When the session resumes on its own; nil when it does not qualify.
    func autoResumeAt(_ session: LimitSession) -> Date? {
        LimitResumePlanner.evaluate(
            sessions: [candidate(session)], autoResume: dependencies.settings().autoResume, now: dependencies.clock()
        ).scheduled[session.token]
    }

    func stop() {
        tickTask?.cancel()
        tickTask = nil
    }

    /// Resumes the due sessions, then keeps the tick running exactly while a session is in `limit`.
    func evaluate() {
        let sessions = dependencies.limitSessions()
        let plan = LimitResumePlanner.evaluate(
            sessions: sessions.map(candidate), autoResume: dependencies.settings().autoResume, now: dependencies.clock()
        )
        for token in plan.due {
            guard let reset = sessions.first(where: { $0.token == token })?.reset else { continue }
            lastAutoResumeReset[token] = reset
            dependencies.resume(token)
        }
        updateTick(anyInLimit: sessions.contains { $0.status.isLimit })
    }

    private func refresh(allowNewLimit: Bool) {
        evaluate()
        let summaries = dependencies.summaries()
        refreshLimit(summaries, allowNew: allowNewLimit)
        updateBadge(summaries)
    }

    private func refreshAuthorization(request: Bool) {
        let notifier = dependencies.notifier
        Task { [weak self] in
            let state = request ? await notifier.requestAuthorization() : await notifier.authorization()
            self?.authorization = state
        }
    }

    private func updateBadge(_ summaries: [SessionSummary]) {
        dependencies.badge.setCount(WaitingList.entries(summaries).count)
    }

    // MARK: Notifications

    private func deliver(_ notification: AttentionNotification) {
        dependencies.notifier.deliver(notification)
        deliveredIDs.insert(notification.id)
    }

    private func remove(_ ids: [String]) {
        dependencies.notifier.remove(ids: ids)
        deliveredIDs.subtract(ids)
    }

    private func notification(
        _ kind: NotificationKind,
        summary: SessionSummary,
        change: SessionStatusChange
    ) -> AttentionNotification {
        let token = summary.token
        let (id, title, body): (String, String, String)
        switch kind {
        case .waiting:
            id = AttentionNotification.waitingID(token)
            title = L10n.format("notification.waiting.title", summary.name)
            body = StatusPresentation.waitReason(summary) ?? ""
        case .done:
            id = AttentionNotification.doneID(token)
            title = L10n.format("notification.done.title", summary.name)
            body = Self.doneBody(summary: summary, change: change)
        case .error:
            id = AttentionNotification.errorID(token)
            title = L10n.format("notification.error.title", summary.name)
            body = StatusPresentation.failureText(summary) ?? ""
        }
        return AttentionNotification(
            id: id, title: title, body: body, sound: dependencies.settings().sound, token: token, category: nil
        )
    }

    /// The turn's last answer line and how long the turn took since its prompt.
    private static func doneBody(summary: SessionSummary, change: SessionStatusChange) -> String {
        var answer: String?
        if case let .answer(text) = summary.lastActivity {
            answer = text
        }
        let duration = change.turnStartedAt.map { StatusPresentation.duration(from: $0, to: change.at) }
        switch (answer, duration) {
        case let (answer?, duration?): return L10n.format("notification.done.body", answer, duration)
        case let (nil, duration?): return L10n.format("notification.done.took", duration)
        case let (answer?, nil): return answer
        case (nil, nil): return ""
        }
    }

    /// One shared notification for all sessions in `limit`. A new one only when allowed, the app is in the
    /// background and its switch is on; one already delivered follows every change and goes at zero.
    private func refreshLimit(_ summaries: [SessionSummary], allowNew: Bool) {
        let limited = summaries.filter { $0.status.isLimit }
        guard !limited.isEmpty else {
            if deliveredLimit != nil {
                remove([AttentionNotification.limitID])
                deliveredLimit = nil
            }
            return
        }
        if deliveredLimit != nil, !dependencies.settings().limit {
            remove([AttentionNotification.limitID])
            deliveredLimit = nil
            return
        }
        let resumeAt = limited.compactMap(\.autoResumeAt).min()
        let state = LimitNotificationState(count: limited.count, resumeAt: resumeAt)
        if let deliveredLimit {
            guard deliveredLimit != state else { return }
        } else {
            let settings = dependencies.settings()
            guard allowNew, settings.limit, !dependencies.activity.isActive else { return }
        }
        let body = resumeAt.map {
            L10n.plural(
                "notification.limit.resumes",
                limited.count,
                StatusPresentation.time($0, now: dependencies.clock(), timeZone: dependencies.timeZone)
            )
        } ?? L10n.plural("notification.limit.manual", limited.count)
        let notification = AttentionNotification(
            id: AttentionNotification.limitID,
            title: L10n.plural("notification.limit.title", limited.count),
            body: body,
            sound: dependencies.settings().sound,
            token: nil,
            category: resumeAt == nil ? nil : .limit
        )
        deliver(notification)
        deliveredLimit = state
    }

    private static func anyKindOn(_ settings: NotificationSettings) -> Bool {
        settings.waiting || settings.done || settings.error || settings.limit
    }

    private static func turnsKindOn(from previous: NotificationSettings, to current: NotificationSettings) -> Bool {
        (!previous.waiting && current.waiting) || (!previous.done && current.done)
            || (!previous.error && current.error) || (!previous.limit && current.limit)
    }

    // MARK: Limit planner

    private func candidate(_ session: LimitSession) -> LimitCandidate {
        LimitCandidate(
            token: session.token,
            status: session.status,
            processRunning: session.processRunning,
            interrupted: session.interrupted,
            pausePending: session.pausePending,
            reset: session.reset,
            optedOut: optedOut.contains(session.token),
            lastAutoResumeReset: lastAutoResumeReset[session.token],
            dormant: session.dormant
        )
    }

    private func updateTick(anyInLimit: Bool) {
        guard anyInLimit else {
            stop()
            return
        }
        guard tickTask == nil else { return }
        let sleep = dependencies.sleep
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                await sleep(Self.tickInterval)
                guard !Task.isCancelled, let self else { return }
                self.evaluate()
                guard self.isTicking else { return }
            }
        }
    }
}

private extension SessionStatus {
    var isLimit: Bool {
        if case .limit = self { return true }
        return false
    }
}
