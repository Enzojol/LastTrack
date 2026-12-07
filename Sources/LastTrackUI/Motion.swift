import Foundation
import LastTrackCore
import SwiftUI

/// Where every animated view reads the time.
///
/// Live, the views read it from a `TimelineView` that exists only while something needs to move
/// (see `MotionSchedule`). Frozen, every view draws the given instant, so any frame can be
/// rendered off screen and compared (`PreviewRenderer`, the tests).
public struct MotionClock: Equatable, Sendable {
    /// nil when live.
    public var frozen: Date?

    public static let live = MotionClock(frozen: nil)
    public static func frozen(at date: Date) -> MotionClock { MotionClock(frozen: date) }
}

/// Written out by hand rather than with `@Entry`, whose plugin ships only with Xcode (see Shared.swift).
private struct MotionClockKey: EnvironmentKey {
    static let defaultValue = MotionClock.live
}

extension EnvironmentValues {
    public var motionClock: MotionClock {
        get { self[MotionClockKey.self] }
        set { self[MotionClockKey.self] = newValue }
    }
}

/// When the views may run a timeline. Idle cost matters for an app meant to sit through a night
/// unattended: no timeline runs while nobody is listed, and nothing runs while the panel is closed
/// except the menu-bar glyph, at one frame a second at most.
public enum MotionSchedule {
    /// The times on the panel change once a second.
    public static let tickInterval: TimeInterval = 1
    /// The activity bars step seven times a second.
    public static let levelsStep: TimeInterval = 1.0 / 7

    /// The tick of the times on the panel: once a second while the panel is on screen and someone
    /// is listed, nil (no timeline) otherwise. Reduce Motion changes nothing here: a time that
    /// counts is information, not motion.
    public static func popoverInterval(_ state: PopoverState, visible: Bool, reduceMotion: Bool) -> TimeInterval? {
        guard visible, !state.isEmpty else { return nil }
        return tickInterval
    }

    /// The step of the panel's activity bars: seven times a second while the panel is on screen,
    /// agents work and Reduce Motion is off; nil, still bars, otherwise.
    public static func levelsInterval(_ state: PopoverState, visible: Bool, reduceMotion: Bool) -> TimeInterval? {
        guard visible, state.agentCount > 0, !reduceMotion else { return nil }
        return levelsStep
    }

    /// The step of the menu-bar glyph's poses while agents work: one pose per second of the clock.
    /// It is not a timer: the glyph takes the pose of the current second only when the store
    /// redraws it, which happens only when the published state changed. Nil, a still glyph, while
    /// nobody works and with Reduce Motion.
    public static func menuBarInterval(_ state: PopoverState, reduceMotion: Bool) -> TimeInterval? {
        state.agentCount > 0 && !reduceMotion ? 1 : nil
    }
}

/// The panel's moves, as pure functions of time, so a frame is a value.
enum Motion {
    /// The still pose of the activity bars (Reduce Motion, frozen renders without a clock).
    static let stillLevels = [5, 8, 6, 3, 7, 4, 8, 5, 6]

    /// Levels (1 to 8) of `count` bars at `now`, stepping `rate` times a second. A deterministic
    /// walk: the same instant always gives the same bars.
    static func levels(count: Int, now: Date, rate: Double = 7) -> [Int] {
        let step = Int64((now.timeIntervalSinceReferenceDate * rate).rounded(.down))
        return (0..<count).map { column in
            // Three hashed values per bar, smoothed so a bar moves a couple of levels at a time.
            let a = noise(step, column)
            let b = noise(step - 1, column)
            let c = noise(step - 2, column)
            let value = (a * 0.5 + b * 0.3 + c * 0.2) * 8
            return min(8, max(1, Int(value.rounded(.up))))
        }
    }

    private static func noise(_ step: Int64, _ column: Int) -> Double {
        var x = UInt64(bitPattern: step) &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(column + 1) &* 0xBF58_476D_1CE4_E5B9
        x ^= x >> 31
        x &*= 0x94D0_49BB_1331_11EB
        x ^= x >> 29
        return Double(x % 10_000) / 10_000
    }

    /// What is left of a countdown `total` seconds long with `secondsLeft` to go, from 1 at the
    /// start down to 0, for the alert's progress bar.
    static func countdownFraction(secondsLeft: TimeInterval, total: TimeInterval = Tunables.countdownDuration) -> Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, secondsLeft / total))
    }
}

/// Runs `content` with the current time: a frozen clock's instant, a live timeline while
/// `interval` is set, or the time of the last redraw (no timer) when it is nil.
struct ClockReader<Content: View>: View {
    let interval: TimeInterval?
    @ViewBuilder let content: (Date) -> Content
    @Environment(\.motionClock) private var clock

    var body: some View {
        if let frozen = clock.frozen {
            content(frozen)
        } else if let interval {
            TimelineView(.periodic(from: .now, by: interval)) { context in content(context.date) }
        } else {
            content(Date())
        }
    }
}
