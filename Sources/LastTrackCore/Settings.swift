import Foundation

public enum LidAwakeScope: String, Codable, Equatable, Sendable, CaseIterable {
    /// Hold awake only while work is present (plus `Tunables.lidAwakeTail`).
    case agents
    /// Hold awake whenever the switch is on.
    case always
}

/// Persisted user settings. `armed` is deliberately absent: it never survives a launch, and
/// neither does a manual hold.
///
/// Every setting but the two lid switches (`lidAwake`, `lidAwakeScope`) and the notification hint
/// is listed in `ConfigKey`, which the Settings window and `lasttrack config` share: same names,
/// same ranges, same validation.
public struct Settings: Codable, Equatable, Sendable {
    public var lidAwake: Bool
    public var lidAwakeScope: LidAwakeScope
    /// Percent under which, on battery, lid-awake releases. Within `batteryFloorRange`.
    public var batteryFloor: Int
    /// Seconds of continuous no-work before the shutdown countdown starts.
    public var grace: TimeInterval
    /// Seconds a waiting session still counts as work.
    public var waitingPatience: TimeInterval
    /// Correction D: hold the idle-sleep assertion whenever agents work. On unless turned off.
    public var keepAwakeWhileWorking: Bool
    /// What the "when everyone is done" switch does at zero.
    public var endAction: EndAction
    /// A continuous lid-closed hold longer than this many hours is released ("time limit");
    /// 0 means no limit. Turning the switch on again starts a new count.
    public var lidHoldCapHours: Int
    /// While work is present and the lid is open, keep the display on as well.
    public var keepDisplayOn: Bool
    /// Lock the screen when the lid closes while this app's lid-closed hold is active and no
    /// external display is connected.
    public var lockOnLidClose: Bool
    /// The countdown panel plays its sound.
    public var countdownSound: Bool
    /// Master switch for system notifications. Off until the owner turns it on in Settings; that
    /// click is the only moment the system permission is requested.
    public var notificationsEnabled: Bool
    /// One toggle per event (`NotificationKind`), each on by default (the master stays off).
    public var notifyAllDone: Bool
    public var notifyWaiting: Bool
    public var notifyLidReleased: Bool
    public var notifyEndActionCancelled: Bool
    /// Notifications say "a session" instead of its name.
    public var notificationsHideNames: Bool
    /// The panel's one-line offer to turn notifications on was dismissed. Not in `ConfigKey`.
    public var notificationHintDismissed: Bool
    /// Command names watched by their process, beside the built-in table (`ConfigKey.customAgentNames`
    /// says what a valid name is).
    public var customAgentNames: [String]
    /// Claude Code folders scanned beside `~/.claude` (sessions started with `CLAUDE_CONFIG_DIR`).
    public var extraClaudeRoots: [String]
    /// The interface language; nil follows the system (`Language.resolve`). Saved under
    /// `Language.defaultsKey`, the key the language resolution already reads.
    public var language: Language?

    public init(
        lidAwake: Bool = false, lidAwakeScope: LidAwakeScope = .agents, batteryFloor: Int = 15,
        grace: TimeInterval = 120, waitingPatience: TimeInterval = 600, keepAwakeWhileWorking: Bool = true,
        endAction: EndAction = .shutdown, lidHoldCapHours: Int = 12, keepDisplayOn: Bool = false,
        lockOnLidClose: Bool = true, countdownSound: Bool = true, notificationsEnabled: Bool = false,
        notifyAllDone: Bool = true, notifyWaiting: Bool = true, notifyLidReleased: Bool = true,
        notifyEndActionCancelled: Bool = true, notificationsHideNames: Bool = false,
        notificationHintDismissed: Bool = false, customAgentNames: [String] = [], extraClaudeRoots: [String] = [],
        language: Language? = nil
    ) {
        self.keepAwakeWhileWorking = keepAwakeWhileWorking
        self.lidAwake = lidAwake
        self.lidAwakeScope = lidAwakeScope
        self.batteryFloor = batteryFloor
        self.grace = grace
        self.waitingPatience = waitingPatience
        self.endAction = endAction
        self.lidHoldCapHours = lidHoldCapHours
        self.keepDisplayOn = keepDisplayOn
        self.lockOnLidClose = lockOnLidClose
        self.countdownSound = countdownSound
        self.notificationsEnabled = notificationsEnabled
        self.notifyAllDone = notifyAllDone
        self.notifyWaiting = notifyWaiting
        self.notifyLidReleased = notifyLidReleased
        self.notifyEndActionCancelled = notifyEndActionCancelled
        self.notificationsHideNames = notificationsHideNames
        self.notificationHintDismissed = notificationHintDismissed
        self.customAgentNames = customAgentNames
        self.extraClaudeRoots = extraClaudeRoots
        self.language = language
    }

