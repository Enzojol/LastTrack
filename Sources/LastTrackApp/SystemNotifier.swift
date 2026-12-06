import LastTrackCore
import Foundation

/// The system notification centre (F4). Not written yet: the app lane fills it with
/// UserNotifications (authorization read without asking, asked only from the Settings click,
/// a click on a notification opens the panel). Until then it reports `.unavailable` and posts
/// nothing, so the Settings window shows notifications as unavailable and nothing else changes.
final class SystemNotifier: Notifying {
    func authorization() async -> NotificationAuthorization { .unavailable }
    func requestAuthorization() async -> NotificationAuthorization { .unavailable }
    func post(_ event: NotificationEvent, text: NotificationText) async {}
    func setClickHandler(_ handler: @escaping @MainActor @Sendable () -> Void) {}
}
