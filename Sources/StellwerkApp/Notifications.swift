import AppKit
import Foundation
import UniformTypeIdentifiers
import UserNotifications

enum NotificationAuthorization: Equatable, Sendable {
    case authorized
    case denied
    case notDetermined
    /// No app bundle (tests, `swift run`): the notification center is never touched.
    case unavailable
}

enum AttentionCategory: String, Equatable, Sendable {
    /// Carries the action "Don't resume automatically".
    case limit
}

struct AttentionNotification: Equatable, Sendable {
    static let limitID = "limit"

    let id: String
    let title: String
    let body: String
    let sound: Bool
    /// The session a click opens; nil for the shared limit notification.
    let token: String?
    let category: AttentionCategory?

    static func waitingID(_ token: String) -> String { "waiting.\(token)" }
    static func doneID(_ token: String) -> String { "done.\(token)" }
    static func errorID(_ token: String) -> String { "error.\(token)" }

    static func sessionIDs(_ token: String) -> [String] {
        [waitingID(token), doneID(token), errorID(token)]
    }
}

/// A click on a notification or its action.
enum NotificationResponse: Equatable, Sendable {
    case open(String)
    case openLimit
    case dontResumeLimit
}

@MainActor
protocol Notifying: AnyObject {
    /// Clicks and actions, also those that launched or activated the app before anyone listened.
    var responses: AsyncStream<NotificationResponse> { get }
    func requestAuthorization() async -> NotificationAuthorization
    func authorization() async -> NotificationAuthorization
    /// A notification with the id of a delivered one replaces it.
    func deliver(_ notification: AttentionNotification)
    func remove(ids: [String])
}

enum Notifiers {
    /// `UNUserNotificationCenter` refuses to work outside an app bundle, so tests and `swift run` get no-ops.
    @MainActor
    static func forCurrentProcess() -> Notifying {
        Bundle.main.bundleURL.pathExtension == "app" ? UserNotificationCenter() : UnavailableNotifier()
    }
}

@MainActor
final class UnavailableNotifier: Notifying {
    let responses = AsyncStream<NotificationResponse> { $0.finish() }

    func requestAuthorization() async -> NotificationAuthorization { .unavailable }
    func authorization() async -> NotificationAuthorization { .unavailable }
    func deliver(_ notification: AttentionNotification) {}
    func remove(ids: [String]) {}
}

/// The system notification center. Becomes its delegate at init, so a click that launches the app is reported.
@MainActor
final class UserNotificationCenter: NSObject, Notifying, UNUserNotificationCenterDelegate {
    private nonisolated static let dontResumeAction = "dontResume"
    private nonisolated static let tokenKey = "token"

    let responses: AsyncStream<NotificationResponse>
    private nonisolated let continuation: AsyncStream<NotificationResponse>.Continuation
    private let center = UNUserNotificationCenter.current()

    override init() {
        (responses, continuation) = AsyncStream.makeStream(of: NotificationResponse.self)
        super.init()
        let action = UNNotificationAction(
            identifier: Self.dontResumeAction, title: L10n.string("limit.dontResume"), options: []
        )
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: AttentionCategory.limit.rawValue, actions: [action], intentIdentifiers: [], options: []
            ),
        ])
        center.delegate = self
    }

    func requestAuthorization() async -> NotificationAuthorization {
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        return await authorization()
    }

    func authorization() async -> NotificationAuthorization {
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: .authorized
        case .denied: .denied
        case .notDetermined: .notDetermined
        @unknown default: .denied
        }
    }

    func deliver(_ notification: AttentionNotification) {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.sound = notification.sound ? .default : nil
        if let token = notification.token {
            content.userInfo = [Self.tokenKey: token]
        }
        if let category = notification.category {
            content.categoryIdentifier = category.rawValue
        }
        center.add(UNNotificationRequest(identifier: notification.id, content: content, trigger: nil))
    }

    func remove(ids: [String]) {
        center.removeDeliveredNotifications(withIdentifiers: ids)
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let request = response.notification.request
        let token = request.content.userInfo[Self.tokenKey] as? String
        switch response.actionIdentifier {
        case Self.dontResumeAction:
            continuation.yield(.dontResumeLimit)
        case UNNotificationDefaultActionIdentifier:
            if request.identifier == AttentionNotification.limitID {
                continuation.yield(.openLimit)
            } else if let token {
                continuation.yield(.open(token))
            }
        default:
            break
        }
    }

    /// Nothing is delivered while the app is active; one that arrives just then stays in the Notification Center.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.list]
    }
}

@MainActor
protocol DockBadging: AnyObject {
    func setCount(_ count: Int)
}

@MainActor
final class DockBadge: DockBadging {
    func setCount(_ count: Int) {
        NSApp?.dockTile.badgeLabel = count > 0 ? String(count) : nil
    }
}

@MainActor
protocol AppActivity: AnyObject {
    var isActive: Bool { get }
    func activate()
}

/// Active only while the app is active and the main window is on screen: a design tab in front or a design
/// window covering it leaves the sessions out of sight, so notifications still go out.
@MainActor
final class ApplicationActivity: AppActivity {
    private let appIsActive: @MainActor () -> Bool
    private let mainWindow: @MainActor () -> NSWindow?

    init(
        appIsActive: @escaping @MainActor () -> Bool = { NSApp?.isActive ?? false },
        mainWindow: @escaping @MainActor () -> NSWindow? = {
            NSApp?.windows.first { $0.identifier == AppDelegate.mainWindowIdentifier }
        }
    ) {
        self.appIsActive = appIsActive
        self.mainWindow = mainWindow
    }

    var isActive: Bool {
        guard appIsActive(), let window = mainWindow() else { return false }
        return Self.isSelectedTab(window) && window.isVisible && window.occlusionState.contains(.visible)
    }

    /// A window in a tab group shows only while its tab is selected; a window without tabs always counts.
    static func isSelectedTab(_ window: NSWindow) -> Bool {
        guard let group = window.tabGroup, group.windows.count > 1 else { return true }
        return group.selectedWindow === window
    }

    func activate() {
        NSApp?.activate()
    }
}

@MainActor
protocol URLOpening: AnyObject {
    func open(_ url: URL)
    /// Opens a file with the default app for plain text.
    func openInTextEditor(_ url: URL)
    func revealInFinder(_ url: URL)
}

@MainActor
final class WorkspaceURLOpener: URLOpening {
    func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func openInTextEditor(_ url: URL) {
        guard let editor = NSWorkspace.shared.urlForApplication(toOpen: .plainText) else {
            NSWorkspace.shared.open(url)
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