    public static let defaults = Settings()

    /// 5 at the lowest: a floor of 0 would never release the lid-closed hold on battery.
    public static let batteryFloorRange = 5...95
    public static let graceRange: ClosedRange<TimeInterval> = 0...3600
    public static let waitingPatienceRange: ClosedRange<TimeInterval> = 0...(24 * 3600)
    /// 0 is "no limit".
    public static let lidHoldCapHoursRange = 0...72
    public static let maxCustomAgentNames = 16
    /// The default folder plus these make `Tunables.maxClaudeRoots`.
    public static let maxExtraClaudeRoots = Tunables.maxClaudeRoots - 1

    /// Out-of-range values clamped and invalid list entries dropped, so a hand-edited defaults
    /// file cannot break the policy or the scanner.
    public func clamped() -> Settings {
        var copy = self
        copy.batteryFloor = min(max(batteryFloor, Self.batteryFloorRange.lowerBound), Self.batteryFloorRange.upperBound)
        copy.grace = grace.isFinite ? min(max(grace, Self.graceRange.lowerBound), Self.graceRange.upperBound) : Self.defaults.grace
        copy.waitingPatience = waitingPatience.isFinite
            ? min(max(waitingPatience, Self.waitingPatienceRange.lowerBound), Self.waitingPatienceRange.upperBound)
            : Self.defaults.waitingPatience
        copy.lidHoldCapHours = min(
            max(lidHoldCapHours, Self.lidHoldCapHoursRange.lowerBound), Self.lidHoldCapHoursRange.upperBound)
        copy.customAgentNames = ConfigKey.customAgentNames.sanitized(customAgentNames)
        copy.extraClaudeRoots = ConfigKey.extraClaudeRoots.sanitized(extraClaudeRoots)
        return copy
    }

    /// `UserDefaults` keys, stable across versions. The `ConfigKey` raw values are these.
    public enum Key {
        public static let lidAwake = "lidAwake"
        public static let lidAwakeScope = "lidAwakeScope"
        public static let batteryFloor = "batteryFloor"
        public static let grace = "grace"
        public static let waitingPatience = "waitingPatience"
        public static let keepAwakeWhileWorking = "keepAwakeWhileWorking"
        public static let endAction = "endAction"
        public static let lidHoldCapHours = "lidHoldCapHours"
        public static let keepDisplayOn = "keepDisplayOn"
        public static let lockOnLidClose = "lockOnLidClose"
        public static let countdownSound = "countdownSound"
        public static let notificationsEnabled = "notifications"
        public static let notifyAllDone = "notifyAllDone"
        public static let notifyWaiting = "notifyWaiting"
        public static let notifyLidReleased = "notifyLidReleased"
        public static let notifyEndActionCancelled = "notifyEndActionCancelled"
        public static let notificationsHideNames = "notificationsHideNames"
        public static let notificationHintDismissed = "notificationHintDismissed"
        public static let customAgentNames = "customAgentNames"
        public static let extraClaudeRoots = "extraClaudeRoots"
        public static let language = Language.defaultsKey
    }

