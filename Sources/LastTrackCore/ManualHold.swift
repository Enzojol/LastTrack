import Foundation

/// "Keep awake" without any agent: started from the panel menu or `lasttrack hold`, held in memory
/// only (a launch never starts with one, by design). While active it counts as work everywhere:
/// the idle-sleep hold, the lid-closed hold when that switch is on, and an armed end action waits
/// for it. The battery, thermal and time-limit rules apply unchanged.
public struct ManualHold: Codable, Equatable, Sendable {
    public var startedAt: Date
    /// Nil: until turned off.
    public var endsAt: Date?

    public init(startedAt: Date, endsAt: Date?) {
        self.startedAt = startedAt
        self.endsAt = endsAt
    }

    /// Active until `endsAt` (exclusive); always when it has no end.
    public func isActive(at now: Date) -> Bool {
        guard let endsAt else { return true }
        return now < endsAt
    }

    /// Whole seconds left, rounded up; nil when it has no end.
    public func secondsLeft(at now: Date) -> Int? {
        endsAt.map { max(0, Int($0.timeIntervalSince(now).rounded(.up))) }
    }
}

/// How long a manual hold asked for lasts. Resolved against the policy's `now` when the command is
/// applied (`hold(startingAt:)`), so a duration counts from the tick that starts it.
public enum ManualHoldSpan: Codable, Equatable, Sendable {
    /// Seconds from now, within `durationRange`. The panel offers `presetHours`.
    case duration(TimeInterval)
    /// Until this instant, within `durationRange` from now.
    case until(Date)
    /// Until turned off (or until the app quits).
    case untilTurnedOff

    /// One minute to 24 hours, for a duration and for a clock time alike.
    public static let durationRange: ClosedRange<TimeInterval> = 60...(24 * 3600)
    /// The panel menu's choices, in hours.
    public static let presetHours = [1, 2, 4, 8]

    /// The hold this span starts at `now`; nil when the span is out of range (a duration outside
    /// `durationRange`, a time already past or more than 24 hours away).
    public func hold(startingAt now: Date) -> ManualHold? {
        switch self {
        case .duration(let seconds):
            guard seconds.isFinite, Self.durationRange.contains(seconds) else { return nil }
            return ManualHold(startedAt: now, endsAt: now.addingTimeInterval(seconds))
        case .until(let date):
            let seconds = date.timeIntervalSince(now)
            guard seconds.isFinite, seconds > 0, seconds <= Self.durationRange.upperBound else { return nil }
            return ManualHold(startedAt: now, endsAt: date)
        case .untilTurnedOff:
            return ManualHold(startedAt: now, endsAt: nil)
        }
    }

    /// The next time the wall clock shows `hour:minute` after `now` in `calendar`'s time zone:
    /// today if it is still ahead, else tomorrow. Nil for an impossible time. Shared by the CLI's
    /// `hold until HH:MM` and the panel's clock-time choice.
    public static func nextOccurrence(hour: Int, minute: Int, after now: Date, calendar: Calendar = .current) -> Date? {
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        let match = DateComponents(hour: hour, minute: minute, second: 0)
        return calendar.nextDate(after: now, matching: match, matchingPolicy: .nextTime, direction: .forward)
    }
}

/// What the display and the status show of a manual hold.
public struct ManualHoldDisplay: Equatable, Sendable {
    /// Nil: until turned off.
    public var endsAt: Date?
    /// Nil: until turned off.
    public var secondsLeft: Int?

    public init(endsAt: Date?, secondsLeft: Int?) {
        self.endsAt = endsAt
        self.secondsLeft = secondsLeft
    }

    /// Nil when there is no hold, or it has ended at `now`.
    public init?(_ hold: ManualHold?, now: Date) {
        guard let hold, hold.isActive(at: now) else { return nil }
        self.init(endsAt: hold.endsAt, secondsLeft: hold.secondsLeft(at: now))
    }

    /// "on, 1 h 59 left" or "on until turned off", in the current language.
    public var detail: String {
        L10n.current.manualHoldDetail(remaining: remaining)
    }

    /// The time left as the display prints it ("1 h 59", "12 min", "45 s"); nil until turned off.
    public var remaining: String? {
        secondsLeft.map { ElapsedFormatter.string(seconds: TimeInterval($0)) }
    }
}
