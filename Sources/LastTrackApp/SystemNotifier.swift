import LastTrackCore
import Foundation
import UserNotifications

/// The system notification centre (F4).
///
/// The permission is read without asking (`authorization()`), and asked for only by
/// `requestAuthorization()`, which the app calls from the one Settings click that turns
/// notifications on. A click on a notification calls the click handler (the app opens the panel).
/// A notification is shown even while the app is frontmost, since the app has no window of its own
/// most of the time.
///
/// Outside an app bundle (`swift run`, the tests) the notification centre raises an exception when
/// touched, so it is never touched there: the notifier reports `.unavailable` and posts nothing.
/// Some builds without a Developer ID are refused by macOS; that refusal is reported as `.denied`
/// and nothing else changes.
final class SystemNotifier: NSObject, Notifying, UNUserNotificationCenterDelegate, @unchecked Sendable {
    private let center: UNUserNotificationCenter?
    private let handler = Locked<(@MainActor @Sendable () -> Void)?>(nil)

    init(bundle: Bundle = .main) {
        center = Self.canUseCenter(bundle: bundle) ? UNUserNotificationCenter.current() : nil
        super.init()
        center?.delegate = self
    }

    /// The centre exists only for a process started from an `.app` bundle with an identifier.
    static func canUseCenter(bundle: Bundle) -> Bool {
        bundle.bundleURL.pathExtension == "app" && bundle.bundleIdentifier != nil
    }

    static func map(_ status: UNAuthorizationStatus) -> NotificationAuthorization {
        switch status {
        case .notDetermined: .notDetermined
        case .authorized, .provisional, .ephemeral: .authorized
        case .denied: .denied
        @unknown default: .unavailable
        }
    }

    func authorization() async -> NotificationAuthorization {
        guard let center else { return .unavailable }
        return Self.map(await center.notificationSettings().authorizationStatus)
    }

    func requestAuthorization() async -> NotificationAuthorization {
        guard let center else { return .unavailable }
        do {
            // Banners only: the notifications are quiet on purpose.
            return try await center.requestAuthorization(options: [.alert]) ? .authorized : .denied
        } catch {
            // macOS refuses some builds outright ("not allowed for this application").
            return .denied
        }
    }

    func post(_ event: NotificationEvent, text: NotificationText) async {
        guard let center, await authorization() == .authorized else { return }
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.body = text.body
        // The same identifier replaces an older notification of the same thing.
        let request = UNNotificationRequest(identifier: event.identifier, content: content, trigger: nil)
        try? await center.add(request)
    }

    func setClickHandler(_ handler: @escaping @MainActor @Sendable () -> Void) {
        self.handler.withLock { $0 = handler }
    }

    // MARK: UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let handler = handler.withLock({ $0 }) else { return }
        await MainActor.run { handler() }
    }
}
