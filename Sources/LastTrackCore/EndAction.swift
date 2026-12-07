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

    /// Whether this action will really end in a sleep: the end action `sleep`, or `shutdown` that
    /// falls back to one. Every text that names what will happen reads this one fact.
    public func willSleep(automation: AppleEventPermission, dryRun: Bool) -> Bool {
        self == .sleep || Self.shutdownFallsBackToSleep(automation: automation, dryRun: dryRun)
    }

    /// The graceful shutdown needs the Automation consent: unless it is granted (it is not, when it
    /// would prompt, was refused or cannot be read), the request cannot be sent and the Mac is put to
    /// sleep instead. A dry run sends nothing and probes nothing, so it keeps the shutdown.
    public static func shutdownFallsBackToSleep(automation: AppleEventPermission, dryRun: Bool) -> Bool {
        !dryRun && automation != .granted
    }

    /// The action the texts are worded for, given `willSleep`.
    public func worded(willSleep: Bool) -> EndAction { willSleep ? .sleep : self }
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
