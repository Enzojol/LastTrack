import Foundation

/// The four kinds of notification, one toggle each in Settings (under the master switch).
public enum NotificationKind: String, CaseIterable, Codable, Equatable, Sendable {
    /// Every agent finished, once per run of work.
    case allDone
    /// A session has been waiting for the owner for `Tunables.waitingNotificationDelay`, once per
    /// waiting stretch.
    case waiting
    /// The lid-closed hold was released by a guard or the time limit.
    case lidReleased
    /// An armed end action's countdown was stopped by a guard.
    case endActionCancelled

    /// The setting key of this kind's toggle.
    public var configKey: ConfigKey {
        switch self {
        case .allDone: .notifyAllDone
        case .waiting: .notifyWaiting
        case .lidReleased: .notifyLidReleased
        case .endActionCancelled: .notifyEndActionCancelled
        }
    }

    public func isEnabled(in settings: Settings) -> Bool {
        switch self {
        case .allDone: settings.notifyAllDone
        case .waiting: settings.notifyWaiting
        case .lidReleased: settings.notifyLidReleased
        case .endActionCancelled: settings.notifyEndActionCancelled
        }
    }
}

/// Why the lid-closed hold was released.
public enum LidReleaseReason: Equatable, Sendable, Codable {
    /// On battery under the floor; nil when the battery exists but cannot be read.
    case battery(percent: Int?)
    case thermal
    /// Held continuously for `Settings.lidHoldCapHours`.
    case timeLimit(hours: Int)

    /// Stable word for logs: "battery", "thermal", "timeLimit".
    public var code: String {
        switch self {
        case .battery: "battery"
        case .thermal: "thermal"
        case .timeLimit: "timeLimit"
        }
    }
}

/// Which guard stopped an armed end action's countdown (it goes back to armed).
public enum EndActionCancelReason: String, Equatable, Sendable, Codable, CaseIterable {
    /// A live session whose state cannot be told (`AgentSession.isUncertain`, an unrecognized file).
    case uncertainSession
    /// The sessions could not be read.
    case scanFailed
    /// The countdown of the end action `sleep` reached zero, but SleepDisabled still read 1 (its
    /// release failed or did not take), so the Mac was not asked to sleep: `pmset sleepnow` obeys it.
    case sleepBlocked
}

/// Something worth a system notification, decided by the policy (`PolicyEffect.notify`), filtered
/// by the settings and the system permission in the app, and worded here.
public enum NotificationEvent: Equatable, Sendable {
    case allAgentsFinished
    /// `name` is the session's project folder name, nil when unknown. The policy only knows the id and
    /// emits nil (session names never enter the policy); the app fills the name from the current
    /// snapshot before wording the notification (`named(from:)`).
    case sessionWaiting(sessionID: String, name: String?)
    case lidHoldReleased(LidReleaseReason)
    case endActionCancelled(action: EndAction, reason: EndActionCancelReason)

    public var kind: NotificationKind {
        switch self {
        case .allAgentsFinished: .allDone
        case .sessionWaiting: .waiting
        case .lidHoldReleased: .lidReleased
        case .endActionCancelled: .endActionCancelled
        }
    }

    /// Posted only when the master switch and this kind's toggle are on. The system permission
    /// is the notifier's business.
    public func isEnabled(in settings: Settings) -> Bool {
        settings.notificationsEnabled && kind.isEnabled(in: settings)
    }

    /// A stable identifier: a newer notification of the same thing replaces the older one.
    /// Session ids only, never names.
    public var identifier: String {
        switch self {
        case .allAgentsFinished: "allDone"
        case .sessionWaiting(let id, _): "waiting.\(id)"
        case .lidHoldReleased: "lidReleased"
        case .endActionCancelled: "endActionCancelled"
        }
    }

    /// For the log and the dry-run notifier: event names and codes only, no session name.
    public var logLine: String {
        switch self {
        case .allAgentsFinished: "allAgentsFinished"
        case .sessionWaiting(let id, _): "sessionWaiting \(id)"
        case .lidHoldReleased(let reason): "lidHoldReleased \(reason.code)"
        case .endActionCancelled(let action, let reason): "endActionCancelled \(action.rawValue) \(reason.rawValue)"
        }
    }

    /// The end action event worded for what will happen: a shutdown that cannot be sent is a sleep
    /// (`EndAction.worded(willSleep:)`). Unchanged for the other events.
    public func worded(willSleep: Bool) -> NotificationEvent {
        guard case .endActionCancelled(let action, let reason) = self else { return self }
        return .endActionCancelled(action: action.worded(willSleep: willSleep), reason: reason)
    }

    /// The waiting event with the session's project folder name from `snapshot` (unchanged for the
    /// other events). Never the session's title: Claude Code derives it from the conversation, and
    /// macOS stores delivered notifications and may show them on the lock screen.
    public func named(from snapshot: Snapshot) -> NotificationEvent {
        guard case .sessionWaiting(let id, _) = self else { return self }
        let cwd = snapshot.sessions.first { $0.id == id }?.cwd ?? ""
        let folder = (cwd as NSString).lastPathComponent
        return .sessionWaiting(sessionID: id, name: folder.isEmpty || folder == "/" ? nil : folder)
    }

    /// Title and body in the current language. `hideSessionNames` says "a session" instead of
    /// the name (`Settings.notificationsHideNames`).
    public func text(hideSessionNames: Bool) -> NotificationText {
        let strings = L10n.current
        let shownName: String? = if case .sessionWaiting(_, let name) = self, !hideSessionNames { name } else { nil }
        return NotificationText(title: strings.notificationTitle(self), body: strings.notificationBody(self, name: shownName))
    }
}

public struct NotificationText: Equatable, Sendable {
    public var title: String
    public var body: String

    public init(title: String, body: String) {
        self.title = title
        self.body = body
    }
}

/// What the system says about notifications for this app.
public enum NotificationAuthorization: String, Codable, Equatable, Sendable, CaseIterable {
    /// Never asked: the Settings click that turns notifications on will ask.
    case notDetermined
    case authorized
    /// Refused by the owner or by the system (some builds without a Developer ID are refused).
    case denied
    /// The notification centre cannot be used at all (no bundle, a dry run, a test).
    case unavailable
}

/// Policy memory for notifications, so each one is posted once.
public struct NotificationMemory: Codable, Equatable, Sendable {
    /// Work was present since the last "every agent finished": the next time none is, it is posted.
    public var workRunActive: Bool
    /// Waiting stretches already notified, by session id, with the stretch's start (`since`): a
    /// new stretch of the same session has another start.
    public var waitingNotified: [String: Date]

    public init(workRunActive: Bool = false, waitingNotified: [String: Date] = [:]) {
        self.workRunActive = workRunActive
        self.waitingNotified = waitingNotified
    }
}
