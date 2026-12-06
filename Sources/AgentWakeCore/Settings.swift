import Foundation

public enum LidAwakeScope: String, Codable, Equatable, Sendable, CaseIterable {
    /// Hold awake only while work is present (plus `Tunables.lidAwakeTail`).
    case agents
    /// Hold awake whenever the switch is on.
    case always
}

/// Persisted user settings. `armed` is deliberately absent: it never survives a launch.
public struct Settings: Codable, Equatable, Sendable {
    public var lidAwake: Bool
    public var lidAwakeScope: LidAwakeScope
    /// Percent under which, on battery, lid-awake releases.
    public var batteryFloor: Int
    /// Seconds of continuous no-work before the shutdown countdown starts.
    public var grace: TimeInterval
    /// Seconds a waiting session still counts as work.
    public var waitingPatience: TimeInterval
    /// Correction D: hold the idle-sleep assertion whenever agents work. On unless turned off.
    public var keepAwakeWhileWorking: Bool

    public init(
        lidAwake: Bool = false, lidAwakeScope: LidAwakeScope = .agents, batteryFloor: Int = 15,
        grace: TimeInterval = 120, waitingPatience: TimeInterval = 600, keepAwakeWhileWorking: Bool = true
    ) {
        self.keepAwakeWhileWorking = keepAwakeWhileWorking
        self.lidAwake = lidAwake
        self.lidAwakeScope = lidAwakeScope
        self.batteryFloor = batteryFloor
        self.grace = grace
        self.waitingPatience = waitingPatience
    }

    public static let defaults = Settings()

    public static let batteryFloorRange = 0...95
    public static let graceRange: ClosedRange<TimeInterval> = 0...3600
    public static let waitingPatienceRange: ClosedRange<TimeInterval> = 0...(24 * 3600)

    /// Out-of-range values clamped, so a hand-edited defaults file cannot break the policy.
    public func clamped() -> Settings {
        var copy = self
        copy.batteryFloor = min(max(batteryFloor, Self.batteryFloorRange.lowerBound), Self.batteryFloorRange.upperBound)
        copy.grace = grace.isFinite ? min(max(grace, Self.graceRange.lowerBound), Self.graceRange.upperBound) : Self.defaults.grace
        copy.waitingPatience = waitingPatience.isFinite
            ? min(max(waitingPatience, Self.waitingPatienceRange.lowerBound), Self.waitingPatienceRange.upperBound)
            : Self.defaults.waitingPatience
        return copy
    }

    /// `UserDefaults` keys, stable across versions.
    public enum Key {
        public static let lidAwake = "lidAwake"
        public static let lidAwakeScope = "lidAwakeScope"
        public static let batteryFloor = "batteryFloor"
        public static let grace = "grace"
        public static let waitingPatience = "waitingPatience"
        public static let keepAwakeWhileWorking = "keepAwakeWhileWorking"
    }

    /// Missing or malformed keys fall back to the defaults.
    public static func load(from defaults: UserDefaults) -> Settings {
        var settings = Settings.defaults
        if let value = defaults.object(forKey: Key.lidAwake) as? Bool { settings.lidAwake = value }
        if let raw = defaults.string(forKey: Key.lidAwakeScope), let scope = LidAwakeScope(rawValue: raw) {
            settings.lidAwakeScope = scope
        }
        if let value = defaults.object(forKey: Key.batteryFloor) as? Int { settings.batteryFloor = value }
        if let value = defaults.object(forKey: Key.grace) as? Double { settings.grace = value }
        if let value = defaults.object(forKey: Key.waitingPatience) as? Double { settings.waitingPatience = value }
        if let value = defaults.object(forKey: Key.keepAwakeWhileWorking) as? Bool { settings.keepAwakeWhileWorking = value }
        return settings.clamped()
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(lidAwake, forKey: Key.lidAwake)
        defaults.set(lidAwakeScope.rawValue, forKey: Key.lidAwakeScope)
        defaults.set(batteryFloor, forKey: Key.batteryFloor)
        defaults.set(grace, forKey: Key.grace)
        defaults.set(waitingPatience, forKey: Key.waitingPatience)
        defaults.set(keepAwakeWhileWorking, forKey: Key.keepAwakeWhileWorking)
    }
}
