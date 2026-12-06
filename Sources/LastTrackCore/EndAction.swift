import Foundation

/// What the "when everyone is done" switch does when its countdown reaches zero. A setting
/// (`Settings.endAction`); the switch itself stays one switch, never persisted, one-shot.
///
/// Both actions share the arming rules, the grace period, the 60 s countdown, the cancel paths and
/// the guards. `sleep` needs no privilege and no Automation consent: it releases every hold this
/// app owns and runs the no-privilege sleep path (`pmset sleepnow`).
public enum EndAction: String, Codable, Equatable, Sendable, CaseIterable {
    case shutdown
    case sleep

    /// The countdown panel wording for this action. `sleep` uses the "going to sleep" title,
    /// spoken text and cancel label (the `pending: true` variants of the countdown strings) and
    /// its own subtitle (`Localization.sleepCountdownSubtitle`).
    public var countdownSaysSleep: Bool { self == .sleep }
}

/// Which countdown the panel shows: the end action's own, or the follow-up of a fired shutdown
/// that will put the Mac to sleep if it is still on.
public enum CountdownKind: Equatable, Sendable {
    case endAction(EndAction)
    case pendingSleep

    /// The countdown strings' `pending` flag: true for every countdown that ends in sleep.
    public var saysSleep: Bool {
        switch self {
        case .endAction(let action): action.countdownSaysSleep
        case .pendingSleep: true
        }
    }

    /// The panel's subtitle in the current language.
    public func subtitle(dryRun: Bool) -> String {
        switch self {
        case .endAction(.shutdown): L10n.current.countdownSubtitle(pending: false, dryRun: dryRun)
        case .endAction(.sleep): L10n.current.sleepCountdownSubtitle(dryRun: dryRun)
        case .pendingSleep: L10n.current.countdownSubtitle(pending: true, dryRun: dryRun)
        }
    }
}