    /// Missing or malformed keys fall back to the defaults.
    public static func load(from defaults: UserDefaults) -> Settings {
        var settings = Settings.defaults
        func bool(_ key: String, _ apply: (Bool) -> Void) {
            if let value = defaults.object(forKey: key) as? Bool { apply(value) }
        }
        bool(Key.lidAwake) { settings.lidAwake = $0 }
        if let raw = defaults.string(forKey: Key.lidAwakeScope), let scope = LidAwakeScope(rawValue: raw) {
            settings.lidAwakeScope = scope
        }
        if let value = defaults.object(forKey: Key.batteryFloor) as? Int { settings.batteryFloor = value }
        if let value = defaults.object(forKey: Key.grace) as? Double { settings.grace = value }
        if let value = defaults.object(forKey: Key.waitingPatience) as? Double { settings.waitingPatience = value }
        bool(Key.keepAwakeWhileWorking) { settings.keepAwakeWhileWorking = $0 }
        if let raw = defaults.string(forKey: Key.endAction), let action = EndAction(rawValue: raw) {
            settings.endAction = action
        }
        if let value = defaults.object(forKey: Key.lidHoldCapHours) as? Int { settings.lidHoldCapHours = value }
        bool(Key.keepDisplayOn) { settings.keepDisplayOn = $0 }
        bool(Key.lockOnLidClose) { settings.lockOnLidClose = $0 }
        bool(Key.countdownSound) { settings.countdownSound = $0 }
        bool(Key.notificationsEnabled) { settings.notificationsEnabled = $0 }
        bool(Key.notifyAllDone) { settings.notifyAllDone = $0 }
        bool(Key.notifyWaiting) { settings.notifyWaiting = $0 }
        bool(Key.notifyLidReleased) { settings.notifyLidReleased = $0 }
        bool(Key.notifyEndActionCancelled) { settings.notifyEndActionCancelled = $0 }
        bool(Key.notificationsHideNames) { settings.notificationsHideNames = $0 }
        bool(Key.notificationHintDismissed) { settings.notificationHintDismissed = $0 }
        if let names = defaults.stringArray(forKey: Key.customAgentNames) { settings.customAgentNames = names }
        if let roots = defaults.stringArray(forKey: Key.extraClaudeRoots) { settings.extraClaudeRoots = roots }
        settings.language = defaults.string(forKey: Key.language).flatMap(Language.init(identifier:))
        return settings.clamped()
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(lidAwake, forKey: Key.lidAwake)
        defaults.set(lidAwakeScope.rawValue, forKey: Key.lidAwakeScope)
        defaults.set(batteryFloor, forKey: Key.batteryFloor)
        defaults.set(grace, forKey: Key.grace)
        defaults.set(waitingPatience, forKey: Key.waitingPatience)
        defaults.set(keepAwakeWhileWorking, forKey: Key.keepAwakeWhileWorking)
        defaults.set(endAction.rawValue, forKey: Key.endAction)
        defaults.set(lidHoldCapHours, forKey: Key.lidHoldCapHours)
        defaults.set(keepDisplayOn, forKey: Key.keepDisplayOn)
        defaults.set(lockOnLidClose, forKey: Key.lockOnLidClose)
        defaults.set(countdownSound, forKey: Key.countdownSound)
        defaults.set(notificationsEnabled, forKey: Key.notificationsEnabled)
        defaults.set(notifyAllDone, forKey: Key.notifyAllDone)
        defaults.set(notifyWaiting, forKey: Key.notifyWaiting)
        defaults.set(notifyLidReleased, forKey: Key.notifyLidReleased)
        defaults.set(notifyEndActionCancelled, forKey: Key.notifyEndActionCancelled)
        defaults.set(notificationsHideNames, forKey: Key.notificationsHideNames)
        defaults.set(notificationHintDismissed, forKey: Key.notificationHintDismissed)
        defaults.set(customAgentNames, forKey: Key.customAgentNames)
        defaults.set(extraClaudeRoots, forKey: Key.extraClaudeRoots)
        // Nil (follow the system) removes the key, so the language resolution falls through to
        // the preferred languages, as it does when the key was never set.
        if let language {
            defaults.set(language.rawValue, forKey: Key.language)
        } else {
            defaults.removeObject(forKey: Key.language)
        }
    }
}
